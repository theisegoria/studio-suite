"""Reproducible sender process deaths. Run via script/test_interruption.sh."""
import argparse
import binascii
from collections import Counter
import ctypes
import hashlib
import json
import os
from pathlib import Path
import random
import struct
import subprocess
import tempfile
import time

SOURCE = Path("Sources/StudioLink/StudioLink.swift")
TESTS = Path("Tests/Interruption")
PHASES = ("opened", "partial", "written", "synced", "before-rename", "renamed")
SITES = [name + "." + phase for name in ("journal", "asset", "ticket", "head")
         for phase in PHASES] + ["retired.asset", "retired.ticket", "retired.ack", "retired.journal"]
EXIT = 87


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def instrument(source):
    """Each insertion is anchored to one real operation. Fail closed on drift."""
    def insert(text, anchor, code, before=False):
        require(text.count(anchor) == 1, "Review instrumentation anchor " + anchor)
        return text.replace(anchor, code + "\n" + anchor if before else anchor + "\n" + code)

    source = insert(source, '        try file.write(contentsOf:data)', '''
        let site = name == ".transaction" ? "journal" : name == "head" ? "head"
            : name.hasPrefix("ticket-") ? "ticket" : "asset"
        let stop = CommandLine.arguments[3]
        if stop == site + ".opened" { _exit(87) }
        if stop == site + ".partial" {
            let prefix = 1 + Int(CommandLine.arguments[4])! % (data.count - 1)
            try file.write(contentsOf:data.prefix(prefix))
            _exit(87)
        }''', before=True)
    source = insert(source, '        try file.write(contentsOf:data)',
                    '        if stop == site + ".written" { _exit(87) }')
    source = insert(source, '        try file.synchronize()',
                    '        if stop == site + ".synced" { _exit(87) }')
    rename = '        guard rename(temporary.path,target.path) == 0 else { throw LinkError("Could not publish the local update.") }'
    source = insert(source, rename, '        if stop == site + ".before-rename" { _exit(87) }', before=True)
    source = insert(source, rename, '        if stop == site + ".renamed" { _exit(87) }')
    source = insert(source, '''                if unlink(folder.appendingPathComponent(name).path) != 0 && errno != ENOENT {
                    throw LinkError("Unable to retire an earlier transmission.")
                }''', '''                let member = name.hasPrefix("asset-") ? "asset" : name.hasPrefix("ack-") ? "ack" : "ticket"
                if CommandLine.arguments[3] == "retired." + member { _exit(87) }''')
    return insert(source, '        guard unlink(journal.path) == 0 else { throw LinkError("Could not finish the link transaction.") }',
                  '        if CommandLine.arguments[3] == "retired.journal" { _exit(87) }')


def compile_test(work):
    original = SOURCE.read_text()
    print("Sender SHA-256", hashlib.sha256(original.encode()).hexdigest())
    copy = work / "StudioLink.swift"
    copy.write_text(instrument(original))
    for source, name in ((SOURCE, "sender"), (copy, "interrupted")):
        subprocess.run(["xcrun", "swiftc", "-O", "-swift-version", "6", "-module-cache-path",
                        work / "modules", source, SOURCE.with_name("Standalone.swift"), TESTS / "main.swift", "-o", work / name], check=True)
    lib = work / "observe.dylib"
    subprocess.run(["xcrun", "clang", "-std=c99", "-O2", "-dynamiclib", "-Wall", "-Wextra",
                    "-Werror", "-IRuntime", TESTS / "observe.c", "-o", lib], check=True)
    require(original == SOURCE.read_text(), "Sender changed during compilation")
    observe = ctypes.CDLL(str(lib)).observe
    observe.argtypes = (ctypes.c_char_p, ctypes.c_uint64, ctypes.c_uint64)
    observe.restype = ctypes.c_int
    return observe


