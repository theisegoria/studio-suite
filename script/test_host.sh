#!/bin/bash
# Standalone transport integration test. No default channel or package build is used.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p build
work="$(mktemp -d "$PWD/build/host.XXXXXXXX")"
export STUDIO_LINK_ROOT="$work"
mkdir "$work/load" "$work/bad" "$work/latency"
# Bracket only the publication commit point in a disposable copy of the real sender.
# Fail if production changes invalidate the instrumentation.
awk '
/guard rename\(temporary.path,target.path\) == 0/ {
    print "        let testBefore = clock_gettime_nsec_np(CLOCK_MONOTONIC)"
    print
    print "        if name == \"head\" { let testAfter = clock_gettime_nsec_np(CLOCK_MONOTONIC); print(testBefore, testAfter) }"
    matches++
    next
}
{ print }
END { if (matches != 1) exit 1 }
' Sources/StudioLink/StudioLink.swift > "$work/StudioLink.swift"
swiftc -O -parse-as-library -module-cache-path "$work/modules" Sources/StudioLink/{StudioLink,Standalone}.swift Tests/Host/Sender.swift -o "$work/send"
swiftc -O -parse-as-library -module-cache-path "$work/modules" "$work/StudioLink.swift" Sources/StudioLink/Standalone.swift Tests/Host/Sender.swift -o "$work/probe"
clang -std=c99 -O2 -Wall -Wextra -Werror -IRuntime Tests/Host/receiver.c -o "$work/host"
clang -std=c99 -O2 -Wall -Wextra -Werror -IRuntime Tests/Host/volume.c -o "$work/volume"
"$work/volume"

"$work/send" A & left=$!
"$work/send" B & right=$!
"$work/host" load "$work/load"
wait "$left"
wait "$right"
"$work/send" bad
"$work/host" bad "$work/bad"
"$work/send" verify
"$work/send" retention
"$work/probe" latency > "$work/renames" & probes=$!
"$work/host" latency "$work/latency" "$work/returns"
wait "$probes"
"$work/host" report "$work/renames" "$work/returns"
# Every subprocess has exited. Discard only this run’s isolated generated fixtures.
case "$work" in "$PWD"/build/host.????????) rm -rf -- "$work" ;; *) exit 1 ;; esac
