#!/usr/bin/env python3
"""Archive the seven public source trees with the two tested workspace schemes."""

import argparse
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import subprocess
import tarfile
import tempfile
import xml.etree.ElementTree as ET
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED


TOOLS = ("Neural Motion Studio", "Neural Skin Studio", "Haptic Composer",
         "Neural Light Studio", "Terrain Studio", "Voxel Octree Baker", "Face Animation Studio")
SCHEMES = ("Game Tools", "Game Tools Extended")
GATES = {"MOTION_HOLDOUT_FULL", "SKIN_FORCE_FULL", "SKIN_RELEASE_PREVIEW_FULL"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(folder, *args):
    return subprocess.check_output(["git", "--no-optional-locks", *args], cwd=folder)


def load_sources(folder, name):
    """Use the commit object exclusively, including executable bits."""
    slug = name.lower().replace(" ", "-")
    origin = git(folder, "remote", "get-url", "origin").decode().strip()
    require(origin in ("https://github.com/theisegoria/" + slug + ".git",
                       "git@github.com:theisegoria/" + slug + ".git"), "Unexpected remote in " + name)
    require(git(folder, "branch", "--show-current").strip() == b"main", "Expected main in " + name)
    require(not git(folder, "status", "--porcelain"), "Uncommitted changes in " + name)
    sha = git(folder, "rev-parse", "HEAD").decode().strip()
    require(git(folder, "rev-parse", "origin/main").decode().strip() == sha, "Unsynced checkout " + name)
    entries = {}
    blob = git(folder, "archive", "--format=tar", sha)
    with tarfile.open(fileobj=io.BytesIO(blob), mode="r:") as archive:
        for item in archive:
            if item.isdir():
                continue
            path = PurePosixPath(item.name)
            require(item.isfile() and not path.is_absolute() and ".." not in path.parts,
                    "Unexpected git member " + item.name)
            require(not set(path.parts).intersection({".git", ".bench", ".build", "xcuserdata", ".env"}) and
                    path.parts[0] not in ("build", "dist") and
                    path.suffix.lower() not in (".dmg", ".pem", ".p8", ".p12", ".mobileprovision", ".xcuserstate"),
                    "Unexpected payload " + name + "/" + item.name)
            entries[item.name] = (archive.extractfile(item).read(), bool(item.mode & 0o111))
    require({"LICENSE", "NOTICE", "Package.swift", "README.md"} <= entries.keys(), "Missing project files")
    return sha, "https://github.com/theisegoria/" + slug, entries


def collect(base):
    workspace = "Game Tools.xcworkspace"
    contents = workspace + "/contents.xcworkspacedata"
    data = (base / contents).read_bytes()
    locations = [e.get("location") for e in ET.fromstring(data).findall("FileRef")]
    projects = {name: name.replace(" ", "") + ".xcodeproj" for name in TOOLS}
    require(sorted(locations) == sorted("group:" + k + "/" + v for k,v in projects.items()),
            "Workspace must reference the seven projects by relative path")
    files = {contents:(data, False)}
    manifest, targets, tests, builds = [], {}, set(), set()
    for name, project in projects.items():
        sha, url, entries = load_sources(base / name, name)
        files.update({name + "/" + k:v for k,v in entries.items()})
        manifest.append({"folder":name, "commit":sha, "repository":url, "files":len(entries)})
        pbx = entries[project + "/project.pbxproj"][0]
        objects = json.loads(subprocess.check_output(
            ["plutil", "-convert", "json", "-o", "-", "--", "-"], input=pbx))["objects"]
        for key, obj in objects.items():
            if obj["isa"] != "PBXNativeTarget":
                continue
            pair = ("container:" + name + "/" + project, key)
            targets[pair] = (obj["name"], objects[obj["productReference"]]["path"])
            if obj["productType"] == "com.apple.product-type.bundle.unit-test":
                tests.add(pair)
            if obj["productType"] != "com.apple.product-type.library.static":
                builds.add(pair)
    require((len(targets),len(tests),len(builds)) == (28,7,21), "Unexpected Xcode target layout")
    for scheme in SCHEMES:
        path = workspace + "/xcshareddata/xcschemes/" + scheme + ".xcscheme"
        data = (base / path).read_bytes()
        root = ET.fromstring(data)
        require(not root.findall(".//ExecutionAction"), "Unexpected workspace action")
        for section, expected in (("BuildAction",builds),("TestAction",tests)):
            keys = []
            for ref in root.findall(section + "//BuildableReference"):
                pair = (ref.get("ReferencedContainer"),ref.get("BlueprintIdentifier"))
                require(targets.get(pair) == (ref.get("BlueprintName"),ref.get("BuildableName")),
                        "Stale target in " + scheme)
                keys.append(pair)
            require(len(keys) == len(expected) and set(keys) == expected, "Incomplete " + section)
        require(not root.findall(".//TestableReference[@skipped='YES']"), "Skipped project")
        env = root.findall("TestAction/EnvironmentVariables/EnvironmentVariable")
        require({x.get("key") for x in env if x.get("isEnabled") == "YES" and x.get("value") == "1"}
                == (GATES if scheme == SCHEMES[1] else set()), "Unexpected extended test selection")
        files[path] = (data,False)

    files["Revisions.json"] = ((json.dumps(manifest,indent=2)+"\n").encode(),False)
    guide = """# Game Tools on macOS 27

Extract the complete folder on a Mac with Apple silicon and Xcode 27.
Open [Game Tools.xcworkspace](Game%20Tools.xcworkspace) and choose My Mac.

- Choose an individual app scheme and press Command-R to launch it.
- Choose **Game Tools** and press Command-U for the routine suite.
- Choose **Game Tools Extended** and press Command-U to include three whole-take
  Motion tests, full Skin force cases and the full-sized release preview.
  This run takes several minutes.
- Choose the tool's CLI scheme to run its command-line program.

Each folder is a standalone source project with a README, license, notices and
a checked-in Xcode project. Training runs locally. No Python setup, project
generator or sibling project is required for the apps. Optional development
scripts have their own prerequisites.

[Revisions.json](Revisions.json) identifies the public commits. This archive
omits Git history, local build products, developer credentials and disk images.
From this directory run `shasum -a 256 -c SHA256SUMS.txt` to verify the files.
"""
    files["README.md"] = (guide.encode(),False)
    checks = "".join(hashlib.sha256(data).hexdigest()+"  "+k+"\n" for k,(data,_) in sorted(files.items()))
    files["SHA256SUMS.txt"] = (checks.encode(),False)
    return files


def package(base, destination):
    require(not destination.exists(), "Choose a new archive name")
    files = collect(base)
    with tempfile.TemporaryDirectory(dir=destination.parent) as scratch:
        output = Path(scratch)/"source.zip"
        with ZipFile(output, "x") as archive:
            for name, (data, executable) in sorted(files.items()):
                info = ZipInfo("Game Tools/" + name)
                info.create_system = 3
                info.external_attr = (0o100755 if executable else 0o100644) << 16
                archive.writestr(info,data,compress_type=ZIP_DEFLATED,compresslevel=6)
        with ZipFile(output) as archive:
            require(len(archive.infolist()) == len(files), "Entry count changed")
            for key, (data, executable) in files.items():
                info = archive.getinfo("Game Tools/"+key)
                require(archive.read(info)==data and bool((info.external_attr>>16)&0o111)==executable,
                        "Round-trip failure for "+key)
        os.link(output,destination)
    print(f"{len(files)} files, 7 projects, 28 targets and 2 workspace schemes verified.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output",type=Path,help="New source ZIP, outside the seven public checkouts")
    parser.add_argument("--root",type=Path,default=Path(__file__).resolve().parents[2],
                        help="Folder containing the seven main checkouts and Game Tools.xcworkspace")
    args = parser.parse_args()
    package(args.root,args.output)