def run(work, seed):
    observe = compile_test(work)
    root = work / "channels"
    root.mkdir(mode=0o700)
    folder = root / "interruptions"
    environment = dict(os.environ, STUDIO_LINK_ROOT=str(root))
    live = {}
    coverage = Counter()
    rng = random.Random(seed)
    sequence = 0
    acknowledged = 0
    checked = 0

    def send(kind, asset_id, serial, cut=""):
        nonlocal sequence
        # Distinct payloads catch accidental reuse of an abandoned sequence.
        # These are transport fixtures, with format headers but no game data.
        length = 33000 if serial % 29 == 0 else 500 + serial % 2039
        if kind == "nlightcurves":
            payload = json.dumps({"format": "neurallight.curves", "schemaVersion": 1,
                                  "layers": [], "serial": serial}).encode() + b" " * length
        else:
            payload = b"NSKN" + struct.pack("<II", 3, serial) + bytes([serial % 251]) * length
        path = work / ("input." + kind)
        path.write_bytes(payload)
        child = work / ("interrupted" if cut else "sender")
        result = subprocess.run([child, path, asset_id, cut, str(rng.randrange(1 << 31))],
                                env=environment, check=False)
        require(result.returncode == (EXIT if cut else 0),
                f"trial {serial}, {cut or 'recovery'} exited {result.returncode}")
        if cut:
            coverage[cut] += 1
        if not cut or cut == "head.renamed" or cut.startswith("retired."):
            sequence += 1
            matching = [seq for seq, entry in live.items() if entry[:2] == (kind, asset_id)]
            if len(matching) == 32:
                del live[matching[0]]
            live[sequence] = (kind, asset_id, payload)

    def verify(clean):
        nonlocal acknowledged, checked
        expected = "".join(f"{seq} {kind} {asset_id}\n"
                           for seq, (kind, asset_id, _) in live.items()).encode()
        require((folder / "head").read_bytes() == expected, "Wrong commit or retained set")
        files = {".writer", "head"}
        for seq, (kind, asset_id, payload) in live.items():
            name = f"asset-{seq}.{kind}"
            ticket = json.loads((folder / f"ticket-{seq}.json").read_bytes())
            data = (folder / name).read_bytes()
            require((ticket["seq"], ticket["assetId"], ticket["assetKind"], ticket["path"]) ==
                    (seq, asset_id, kind, name), f"Ticket metadata mismatch for {seq}")
            require(data == payload and ticket["bytes"] == len(data) and
                    ticket["crc32"] == binascii.crc32(data), f"Wrong bytes or CRC for {seq}")
            files.update((name, f"ticket-{seq}.json", f"ack-{seq}.json"))
            checked += 1
        status = observe(os.fsencode(folder), acknowledged + 1, sequence)
        require(status == 0, f"C receiver returned {status} for {acknowledged + 1}...{sequence}")
        acknowledged = sequence
        if clean:
            actual = set(os.listdir(folder))
            require(actual == files, f"Recovery left extra {actual-files} or missing {files-actual}")

    # Reach the pruning boundary before the first interruption. The second ID
    # remains untouched for the entire run. The receiver stays closed until full.
    send("nskinmodel", "sentinel", 0)
    for i in range(32):
        send("nlightcurves", "lights", i + 1)
        send("nskinmodel", "arm", i + 33)
    verify(True)
    for i in range(1000):
        cut = rng.choice(SITES)
        try:
            send("nlightcurves", "lights", 65 + 2*i, cut)
            verify(False)
            # An uncommitted slot is reused for a different kind. A committed
            # one may have partially completed the retirement of an older item.
            send("nskinmodel", "arm", 66 + 2*i)
            verify(True)
        except Exception as exc:
            raise RuntimeError(f"seed {seed}, interruption {i + 1}, site {cut}") from exc
        if (i + 1) % 250 == 0:
            print(f"{i + 1} interruptions and recovery sends, last committed sequence {sequence}")
    require(set(coverage) == set(SITES), "Missing interruption sites")
    print("Cut counts", json.dumps(coverage, sort_keys=True))
    print(f"PASS 1000 child exits, {checked} checked tickets, {len(live)} retained, "
          f"{sequence - 1065} post-commit interruptions, {len(coverage)} sites")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--seed", type=int, default=917321)
    args = parser.parse_args()
    print("Seed", args.seed)
    start = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="interruption.", dir=Path("build").resolve()) as tmp:
        run(Path(tmp), args.seed)
    print(f"Elapsed {time.monotonic() - start:.2f} s including compilation and verification")
