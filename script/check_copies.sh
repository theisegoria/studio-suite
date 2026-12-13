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
    echo "Studio Link 1.0 verified in $tool"
done
python3 script/check_bench_core.py "$@"
