#!/bin/bash
# Compare local editors with this source tree. Does not modify any checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -eq 0 ]]; then
    set -- "../Neural Motion Studio" "../Neural Skin Studio" "../Haptic Composer" \
        "../Neural Light Studio" "../Terrain Studio" "../Voxel Octree Baker" "../Face Animation Studio"
fi
for tool in "$@"; do
    (cd "$tool" && shasum -a 256 -c --quiet script/studio-link-1.0.sha256)
    cmp Sources/StudioLink/StudioLink.swift "$tool/Sources/Kit/StudioLink.swift"
    cmp Examples/GameLinkButton.swift "$tool/App/GameLinkButton.swift"
    cmp Runtime/studiolink.h "$tool/Runtime/studiolink.h"
    cmp Examples/receiver.c "$tool/Examples/receiver.c"
    cmp Tests/StudioLinkTests/LinkTests.swift "$tool/Tests/KitTests/LinkTests.swift"
    cmp STUDIOLINK.md "$tool/docs/STUDIOLINK.md"
    cmp script/check_link.sh "$tool/script/check_link.sh"
    (cd "$tool" && shasum -a 256 -c --quiet script/studio-project-1.0.sha256)
    name="$(awk -F'"' '/let cli =/{print $2; exit}' "$tool/Sources/Kit/Studio.swift")"
    for file in Sources/StudioHistory/*.swift; do
        [[ "$file" = */Standalone.swift ]] || cmp "$file" "$tool/Sources/Kit/$(basename "$file")"
    done
    for file in Tests/StudioHistoryTests/*.swift; do cmp "$file" "$tool/Tests/KitTests/$(basename "$file")"; done
    cmp "Tests/ToolFixtures/$name.swift" "$tool/Tests/KitTests/ProjectHistoryTests.swift"
    cmp Examples/StudioDocument.swift "$tool/App/StudioDocument.swift"
    cmp Examples/StudioHistoryUI.swift "$tool/App/StudioHistoryUI.swift"
    cmp Examples/test_history.sh "$tool/script/test_history.sh"
    cmp STUDIO_PROJECT.md "$tool/docs/STUDIO_PROJECT.md"
    echo "Studio Link and project history 1.0 verified in $tool"
done
python3 script/check_bench_core.py "$@"
