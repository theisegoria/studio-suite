#!/bin/bash
# Exercise the shipping main-actor session without creating an application or document.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p build
work="$(mktemp -d "$PWD/build/session.XXXXXXXX")"
cleanup() {
    if [[ "$work" == "$PWD"/build/session.???????? && -d "$work" ]]; then rm -rf -- "$work"; fi
}
trap cleanup EXIT
export STUDIO_LINK_ROOT="$work/channels"
export TMPDIR="$work/tmp/"
mkdir "$STUDIO_LINK_ROOT" "$TMPDIR"
# Keep the entire session declaration verbatim. Read-only access to the tasks
# lets the test wait for actual cancellation and completion without guessing.
{
    printf 'import Foundation\nimport Observation\n'
    awk '
    /^@MainActor @Observable final class GameLinkSession / { copying = 1; starts++ }
    /^struct GameLinkButton: View / { copying = 0; ends++ }
    copying { print }
    END { if (starts != 1 || ends != 1 || copying) exit 1 }
    ' Examples/GameLinkButton.swift
    cat <<'SWIFT'
extension GameLinkSession {
    var testAutomatic: Task<Void,Never>? { autoTask }
    var testManual: Task<Void,Never>? { manualTask }
}
SWIFT
} > "$work/GameLinkSession.swift"
swiftc -swift-version 6 -parse-as-library -O -module-cache-path "$work/modules" \
    Sources/StudioLink/StudioLink.swift "$work/GameLinkSession.swift" Tests/Session/SessionChecks.swift -o "$work/check"
"$work/check"
