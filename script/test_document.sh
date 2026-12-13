#!/bin/bash
# No Swift package lock, document window, application support channel or GUI.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p build
work="$(mktemp -d "$PWD/build/document.XXXXXXXX")"
cleanup() {
    if [[ "$work" == "$PWD"/build/document.???????? && -d "$work" ]]; then rm -rf -- "$work"; fi
}
trap cleanup EXIT
export STUDIO_LINK_ROOT="$work/channels"
export TMPDIR="$work/tmp/"
mkdir "$STUDIO_LINK_ROOT" "$TMPDIR"
flags=(-swift-version 6 -parse-as-library -module-cache-path "$work/modules")
swiftc "${flags[@]}" -emit-library -emit-module -emit-module-path "$work/StudioKit.swiftmodule" \
    -module-name StudioKit Sources/StudioHistory/HistoryReference.swift Sources/StudioHistory/HistoryTimeline.swift \
    Sources/StudioLink/StudioLink.swift Tests/Document/Fixture.swift -o "$work/libStudioKit.dylib"
swiftc "${flags[@]}" -I "$work" -L "$work" -lStudioKit Examples/GameLinkButton.swift \
    Examples/StudioDocument.swift Examples/StudioHistoryUI.swift Tests/Document/Checks.swift -o "$work/check"
"$work/check" "$work"
