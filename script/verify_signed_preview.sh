#!/bin/bash
# Verify one release.sh --signed or --notarize image. Xcode-only transport images are
# unsupported. A file name without a suffix claims notarization, so that image must carry
# Apple's tickets and pass Gatekeeper. Accepts recovery previews by default and later
# payloads with --precision or --field. --files compares the image with a tool's
# script/release-files.txt in place of the lists below.
# No app launch, signing, notarization, approval changes or other repository dependency.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
precision=0
field_tests=0
manifest=""
usage="usage: $0 [--precision|--field] [--files /absolute/path/release-files.txt] /absolute/path/Product-version-macOS-arm64[-signed-not-notarized].dmg"
while [[ "${1:-}" == --* ]]; do
    case "$1" in
        --precision) precision=1; shift ;;
        --field) precision=1; field_tests=1; shift ;;
        --files)
            [[ $# -ge 2 && "$2" == /* && -f "$2" && -s "$2" && ! -L "$2" ]] || fail "$usage"
            manifest="$2"; shift 2 ;;
        *) fail "$usage" ;;
    esac
done
[[ $# -eq 1 && "$1" == /*.dmg ]] || fail "$usage"
dmg="$1"
[[ -f "$dmg" && -s "$dmg" && ! -L "$dmg" && -f "$dmg.sha256" && -s "$dmg.sha256" && ! -L "$dmg.sha256" ]] || fail "Missing regular image or adjacent .sha256"
name="$(basename "$dmg")"
docs=(Benchmarks.md Engine.md Release.md Roadmap.md STUDIOLINK.md STUDIO_PROJECT.md Version-0.2.md)
case "$name" in
    FaceAnimationStudio-*)
        app_name="Face Animation Studio"; cli=face-animation; ext=faceproject; metric_prefix=face
        runtime=(face.c face.h)
        examples=(Arc.txt Performance.facestyle Closures.chunks.jsonl Closures.speech-info.json LiveFace/README.md LiveFace/host.c Moving.targets.json Reactions.json Silent.json)
        docs+=(EmotionArcs.md Gaze.md Reactions.md StyleHistory.md track.schema.json)
        tests=(benchmark.c reactions.c)
        if [[ "$precision" == 1 ]]; then
            examples+=(RigGrid.gltf)
            tests+=(morphs.c)
            docs+=(Rigs.md)
        fi ;;
    HapticComposer-*)
        app_name="Haptic Composer"; cli=haptic-composer; ext=hapticrules; metric_prefix=haptic
        runtime=(hc.c hc.h)
        examples=(ContactBench.json Press.hapticrules States.hapticrules)
        docs+=(Calibration.md Press.md Profiles.md States.md events.schema.json) ;;
    NeuralLightStudio-*)
        app_name="Neural Light Studio"; cli=neural-light; ext=nlightproject; metric_prefix=light
        runtime=(decoder.c nlight_decode.metal nlight_decoder.h module.modulemap)
        examples=(Failure.nlightcurves Shutters.gltf Shutters.json Shutters.nlightproject state_decode.c)
        docs+=(CPUReference.md Curves.md GeometryStates.md NLIGHT_FORMAT.md) ;;
    NeuralMotionStudio-*)
        app_name="Neural Motion Studio"; cli=neural-motion; ext=nmotionproject; metric_prefix=motion
        runtime=(MotionHandoff.swift MotionRecovery.swift MotionRuntime.swift check_coreml.swift example.c module.modulemap nmotion_controller.h nmotion_handoff.h nmotion_plants.h nmotion_recovery.h nmotion_runtime.h)
        examples=(LongLegs.json Recovery.nmotionproject handoff.c recovery.c)
        docs+=(HANDOFF.md NMOTION_FORMAT.md) ;;
    NeuralSkinStudio-*)
        app_name="Neural Skin Studio"; cli=neural-skin; ext=nskinproject; metric_prefix=skin
        runtime=(check_dents.c check_metal.m check_reactions.cpp check_release.cpp example.c nskin_apply.metal nskin_patches.h nskin_release.hpp nskin_runtime.h)
        examples=(Dents.nskinproject Press.json PressBoth.json)
        docs+=(CONTACT_INTERFACE.md NSKIN_FORMAT.md) ;;
    TerrainStudio-*)
        app_name="Terrain Studio"; cli=terrain-studio; ext=terrainproject; metric_prefix=terrain
        runtime=(module.modulemap terrain_hydro.hpp terrain_scatter.h terrain_water.h)
        examples=(Caves.json ThreeCaves.json Forest.json Interop/README.md Interop/check.cpp Interop/run.sh Water/crater.c)
        docs+=(BUNDLE_FORMAT.md DEFORMATION_CONTRACT.md)
        tests=(parity.cpp scatter.cpp water.cpp) ;;
    VoxelOctreeBaker-*)
        app_name="Voxel Octree Baker"; cli=svo-bake; ext=svoproject; metric_prefix=voxel
        runtime=(svo.hpp svo_cast.metal svo_stream.hpp)
        examples=(Cube.obj Cube.svobake Crater.terrain/manifest.json Crater.terrain/bedrock.u16 Crater.terrain/height.u16
                  Crater.terrain/protected.u8 Crater.terrain/sediment.u16 Crater.terrain/soil.u16)
        docs+=(SVO_FORMAT.md)
        tests=(check.cpp solid.cpp stream.cpp) ;;
    *) fail "Unknown product name: $name" ;;
esac
if [[ "$field_tests" == 1 ]]; then
    case "$cli" in
        neural-skin) runtime+=(check_host.c) ;;
        terrain-studio) examples+=(Glade.terrainproject) ;;
        svo-bake) runtime+=(svo_refine.hpp); examples+=(Grazing.obj); tests+=(refine.cpp) ;;
        face-animation) examples+=(Sorrel.gltf) ;;
    esac
fi
scheme="${app_name// /}"
# Older previews end in -signed-only.
pattern="^$scheme-([0-9]+\.[0-9]+\.[0-9]+)-macOS-arm64(-signed-only|-signed-not-notarized)?\.dmg$"
[[ "$name" =~ $pattern ]] || fail "Expected a release.sh --signed or --notarize image, not an Xcode transport or renamed artifact"
image_version="${BASH_REMATCH[1]}"
notarized=1
if [[ -n "${BASH_REMATCH[2]:-}" ]]; then notarized=0; fi
examples+=("Sample.$ext" "History.$ext" receiver.c)
runtime+=(studiolink.h)
public_files=()
if [[ -n "$manifest" ]]; then
    runtime=(); examples=()
    while IFS= read -r entry || [[ -n "$entry" ]]; do
        [[ "$entry" =~ ^[A-Za-z0-9_-][A-Za-z0-9_./-]*$ && "/$entry" != */.* && "$entry" != *//* ]] || fail "Invalid path in the file list: $entry"
        public_files+=("$entry")
        case "$entry" in
            Runtime/*) runtime+=("${entry#Runtime/}") ;;
            Examples/*) examples+=("${entry#Examples/}") ;;
        esac
    done < "$manifest"
    [[ "${#runtime[@]}" -gt 0 && "${#examples[@]}" -gt 0 ]] || fail "The file list names no Runtime or Examples files"
fi
identifier="io.github.theisegoria.$(printf '%s' "$app_name" | tr -d ' ' | tr '[:upper:]' '[:lower:]')"
team="${DEVELOPER_TEAM_ID:-}"
[[ "$team" =~ ^[A-Z0-9]{10}$ ]] || fail "Supply the expected ten-character Developer ID team in DEVELOPER_TEAM_ID"

# Limit verification to the exact named file even when the supplied manifest is malformed.
actual="$(shasum -a 256 "$dmg" | awk '{print $1}')"
[[ "$(cat "$dmg.sha256")" == "$actual  $name" ]] || fail "SHA-256 or sidecar filename mismatch"
printf 'SHA-256 %s  %s\n' "$actual" "$name"

verify_signature() {
    local item="$1" expected="$2" type="$3" detail timestamp
    if [[ "$type" == app ]]; then
        codesign --verify --strict --deep "$item"
    else
        codesign --verify --strict "$item"
    fi
    detail="$(codesign -dv --verbose=4 "$item" 2>&1)"
    grep -Fqx "Identifier=$expected" <<< "$detail" || fail "$type identifier mismatch"
    grep -Fqx "TeamIdentifier=$team" <<< "$detail" || fail "$type team mismatch"
    grep -Eq "^Authority=Developer ID Application: .+ \($team\)$" <<< "$detail" || fail "$type signer is not Developer ID Application"
    grep -Fqx 'Authority=Apple Root CA' <<< "$detail" || fail "Missing Apple root for $type"
    timestamp="$(awk -F= '$1=="Timestamp" {print $2}' <<< "$detail")"
    [[ -n "$timestamp" && "$timestamp" != *none* && "$timestamp" != *unavailable* ]] || fail "$type missing secure timestamp"
    if [[ "$type" != dmg ]]; then
        grep -Eoq 'flags=.*runtime' <<< "$detail" || fail "$type missing hardened runtime"
    fi
    printf '%s verified · %s · Developer ID Application (%s) · %s\n' "$type" "$expected" "$team" "$timestamp"
}

# All public inputs are named here. Extra project files, histories, dotfiles,
# symlinks and other unexpected payloads must not pass based on their suffix.
exact_files() {
    local directory="$1" member count special
    shift
    [[ -d "$directory" && ! -L "$directory" ]] || fail "Missing or unsafe directory: $directory"
    special="$(find "$directory" -mindepth 1 \( ! -type d ! -type f -o -name '.*' \) -print -quit)"
    [[ -z "$special" ]] || fail "Unexpected linked, hidden or special payload: $special"
    for member in "$@"; do
        [[ -f "$directory/$member" && ! -L "$directory/$member" && -s "$directory/$member" ]] ||
            fail "Missing or empty public payload: $directory/$member"
    done
    count="$(find "$directory" -type f -print | wc -l | tr -d '[:space:]')"
    [[ "$count" == "$#" ]] || fail "Unexpected file count in $directory ($count instead of $#)"
}

# Compare everything outside the app with the reviewed list, in both directions.
exact_payload() {
    local special
    special="$(find "$volume" -mindepth 1 \( -path "$app" -o -path "$volume/Applications" \) -prune -o \( ! -type d ! -type f -o -name '.*' \) -print -quit)"
    [[ -z "$special" ]] || fail "Unexpected linked, hidden or special payload: $special"
    printf '%s\n' "${public_files[@]}" "Command Line/$cli" "Read Me.txt" | LC_ALL=C sort > "$work/listed.txt"
    (cd "$volume" && find . -path "./$app_name.app" -prune -o -type f -print) | sed 's|^\./||' | LC_ALL=C sort > "$work/shipped.txt"
    diff "$work/listed.txt" "$work/shipped.txt" >&2 || fail "The image and its file list differ"
    for special in "${public_files[@]}"; do [[ -s "$volume/$special" ]] || fail "Empty public payload: $special"; done
    for special in LICENSE NOTICE THIRD_PARTY_NOTICES.md; do
        cmp "$volume/$special" "$resources/$special" || fail "$special is missing from the app or differs from the image's copy"
    done
    printf 'Verified all %s listed files, and the three licenses inside the app\n' "${#public_files[@]}"
}

# Apple's ticket must be attached, so the check also works on a Mac without a network.
verify_ticket() {
    local item="$1" type="$2"
    xcrun stapler validate "$item" || fail "$type has no valid notarization ticket"
    if [[ "$type" == app ]]; then
        spctl --assess --type execute --verbose=2 "$item" || fail "Gatekeeper refuses the app"
    else
        spctl --assess --type open --context context:primary-signature --verbose=2 "$item" || fail "Gatekeeper refuses the disk image"
    fi
    printf '%s ticket and Gatekeeper verified\n' "$type"
}

# Never read a repository to determine which version should have shipped.
verify_benchmark() {
    local binary="$1" history="$scratch/history.jsonl" row count=0 run_id="" current metric revision dirty
    [[ -z "$(ls -A "$scratch")" ]] || fail "Unexpected CLI output in the scratch working directory"
    "$binary" bench --gate cpu --out "$history"
    exact_files "$scratch" history.jsonl
    [[ "$(ls -A "$scratch")" == history.jsonl ]] || fail "CPU benchmark created an unrequested directory"
    [[ "$(tail -c 1 "$history" | od -An -t u1 | tr -d '[:space:]')" == 10 ]] || fail "Incomplete benchmark JSONL"
    while IFS= read -r row; do
        [[ -n "$row" ]] || fail "Unexpected blank benchmark record"
        [[ "$(plutil -extract format raw -expect string - <<< "$row")" == studio.bench &&
           "$(plutil -extract schemaVersion raw -expect integer - <<< "$row")" == 1 &&
           "$(plutil -extract tool raw -expect string - <<< "$row")" == "$cli" &&
           "$(plutil -extract toolVersion raw -expect string - <<< "$row")" == "$version" &&
           "$(plutil -extract gate raw -expect string - <<< "$row")" == cpu &&
           "$(plutil -extract machine.configuration raw -expect string - <<< "$row")" == Release ]] ||
            fail "Wrong tool, build, gate, version or record format in CPU benchmark"
        revision="$(plutil -extract gitCommit raw -expect string - <<< "$row")"
        dirty="$(plutil -extract dirty raw -expect bool - <<< "$row")"
        [[ "$revision" == unknown && "$dirty" == true ]] || fail "Expected gitCommit=unknown and dirty=true outside the checkout"
        current="$(plutil -extract runID raw -expect string - <<< "$row")"
        [[ -n "$current" ]] || fail "Missing CPU benchmark run identifier"
        if [[ -z "$run_id" ]]; then run_id="$current"; fi
        [[ "$current" == "$run_id" ]] || fail "Mixed benchmark runs in a fresh file"
        metric="$(plutil -extract metric raw -expect string - <<< "$row")"
        [[ "$metric" == "$metric_prefix".?* ]] || fail "Unexpected CPU metric for $cli"
        plutil -extract value raw - <<< "$row" >/dev/null || fail "Missing CPU measurement"
        count=$((count+1))
    done < "$history"
    [[ "$count" -gt 0 ]] || fail "No CPU measurements"
    printf 'Verified %s CPU records · Release · gitCommit=unknown · dirty=true · only requested history in cwd\n' "$count"
}

# Run the signed standalone and embedded commands against the shipped sample.
# Keep new documents in their own folder. The sample on the DMG stays read-only.
verify_history() (
    local sample_check="$volume/Examples/History.$ext"
    local details
    details="$("$tool" history verify "$sample_check")" || fail "Unable to verify saved history sample"
    [[ "$(plutil -extract cursor raw - <<< "$details")" == 3 && "$(plutil -extract count raw - <<< "$details")" == 4 ]] || fail "unexpected example cursor"
    if [[ "$cli" == face-animation ]]; then "$tool" history verify "$volume/Examples/Performance.facestyle" >/dev/null; fi
    printf 'Retained history example verified with three edits applied and one redo available.\n'
    local history_work="$work/history-check" staged restored init_json verify_json project_id
    [[ "$external_help" == *"history init "* && "$external_help" == *"history extract "* ]] ||
        fail "Signed CLI help lacks project history"
    mkdir -m 700 "$history_work"
    cd "$history_work"
    staged="$history_work/Enrolled.$ext"
    restored="$history_work/Restored.$ext"
    init_json="$("$tool" history init "$sample" --out "$staged")" || fail "Cannot initialize history for $cli"
    [[ -f "$staged" && -s "$staged" && ! -L "$staged" ]] || fail "Missing history-enabled sample for $cli"
    project_id="$(plutil -extract suite.projectId raw -expect string "$staged")"
    [[ -n "$project_id" &&
       "$(plutil -extract suite.format raw -expect string "$staged")" == studio.project &&
       "$(plutil -extract suite.schemaVersion raw -expect integer "$staged")" == 1 &&
       "$(plutil -extract suite.tool raw -expect string "$staged")" == "$cli" &&
       "$(plutil -extract suite.toolFormatVersion raw -expect integer "$staged")" == "$(plutil -extract version raw "$sample")" &&
       "$(plutil -extract suite.history.head.stepCount raw -expect integer "$staged")" == 0 &&
       "$(plutil -extract enabled raw -expect bool - <<< "$init_json")" == true &&
       "$(plutil -extract projectId raw -expect string - <<< "$init_json")" == "$project_id" ]] ||
        fail "Unexpected initial project envelope for $cli"
    verify_json="$("$embedded" history verify "$staged")" || fail "Embedded CLI rejected the staged project"
    [[ "$(plutil -extract verified raw -expect bool - <<< "$verify_json")" == true &&
       "$(plutil -extract enabled raw -expect bool - <<< "$verify_json")" == true &&
       "$(plutil -extract projectId raw -expect string - <<< "$verify_json")" == "$project_id" &&
       "$(plutil -extract tool raw -expect string - <<< "$verify_json")" == "$cli" &&
       "$(plutil -extract count raw -expect integer - <<< "$verify_json")" == 0 &&
       "$(plutil -extract cursor raw -expect integer - <<< "$verify_json")" == 0 ]] ||
        fail "CLI verification reported unexpected history metadata for $cli"
    "$tool" history extract "$staged" --original --out "$restored" >/dev/null ||
        fail "Cannot extract the original sample for $cli"
    exact_files "$history_work" "Enrolled.$ext" "Restored.$ext"
    [[ -z "$(find "$history_work" -mindepth 1 -type d -print -quit)" ]] ||
        fail "Unexpected directory beside the history sample"
    cmp "$sample" "$restored" || fail "Original sample bytes did not survive the history round trip for $cli"
    printf 'Project history verified · %s · schema 1 · empty journal · original sample byte-identical\n' "$cli"
)

# Use a new isolated channel for the signed command and its embedded twin.
# No project checkout, existing user channel or game process is involved.
verify_link() (
    local link_work="$work/link-check" kind suffix asset channel ticket payload pending ack
    local authority=presentation reason="inspection only" bytes
    case "$cli" in
        face-animation) kind=facetrack ;;
        haptic-composer) kind=hapticrules ;;
        neural-light) kind=nlight ;;
        neural-motion) kind=nmotion ;;
        neural-skin) kind=nskinmodel ;;
        svo-bake) kind=svo ;;
        terrain-studio)
            kind=terrain_bundle
            authority=simulation
            reason="simulation requires an authoritative host" ;;
        *) fail "No Studio Link asset defined for $cli" ;;
    esac
    [[ "$external_help" == *"link send "* && "$external_help" == *"link status "* ]] ||
        fail "Signed CLI help lacks Studio Link"
    mkdir -m 700 "$link_work"
    export STUDIO_LINK_ROOT="$link_work/channels"
    mkdir -m 700 "$STUDIO_LINK_ROOT"
    channel="$STUDIO_LINK_ROOT/inspection"
    [[ ! -e "$channel" && ! -L "$channel" ]] || fail "Unexpected existing inspection channel"
    cd "$link_work"
    xcrun --sdk macosx clang -std=c99 -Wall -Wextra -Werror -I"$volume/Runtime" \
        "$volume/Examples/receiver.c" -o "$link_work/receiver"
    if [[ "$cli" == haptic-composer ]]; then
        asset="$sample"
    else
        suffix="$kind"
        if [[ "$cli" == terrain-studio ]]; then suffix=terrain; fi
        asset="$link_work/Sample.$suffix"
        "$tool" export "$sample" --out "$asset"
        if [[ "$cli" == terrain-studio ]]; then
            [[ -d "$asset" && ! -L "$asset" && -s "$asset/manifest.json" ]] || fail "Missing exported Terrain bundle"
        else
            [[ -f "$asset" && -s "$asset" && ! -L "$asset" ]] || fail "Missing exported $kind payload"
        fi
    fi
    ticket="$link_work/sent.json"
    "$tool" link send "$asset" --channel inspection --id sample > "$ticket" 2> "$link_work/send.stderr" ||
        { cat "$link_work/send.stderr" >&2; fail "Studio Link send failed"; }
    if [[ "$cli" == terrain-studio ]]; then
        grep -Fq 'Simulation change. Apply on an authoritative host only.' "$link_work/send.stderr" ||
            fail "Missing Terrain simulation authority warning"
    elif grep -Fq 'Simulation change.' "$link_work/send.stderr"; then
        fail "Unexpected simulation warning for a presentation asset"
    fi
    [[ -d "$channel" && ! -L "$channel" && "$(cat "$channel/head")" == "1 $kind sample" ]] ||
        fail "Expected one published Studio Link ticket"
    [[ "$(plutil -extract format raw -expect string "$ticket")" == studiolink.ticket &&
       "$(plutil -extract schemaVersion raw -expect integer "$ticket")" == 1 &&
       "$(plutil -extract seq raw -expect integer "$ticket")" == 1 &&
       "$(plutil -extract tool raw -expect string "$ticket")" == "$cli" &&
       "$(plutil -extract toolVersion raw -expect string "$ticket")" == "$version" &&
       "$(plutil -extract assetId raw -expect string "$ticket")" == sample &&
       "$(plutil -extract assetKind raw -expect string "$ticket")" == "$kind" &&
       "$(plutil -extract authority raw -expect string "$ticket")" == "$authority" &&
       "$(plutil -extract path raw -expect string "$ticket")" == "asset-1.$kind" &&
       "$(cat "$ticket")" == "$(cat "$channel/ticket-1.json")" ]] || fail "Invalid Studio Link ticket"
    payload="$channel/asset-1.$kind"
    bytes="$(plutil -extract bytes raw -expect integer "$ticket")"
    [[ -f "$payload" && ! -L "$payload" && -s "$payload" && "$(stat -f %z "$payload")" == "$bytes" ]] ||
        fail "Studio Link payload byte count mismatch"
    if [[ "$cli" != terrain-studio ]]; then cmp "$asset" "$payload" || fail "Studio Link changed the sample bytes"; fi
    pending="$("$embedded" link status --channel inspection --seq 1)"
    [[ "$pending" == pending ]] || fail "Expected an unacknowledged ticket before inspection"
    "$link_work/receiver" "$channel" > "$link_work/received.txt"
    grep -Fqx "1 $cli $kind sample $bytes bytes" "$link_work/received.txt" || fail "Inspection host did not receive the expected ticket"
    if [[ "$cli" == terrain-studio ]]; then
        grep -Eq '^  manifest\.json [1-9][0-9]*$' "$link_work/received.txt" || fail "Inspection host did not validate the Terrain envelope"
    fi
    ack="$link_work/status.json"
    "$tool" link status --channel inspection --seq 1 > "$ack"
    [[ "$(plutil -extract format raw -expect string "$ack")" == studiolink.ack &&
       "$(plutil -extract schemaVersion raw -expect integer "$ack")" == 1 &&
       "$(plutil -extract seq raw -expect integer "$ack")" == 1 &&
       "$(plutil -extract status raw -expect string "$ack")" == rejected &&
       "$(plutil -extract message raw -expect string "$ack")" == "$reason" ]] ||
        fail "Unexpected Studio Link inspection acknowledgement"
    "$link_work/receiver" "$channel" > "$link_work/resume.txt"
    [[ ! -s "$link_work/resume.txt" ]] || fail "Inspection host replayed an acknowledged ticket"
    rm -f "$channel/.writer" "$channel/head" "$channel/ticket-1.json" "$channel/ack-1.json" "$payload"
    rmdir "$channel" "$STUDIO_LINK_ROOT" || fail "Unexpected files left in the test channel"
    printf 'Studio Link verified · %s · %s · %s bytes · rejected (%s) · private channel removed\n' "$kind" "$authority" "$bytes" "$reason"
)

# Only run these after both signed CLIs and all bundled source files have passed
# verification. Compile the shipped hosts in the private working directory.
verify_surface() (
    local result report manifest dense vertices triangles
    case "$cli" in
        neural-motion|neural-skin|terrain-studio) ;;
        *) return 0 ;;
    esac
    mkdir -m 700 "$work/surface-check"
    cd "$work/surface-check"
    case "$cli" in
        neural-motion)
            xcrun --sdk macosx clang -std=c99 -O2 -Wall -Wextra -Werror -I"$volume/Runtime" \
                "$volume/Examples/handoff.c" -lm -o handoff
            cat > main.swift <<'SWIFT'
import Foundation
for name in ["Database.nhof", "Learned.nhof"] {
    let bytes = try Data(contentsOf: URL(fileURLWithPath: name))
    let state = try MotionHandoff(data: bytes)
    let round = try MotionHandoff(native: state.native())
    let encoded = try round.encoded()
    guard bytes.count == 32 + 52 * 21, state.joints.count == 21,
          state.tick == 19, state.rigID == 0xabcde43210000001, state.hasVelocity,
          state.leftContact, !state.rightContact, round == state, encoded == bytes,
          (try? MotionHandoff(data: bytes.dropLast())) == nil
    else { exit(1) }
}
SWIFT
            xcrun --sdk macosx swiftc -swift-version 6 -module-cache-path "$PWD/swift-cache" -I"$volume/Runtime" \
                "$volume/Runtime/MotionHandoff.swift" main.swift -o read-handoff
            "$tool" clean "$sample" --out "$PWD/Clean.nmotionproject" >/dev/null
            "$tool" retarget "$PWD/Clean.nmotionproject" "$volume/Examples/LongLegs.json" \
                --out "$PWD/LongLegs.nmotionproject" >/dev/null
            "$tool" features "$PWD/LongLegs.nmotionproject" --out "$PWD/Database.nmotiondb"
            "$embedded" train "$PWD/LongLegs.nmotionproject" --out "$PWD/Learned.nmotion"
            ./handoff Database.nmotiondb Database.nhof | tee database.txt
            ./handoff Learned.nmotion Learned.nhof | tee learned.txt
            grep -Eq '^Database · 21 joints · .*exact target at tick 37$' database.txt || fail "Database transition did not finish"
            grep -Eq '^Learned · 21 joints · .*exact target at tick 37$' learned.txt || fail "Learned transition did not finish"
            ./read-handoff || fail "C and Swift handoff packet mismatch"
            printf 'Motion handoff verified · LongLegs · 21 joints · database and learned NHOF v1 · C and Swift byte-identical\n'
            ;;
        neural-skin)
            xcrun --sdk macosx clang++ -std=c++17 -O2 -Wall -Wextra -Werror \
                "$volume/Runtime/check_release.cpp" -o check-release
            "$tool" train "$sample" --out "$PWD/Arm.nskinmodel" --dents
            result="$("$embedded" dent-release "$sample" --out "$PWD/Moving" --handle 0 --depth-mm 10 --moving)"
            exact_files "$PWD/Moving" report.json trace.csv posed.f32
            report="$PWD/Moving/report.json"
            [[ "$result" == "$(cat "$report")" &&
               "$(plutil -extract moving raw -expect bool "$report")" == true &&
               "$(plutil -extract forceFeedback raw -expect bool "$report")" == false &&
               "$(plutil -extract handle raw -expect integer "$report")" == 0 &&
               "$(plutil -extract frames raw -expect integer "$report")" == 301 &&
               "$(plutil -extract outputHz raw -expect integer "$report")" == 600 ]] ||
                fail "Unexpected moving release mode or frame count"
            awk -F, 'NR==2 {angle=$3} NR>1 {if ($4!=0 || $5!=0.01) exit 1; if ($3!=angle) moved=1}
                END {if (NR!=1202 || !moved) exit 1}' Moving/trace.csv || fail "Invalid moving release trace"
            ./check-release Arm.nskinmodel Moving
            printf 'Skin release verified · moving handle 0 · 1201 samples · 301 poses · Swift and C++ replay · no force feedback\n'
            ;;
        terrain-studio)
            "$tool" volume "$sample" --rules "$volume/Examples/Caves.json" --out "$PWD/Caves.terrainproject"
            [[ "$(plutil -extract volume.layers raw Caves.terrainproject)" == 4 ]] || fail "Expected four editable cave layers"
            "$embedded" export "$PWD/Caves.terrainproject" --out "$PWD/Caves.terrain"
            manifest="$PWD/Caves.terrain/manifest.json"
            exact_files "$PWD/Caves.terrain/volume" bricks.json sdf.i16 material.u8
            [[ "$(plutil -extract version raw -expect integer "$manifest")" == 1 &&
               "$(plutil -extract versionMinor raw -expect integer "$manifest")" == 3 &&
               "$(plutil -extract volume.schemaVersion raw -expect integer "$manifest")" == 1 &&
               "$(plutil -extract layers raw Caves.terrain/volume/bricks.json)" == 4 ]] ||
                fail "Unexpected Terrain volume metadata"
            dense="$(plutil -extract volume.denseBrickCount raw -expect integer "$manifest")"
            vertices="$(plutil -extract volume.vertices raw -expect integer "$manifest")"
            triangles="$(plutil -extract volume.triangles raw -expect integer "$manifest")"
            [[ "$dense" == 37 && "$vertices" == 133679 && "$triangles" == 265876 ]] ||
                fail "Caves fixture changed ($dense dense, $vertices vertices, $triangles triangles)"
            "$tool" volume-check "$PWD/Caves.terrain"
            # Damage exactly one byte of the temporary export without changing its size.
            printf '\377' | dd of=Caves.terrain/volume/material.u8 bs=1 count=1 conv=notrunc 2>/dev/null
            if "$embedded" volume-check "$PWD/Caves.terrain" > corrupt.txt 2>&1; then
                fail "Corrupt cave material byte was accepted"
            fi
            grep -Fq 'Volume checksum failed for volume/material.u8' corrupt.txt || fail "Unexpected cause of corruption rejection"
            printf 'Terrain volume verified · Caves 1.3 · %s dense bricks · %s vertices · %s triangles · replay and checksum rejection\n' "$dense" "$vertices" "$triangles"
            ;;
    esac
)

# Prove the new layout survives a *local* link transfer. This is the same
# inspection-only receiver used above. It rejects every update, never plays it.
verify_layout_link() (
    local asset="$1" kind="$2" major="$3" path ack
    export STUDIO_LINK_ROOT="$PWD/recovery-channels"
    mkdir -m 700 "$STUDIO_LINK_ROOT"
    "$tool" link send "$asset" --channel offline --id layout >layout.json
    path="$STUDIO_LINK_ROOT/offline"
    [[ "$(plutil -extract formatVersion raw -expect integer layout.json)" == "$major" &&
       "$(plutil -extract assetKind raw -expect string layout.json)" == "$kind" &&
       "$(plutil -extract authority raw -expect string layout.json)" == presentation &&
       "$(cat "$path/head")" == "1 $kind layout" ]] || fail "$kind layout $major ticket mismatch"
    cmp "$asset" "$path/asset-1.$kind"
    "$work/link-check/receiver" "$path" >layout-receipt.txt
    grep -Fqx "1 $cli $kind layout $(stat -f %z "$asset") bytes" layout-receipt.txt ||
        fail "Portable receiver rejected $kind before inspection"
    ack="$("$embedded" link status --channel offline --seq 1)"
    [[ "$(plutil -extract status raw - <<< "$ack")" == rejected &&
       "$(plutil -extract message raw - <<< "$ack")" == "inspection only" ]] || fail "Unexpected $kind acknowledgement"
    printf 'Verified offline transfer and host inspection · %s layout %s\n' "$kind" "$major"
)

verify_motion_recovery() {
    local project="$volume/Examples/Recovery.nmotionproject" spec pose row out learned model report
    "$tool" getups "$sample" --out "$PWD/Generated.nmotionproject" >/dev/null
    cmp "$project" Generated.nmotionproject || fail "Recovery project does not match its generator"
    "$tool" features "$project" --out "$PWD/Recovery.nmotiondb"
    "$embedded" train "$project" --out "$PWD/Recovery.nmotion"
    xcrun --sdk macosx clang -std=c99 -O2 -Wall -Wextra -Werror -I"$volume/Runtime" \
        "$volume/Examples/recovery.c" -lm -o recovery-host
    for spec in prone:0 supine:96 left:192 right:288; do
        pose="$(printf '%s' "$spec" | cut -d: -f1)"
        row="$(printf '%s' "$spec" | cut -d: -f2)"
        for model in Recovery.nmotion Recovery.nmotiondb; do
            out="$PWD/$model-$pose"
            learned=false
            if [[ "$model" == Recovery.nmotion ]]; then learned=true; fi
            "$tool" recover "$PWD/$model" --pose "$pose" --out "$out" >/dev/null
            exact_files "$out" Input.nhof Frames.nhof report.json
            report="$out/report.json"
            [[ "$(plutil -extract learned raw -expect bool "$report")" == "$learned" &&
               "$(plutil -extract matchedSource raw "$report")" == "$pose" &&
               "$(plutil -extract matchedRow raw "$report")" == "$row" &&
               "$(plutil -extract normalAtTick raw "$report")" == 97 &&
               "$(plutil -extract frames raw "$report")" == 127 &&
               "$(plutil -extract packetBytes raw "$report")" == 1020 &&
               "$(stat -f %z "$out/Input.nhof")" == 1020 &&
               "$(stat -f %z "$out/Frames.nhof")" == 129540 ]] || fail "Wrong recovery trajectory for $model and $pose"
            "$embedded" recover "$PWD/$model" --state "$out/Input.nhof" --out "$out-replay" >/dev/null
            cmp "$out/Frames.nhof" "$out-replay/Frames.nhof" || fail "Recovery state replay changed for $model and $pose"
            ./recovery-host "$model" "$out/Input.nhof" "$out-host.nhof" >host.txt
            grep -Fq "row $row. Normal control after 1.616667 seconds." host.txt ||
                fail "Unexpected C host return time or row"
            [[ "$(stat -f %z "$out-host.nhof")" == 129540 ]] || fail "Incomplete recovery host stream"
            # The first 97 packets cover the get-up. Controller arithmetic in
            # the remaining 30 can differ slightly between C and Swift builds.
            head -c 98940 "$out/Frames.nhof" >swift.nhof
            head -c 98940 "$out-host.nhof" >native.nhof
            cmp native.nhof swift.nhof || fail "Host disagrees before control resumes"
        done
    done
    verify_layout_link "$PWD/Recovery.nmotion" nmotion 3
    echo 'Motion recovery verified · four starts × two models · 127 packets replayed · get-up packets match C through tick 96.'
}

verify_skin_reactions() {
    local report="$PWD/Reaction.json" legacy="$work/surface-check/Arm.nskinmodel"
    "$tool" train "$sample" --out "$PWD/Reaction.nskinmodel" --reactions
    [[ "$(stat -f %z Reaction.nskinmodel)" == "$(( $(stat -f %z "$legacy")+940 ))" ]] ||
        fail "Expected 16 trailer bytes plus 12 per handle"
    "$embedded" check-reactions "$sample" --vectors "$PWD/Parity.csv" >"$report"
    "$tool" check-reactions "$sample" >Repeat.json
    cmp "$report" Repeat.json || fail "The signed tools disagreed on the force study"
    [[ "$(plutil -extract passed raw "$report")" == 77 && "$(plutil -extract total raw "$report")" == 77 &&
       "$(plutil -extract hold.stable raw -expect bool "$report")" == true &&
       "$(plutil -extract hold.rateHz raw "$report")" == 240 &&
       "$(plutil -extract hold.frames raw "$report")" == 144000 &&
       "$(plutil -extract undampedControl.stable raw -expect bool "$report")" == false &&
       "$(plutil -extract unstableControl.stable raw -expect bool "$report")" == false ]] ||
        fail "Incorrect isolated load, hold or negative-control result"
    awk -v a="$(plutil -extract hold.initialJoules raw "$report")" \
        -v b="$(plutil -extract hold.peakJoules raw "$report")" \
        -v c="$(plutil -extract hold.finalJoules raw "$report")" \
        'BEGIN {exit !(a>0 && b==a && c>=0 && c<1e-12)}' || fail "Energy grew in the damped hold"
    "$tool" check-reactions "$sample" --paired >Paired.json
    [[ "$(plutil -extract passed raw Paired.json)" == 106 && "$(plutil -extract total raw Paired.json)" == 106 ]] ||
        fail "Unexpected paired-load study"
    "$embedded" check-reactions "$sample" --depth-mm 20 --handle 0 >Deep.json
    if [[ "$precision" == 1 ]]; then
        [[ "$(plutil -extract passed raw Deep.json)" == 1 &&
           "$(plutil -extract results.0.withinLimit raw -expect bool Deep.json)" == true ]] ||
            fail "Refined deep reference missed the force bound"
        awk -v j="$(plutil -extract results.0.minimumDeterminant raw Deep.json)" \
            -v e="$(plutil -extract results.0.relativeError raw Deep.json)" \
            'BEGIN {exit !(j>0 && e>=0 && e<=0.2)}' || fail "Inversion or deep force error"
    else
        [[ "$(plutil -extract passed raw Deep.json)" == 0 ]] || fail "Inverted reference was counted as valid"
    fi
    xcrun --sdk macosx clang++ -std=c++17 -O2 -Wall -Wextra -Werror \
        "$volume/Runtime/check_reactions.cpp" -o check-reactions
    ./check-reactions Reaction.nskinmodel Parity.csv | tee parity.txt
    grep -Fq '96 poses, 432 contacts' parity.txt || fail "Missing portable force comparison"
    verify_layout_link "$PWD/Reaction.nskinmodel" nskinmodel 4
    echo 'Skin loads verified · 77 isolated and 106 paired · ten-minute lagged hold · deep reference and negative controls checked.'
}

verify_light_states() {
    local project="$volume/Examples/Shutters.nlightproject" report field member mixed base
    plutil -extract input raw -expect string "$project" | base64 -d | cmp - "$volume/Examples/Shutters.gltf" ||
        fail "Embedded shutter mesh differs from the example"
    "$tool" states "$project" --groups "$volume/Examples/Shutters.json" --out "$PWD/Rebuilt.nlightproject" >/dev/null
    cmp "$project" Rebuilt.nlightproject || fail "Shutter groups do not reproduce the editable project"
    "$tool" state-bake "$project" --out "$PWD/Bake"
    "$embedded" state-bake "$PWD/Rebuilt.nlightproject" --out "$PWD/Replay"
    for member in Bake Replay; do
        exact_files "$member" States.nlight Report.json nlight_decoder.h nlight_decode.metal
        cmp "$member/nlight_decoder.h" "$volume/Runtime/nlight_decoder.h"
        cmp "$member/nlight_decode.metal" "$volume/Runtime/nlight_decode.metal"
    done
    # Report.json contains live timings. Compare the asset, not elapsed time.
    cmp Bake/States.nlight Replay/States.nlight || fail "Shutter state model changed between signed tools"
    report=Bake/Report.json
    field="$PWD/Bake/States.nlight"
    [[ "$(plutil -extract endpoints raw "$report")" == 4 &&
       "$(plutil -extract endpoints.0.variant raw "$report")" == Open &&
       "$(plutil -extract endpoints.1.variant raw "$report")" == Ajar &&
       "$(plutil -extract endpoints.2.variant raw "$report")" == Raised &&
       "$(plutil -extract endpoints.3.variant raw "$report")" == Unchanged &&
       "$(plutil -extract endpoints.3.changedCells raw "$report")" == 0 &&
       "$(plutil -extract overlap.affected raw "$report")" -gt 0 &&
       "$(plutil -extract totalBytes raw "$report")" == "$(stat -f %z "$field")" ]] ||
        fail "Invalid shutter bake endpoints or empty overlap"
    base="$("$tool" state-decode "$field" 0,0,0,0 0.7 0 1 0 1 0)"
    mixed="$("$embedded" state-decode "$field" 1,0,0.5,0 0.7 0 1 0 1 0)"
    if "$tool" state-decode "$field" 1,1,0,0 0.7 0 1 0 1 0 >invalid.txt 2>&1; then
        fail "Two simultaneous variants of one door were accepted"
    fi
    xcrun --sdk macosx clang -std=c99 -O2 -Wall -Wextra -Werror -I"$volume/Runtime" \
        "$volume/Examples/state_decode.c" -lm -o decode-host
    ./decode-host "$field" 1 0 0.5 0 >rgb.txt
    printf '%s\n%s\n' "$mixed" "$base" >>rgb.txt
    awk 'NF!=3 {exit 1}
         { for(i=1;i<=3;i++) {
             if ($i !~ /^[0-9]+([.][0-9]+)?([eE][-+]?[0-9]+)?$/ || $i<0 || $i>100) exit 1
             if (NR==1) ref[i]=$i
             if (NR==2 && ($i-ref[i]>1e-5 || ref[i]-$i>1e-5)) exit 1
             if (NR==3 && ($i-ref[i]>0.001 || ref[i]-$i>0.001)) changed=1
         } }
         END { if (NR!=3 || !changed) exit 1 }' rgb.txt || fail "Static or divergent shutter lighting sample"
    verify_layout_link "$field" nlight 3
    echo 'Shutters verified · four variants · deterministic NLGT · C and signed CLI agree · conflicting variants rejected.'
}

verify_three_caves() {
    local rules="$volume/Examples/ThreeCaves.json" manifest
    "$tool" volume "$sample" --rules "$rules" --out "$PWD/Valley.terrainproject"
    "$embedded" export "$PWD/Valley.terrainproject" --out "$PWD/Valley.terrain"
    "$tool" volume "$sample" --rules "$rules" --out "$PWD/Replay.terrain"
    diff -qr Valley.terrain Replay.terrain || fail "Direct and editable ThreeCaves exports disagree"
    manifest=Valley.terrain/manifest.json
    exact_files Valley.terrain/volume bricks.json sdf.i16 material.u8
    [[ "$(plutil -extract volume.layers raw Valley.terrainproject)" == 10 &&
       "$(plutil -extract layers raw Valley.terrain/volume/bricks.json)" == 10 &&
       "$(plutil -extract volume.denseBrickCount raw "$manifest")" == 153 &&
       "$(plutil -extract volume.vertices raw "$manifest")" == 137497 &&
       "$(plutil -extract volume.triangles raw "$manifest")" == 273572 ]] ||
        fail "Unexpected ThreeCaves layers, bricks or mesh counts"
    "$embedded" volume-check "$PWD/Valley.terrain"
    echo 'ThreeCaves verified · direct and editable terrain exports byte-identical.'
}

verify_calibration() {
    local take binary dir status
    for take in 1 2; do
        binary="$tool"
        if [[ "$take" == 2 ]]; then binary="$embedded"; fi
        dir="$PWD/Rehearsal$take"
        "$binary" calibrate start "$sample" --seed 73 --repetitions 2 --out "$dir" >start.txt
        "$binary" calibrate pair "$dir" >pair.txt
        status="$("$binary" calibrate status "$dir")"
        exact_files "$dir" plan.json plan.sha256 pair-01/A.s8 pair-01/B.s8
        [[ "$status" == *'Rehearsal only.'* && "$status" == *'0/8 responses'* && "$status" == *'No device output.'* &&
           "$(plutil -extract mode raw "$dir/plan.json")" == rehearsal &&
           "$(plutil -extract seed raw "$dir/plan.json")" == 73 &&
           "$(plutil -extract repetitions raw "$dir/plan.json")" == 2 &&
           "$(stat -f %z "$dir/pair-01/A.s8")" == 24000 && "$(stat -f %z "$dir/pair-01/B.s8")" == 24000 ]] ||
            fail "Calibration was not a fresh seeded rehearsal"
        if cmp -s "$dir/pair-01/A.s8" "$dir/pair-01/B.s8"; then fail "Calibration alternatives are identical"; fi
    done
    # Session IDs and timestamps belong to the run. Stimulus files must agree.
    diff -qr Rehearsal1/pair-01 Rehearsal2/pair-01 || fail "Seeded rehearsal bytes differ"
    echo 'Haptic rehearsal verified · two matching seeded pairs · zero responses · no playback or controller access.'
}

verify_precision() (
    [[ "$precision" == 1 ]] || return 0
    mkdir -m 700 "$work/recovery-check/precision"
    cd "$work/recovery-check/precision"
    case "$cli" in
        neural-motion)
            "$tool" lock-feet "$sample" --out "$PWD/Locked.nmotionproject"
            "$embedded" evaluate "$PWD/Locked.nmotionproject" >Locked.json
            local controller
            [[ "$(plutil -extract contactPairs raw Locked.json)" == 140 ]] || fail "Contact set changed"
            for controller in database learned runtimeDatabase runtimeLearned; do
                [[ "$(plutil -extract "${controller}LimitedFootFrames" raw Locked.json)" == 0 ]] ||
                    fail "Unresolved plant frames"
                plutil -extract "${controller}LockedSpatialSlipMetersPerSecond" raw Locked.json |
                    awk '{exit !($1>=0 && $1<0.005)}' || fail "Locked ankle drift"
            done
            echo 'Support verified · four controller paths under 5 mm/s spatial drift across 140 pairs.'
            ;;
        terrain-studio)
            local seed="$work/recovery-check/Valley.terrain/height.u16"
            "$tool" import-height "$seed" --origin-m 600000,6100000,-120 --out "$PWD/Raw.terrainproject"
            "$embedded" export "$PWD/Raw.terrainproject" --out "$PWD/Loaded.terrain"
            cmp "$seed" Loaded.terrain/height.u16
            local args=("$PWD/Raw.terrainproject" --ticks 3 --rain-mm 1 --dig 0,20,20,10 --dig 3,20,20,25)
            "$tool" simulate "${args[@]}" --out "$PWD/A.terrain" > first.json
            "$embedded" simulate "${args[@]}" --out "$PWD/B.terrain" > second.json
            diff -qr A.terrain B.terrain
            cmp first.json second.json
            [[ "$(plutil -extract digs raw first.json)" == 2 ]] || fail "Missing cuts"
            "$tool" water-check "$PWD/A.terrain" >/dev/null
            echo 'Live water verified · original heights and replayed simulation agree byte for byte.'
            ;;
        face-animation)
            local rig="$volume/Examples/RigGrid.gltf"
            "$tool" rig-info "$rig" > Rig.json
            "$tool" bake "$volume/Examples/Closures.speech-info.json" --emotion happy --out "$PWD/Line.facetrack"
            "$embedded" convert "$PWD/Line.facetrack" --rig "$rig" --out "$PWD/Animated.gltf"
            [[ "$(plutil -extract animations raw Animated.gltf)" -gt 0 ]] || fail "Missing morph animation"
            [[ "$(plutil -extract slots raw Rig.json)" == 52 ]] || fail "Expected all facial channels"
            xcrun --sdk macosx clang -std=c99 -O2 -Wall -Wextra -Werror -I "$volume/Runtime" \
                "$volume/Runtime/face.c" "$volume/Tests/Runtime/morphs.c" -lm -o morph-host
            ./morph-host "$PWD/Line.facetrack" > cpu-rig.txt
            grep -Fq '96 frames, 52 channels in reverse order, extra weight preserved' cpu-rig.txt ||
                fail "The C99 rig host did not map the closure fixture."
            echo 'Rig mapping verified · external rig with 52 matched channels and an extra default preserved.'
            ;;
        neural-light)
            "$tool" compare "$sample" --cpu --json --out "$PWD/Matched" > Comparison.json
            [[ "$(plutil -extract heldOutCount raw Comparison.json)" == 840 &&
               "$(plutil -extract leakSetCount raw Comparison.json)" == 396 &&
               "$(plutil -extract wallSamples raw Comparison.json)" == 396 ]] || fail "Unexpected room visibility set"
            local f
            for f in Field.nlight Visibility.nprobe Order2.nprobe Order1.nprobe; do
                [[ "$(stat -f %z "Matched/$f")" == 17248 ]] || fail "Unmatched payload size"
                "$embedded" decode "$PWD/Matched/$f" 1 0 1 0 1 0 > "$f.rgb"
                awk 'NF!=3 || $1+$2+$3<=0 {exit 1} END {if (NR!=1) exit 1}' "$f.rgb"
            done
            echo 'Matched grids verified · four 17,248-byte decoders · 396 blocked paths.'
            ;;
        svo-bake)
            local stroke=0.2,0.5,0.02,0.8,0.5,0.02,0.04 base="$PWD/Base.svoproject"
            local paint=(--edit "paint-capsule,$stroke,chalk" --edit "roughness-capsule,$stroke,32")
            "$tool" recipe "$volume/Examples/Cube.obj" --solid --cell-cm 1.5 --out "$base"
            "$tool" repaint "$base" "${paint[@]}" --out "$PWD/Local.svo" --json > Local.json
            "$embedded" bake "$base" "${paint[@]}" --out "$PWD/Full.svo"
            "$tool" edit-log "$base" --edit "paint-capsule,$stroke,chalk" --out "$PWD/Test.svoedits"
            "$tool" append "$base" "$PWD/Test.svoedits" --expect-count 1 --edit "roughness-capsule,$stroke,32"
            "$embedded" replay "$base" "$PWD/Test.svoedits" --expect-count 2 --out "$PWD/Replay.svo"
            cmp Local.svo Full.svo
            cmp Replay.svo Full.svo
            echo 'Capsule paint verified · local snapshot, full bake and two-operation replay identical.'
            ;;
        haptic-composer)
            "$tool" press "$sample" --material wood --depths-um 0,2,7,16,29,49,75,106,141,180 \
                --yield-n 450 --on-yield break --out "$PWD/Curve.hapticrules" > Curve.json
            "$embedded" press-sweep "$PWD/Curve.hapticrules" > Sweep.json
            [[ "$(plutil -extract transport raw Sweep.json)" == offline &&
               "$(plutil -extract reports raw Sweep.json)" == 2 &&
               "$(plutil -extract clicks raw Sweep.json)" == 1 &&
               "$(plutil -extract fractures raw Sweep.json)" == 1 &&
               "$(plutil -extract finalOff raw -expect bool Sweep.json)" == true ]] || fail "Offline press adapter failed"
            echo 'Press sweep verified · nonlinear depths, yield and release without a device.'
            ;;
    esac
)

verify_field() (
    [[ "$field_tests" == 1 ]] || return 0
    mkdir -m 700 "$work/recovery-check/field"
    cd "$work/recovery-check/field"
    case "$cli" in
        neural-motion)
            "$tool" holdout --synthetic > Holdout.json
            "$embedded" holdout --synthetic > Embedded.json
            cmp Holdout.json Embedded.json || fail "Holdout changed between shipped tools"
            [[ "$(plutil -extract playbackComplete raw -expect bool Holdout.json)" == true &&
               "$(plutil -extract runs raw Holdout.json)" == 2 ]] || fail "Incomplete whole-take playback"
            for rig in 0 1; do
                local run="runs.$rig"
                [[ "$(plutil -extract "$run.audit.fitFrames" raw Holdout.json)" == 768 &&
                   "$(plutil -extract "$run.training" raw Holdout.json)" == 4 &&
                   "$(plutil -extract "$run.takes" raw Holdout.json)" == 6 ]] || fail "Wrong holdout partition"
                for take in 0 1 2 3 4 5; do
                    [[ "$(plutil -extract "$run.takes.$take.predictions.cNearestRowDisagreements" raw Holdout.json)" == 0 ]] ||
                        fail "C99 and Swift chose different neighbours"
                done
                for path in 1 3; do
                    local item="$run.playback.$path"
                    [[ "$(plutil -extract "$item.landing" raw Holdout.json)" == hostPlan &&
                       "$(plutil -extract "$item.completedTicks" raw Holdout.json)" == 360 &&
                       "$(plutil -extract "$item.limitedTicks" raw Holdout.json)" == 0 ]] ||
                        fail "Unfinished planned landing"
                done
            done
            echo 'Whole takes verified · four training takes and six held back per rig · C and Swift neighbours matched.'
            ;;
        neural-skin)
            local arm="$volume/Examples/Dents.nskinproject"
            "$tool" train "$arm" --out "$PWD/Host.nskinmodel" --reactions
            "$embedded" check-reactions "$arm" --off-handle --profile --depth-mm 10 --vectors "$PWD/Point.csv" > Point.json
            [[ "$(plutil -extract total raw Point.json)" == 77 &&
               "$(plutil -extract nearestPassed raw Point.json)" == 30 &&
               "$(plutil -extract trainingDepth raw -expect bool Point.json)" == false &&
               "$(plutil -extract fittedPassed raw Point.json)" == 77 ]] || fail "Unexpected arm profile"
            xcrun --sdk macosx clang -std=c99 -O2 -Wall -Wextra -Werror "$volume/Runtime/check_host.c" -lm -o contact
            ./contact Host.nskinmodel Point.csv > Contact.txt
            grep -Fq 'sites=77 ' Contact.txt && grep -Fq 'off-centre-implicit ' Contact.txt || fail "Missing C99 host evidence"
            echo 'Contact host verified · 77 locations at 10 mm · passed both unstable controls and the off-centre hold.'
            ;;
        terrain-studio)
            "$tool" scatter "$sample" --rules "$volume/Examples/Forest.json" --out "$PWD/Forest.terrainproject"
            "$embedded" scatter-refresh "$PWD/Forest.terrainproject" "$volume/Examples/Glade.terrainproject" --runs 3 > Glade.json
            [[ "$(plutil -extract tiles raw Glade.json)" == 16 &&
               "$(plutil -extract regenerated raw Glade.json)" == 1 &&
               "$(plutil -extract spacingChecked raw Glade.json)" == 4 &&
               "$(plutil -extract instances raw Glade.json)" == 1227 &&
               "$(plutil -extract equalBytesPerRun raw Glade.json)" == 32623 ]] || fail "Unexpected placement refresh"
            echo 'Placement verified · one tile regenerated · four checked · all 32,623 bytes matched.'
            ;;
        svo-bake)
            local obj="$volume/Examples/Grazing.obj"
            "$tool" refine "$obj" --cell-cm 25 --out "$PWD/Sheets"
            "$embedded" bake "$obj" --cell-cm 25 --out "$PWD/Surface.svo"
            cmp Surface.svo Sheets/Scene.svo || fail "Precise ray pair changed base octree"
            "$embedded" compare "$obj" --cell-cm 25 --width 128 --refine --json > Rays.json
            [[ "$(plutil -extract refined_missed_triangle_hits raw Rays.json)" == 0 &&
               "$(plutil -extract refined_extra_hits raw Rays.json)" == 0 &&
               "$(plutil -extract refined_matched_hits raw Rays.json)" -gt 0 ]] || fail "Refinement changed coverage"
            xcrun --sdk macosx clang++ -std=c++23 -O2 -Wall -Wextra -Werror "$volume/Tests/Runtime/refine.cpp" -o refine-test
            ./refine-test Sheets/Scene.svo Sheets/Scene.svorefine grazing > Host.txt
            grep -Fq '100000 rays' Host.txt || fail "Missing ray stress study"
            echo 'Precision rays verified · base octree unchanged · 100,000 independent portable rays.'
            ;;
        neural-light)
            local bake="$PWD/Correction" stats="Correction/Report.json"
            "$tool" state-bake "$volume/Examples/Shutters.nlightproject" --out "$bake" --corrections
            cmp "$work/recovery-check/Bake/States.nlight" "$bake/States.nlight" || fail "Correction changed the base field"
            [[ "$(plutil -extract corrections.bytes raw "$stats")" == "$(stat -f %z "$bake/States.nlrc")" &&
               "$(plutil -extract corrections.bytes raw "$stats")" -le "$(plutil -extract corrections.budget raw "$stats")" ]] ||
                fail "Invalid correction size"
            local pose=corrections.checks.15
            [[ "$(plutil -extract "$pose.first" raw "$stats")" == 0 &&
               "$(plutil -extract "$pose.second" raw "$stats")" == 2 &&
               "$(plutil -extract "$pose.receivers" raw "$stats")" == 448 ]] || fail "Missing Open and Raised pair"
            awk -v a="$(plutil -extract "$pose.ordered.relativeMSE" raw "$stats")" \
                -v b="$(plutil -extract "$pose.corrected.relativeMSE" raw "$stats")" \
                'BEGIN {exit !(b>=0 && b<a)}' || fail "Open and Raised error failed to improve"
            "$embedded" state-decode "$bake/States.nlight" 1,0,1,0 0.7 0 1 0 1 0 \
                --corrections "$bake/States.nlrc" > RGB.txt
            "$work/recovery-check/decode-host" "$bake/States.nlight" 1 0 1 0 \
                --corrections "$bake/States.nlrc" >> RGB.txt
            awk 'NF!=3 {exit 1}
                NR==1 {for (i=1;i<=3;i++) v[i]=$i}
                NR==2 {for (i=1;i<=3;i++) if (($i-v[i])^2 > 1e-10) exit 1}
                END {if (NR!=2) exit 1}' RGB.txt || fail "Corrected lighting diverged between C99 and the embedded CLI"
            echo 'Light correction verified · base bytes preserved · C99 and native output agree.'
            ;;
        face-animation)
            local model="$volume/Examples/Sorrel.gltf"
            local line=("$volume/Examples/Closures.speech-info.json" --emotion happy --seed 42
                        --targets "$volume/Examples/Moving.targets.json" --reactions "$volume/Examples/Reactions.json")
            cmp "$model" "$resources/Sorrel.gltf" || fail "Bundled Sorrel differs from the example"
            "$tool" rig-info "$model" > Model.json
            [[ "$(plutil -extract slots raw Model.json)" == 52 ]] || fail "Missing portrait channels"
            "$tool" bake "${line[@]}" --out "$PWD/Line.facetrack"
            "$tool" bake "${line[@]}" --rig "$model" --out "$PWD/Direct.gltf"
            "$embedded" convert "$PWD/Line.facetrack" --rig "$model" --out "$PWD/Converted.gltf"
            cmp Direct.gltf Converted.gltf || fail "Rig conversion differs from direct performance export"
            [[ "$(plutil -extract animations raw Direct.gltf)" -gt 0 ]] || fail "No animated portrait"
            echo 'Sorrel verified · 52 channels · direct and round-trip glTF bytes matched.'
            ;;
        haptic-composer)
            for language in en ja; do
                plutil -extract 'Start 12-second test' raw -expect string "$resources/$language.lproj/Localizable.strings" >/dev/null
            done
            xcrun otool -L "$app/Contents/MacOS/$app_name" > Libraries.txt
            grep -Fq '/GameController.framework/' Libraries.txt || fail "Missing controller bridge"
            echo 'Controller panel verified · linked framework and two localizations · no device accessed.'
            ;;
    esac
)

verify_recovery() (
    case "$cli" in
        neural-motion|neural-skin|neural-light|terrain-studio|haptic-composer|svo-bake|face-animation) ;;
        *) return 0 ;;
    esac
    mkdir -m 700 "$work/recovery-check"
    cd "$work/recovery-check"
    case "$cli" in
        neural-motion) verify_motion_recovery ;;
        neural-skin) verify_skin_reactions ;;
        neural-light) verify_light_states ;;
        terrain-studio) verify_three_caves ;;
        haptic-composer) verify_calibration ;;
    esac
    verify_precision
    verify_field
)

verify_signature "$dmg" "$identifier.dmg" dmg
if [[ "$notarized" == 1 ]]; then verify_ticket "$dmg" dmg; fi
hdiutil verify -quiet "$dmg"
available="$(df -Pk /private/tmp | awk 'NR==2 {print $4}')"
[[ $available -ge 41943040 ]] || fail "Under 40 GiB available in /private/tmp"
work="$(mktemp -d /private/tmp/studio-recovery.XXXXXXXX)"
volume="$work/volume"
scratch="$work/cwd"
mkdir -p "$volume" "$scratch"

# This name is freshly allocated in a mode-0700 directory by this process.
# Detach by this mount point only and never force unmount, including on a failed attach.
mounted_here() { /sbin/mount | awk -v point="$volume" '$2=="on" && $3==point {found=1} END {exit !found}'; }
cleanup() {
    result=$?
    trap - EXIT INT TERM HUP
    set +e
    cd /private/tmp
    if mounted_here; then
        for delay in 0 1 2; do
            sleep "$delay"
            hdiutil detach -quiet "$volume" && break
        done
        if mounted_here; then
            printf 'FAIL: unable to detach the private volume at %s\n' "$volume" >&2
            exit 1
        fi
        printf 'Detached %s\n' "$volume"
    fi
    # Delete only files generated by this script, never anything under the volume.
    if [[ "$work" == /private/tmp/studio-recovery.???????? && -d "$work" ]]; then
        rm -f "$scratch/history.jsonl" "$work/inspection.json" "$work/decoder/nlight_decoder.h" "$work/decoder/nlight_decode.metal" "$work/attach.plist" "$work/listed.txt" "$work/shipped.txt"
        if [[ -d "$work/decoder" ]]; then rmdir "$work/decoder" || result=1; fi
        if [[ -d "$work/history-check" && ! -L "$work/history-check" ]]; then
            rm -f "$work/history-check/Enrolled.$ext" "$work/history-check/Restored.$ext"
            rmdir "$work/history-check" || result=1
        fi
        # Includes the fresh Terrain export and any channel files left by a failed check.
        if [[ -d "$work/link-check" && ! -L "$work/link-check" ]]; then
            find -x "$work/link-check" -depth -delete || result=1
        fi
        if [[ -d "$work/surface-check" && ! -L "$work/surface-check" ]]; then
            find -x "$work/surface-check" -depth -delete || result=1
        fi
        for generated in recovery-check extra; do
            if [[ -d "$work/$generated" && ! -L "$work/$generated" ]]; then
                find -x "$work/$generated" -depth -delete || result=1
            fi
        done
        if [[ -d "$volume" ]]; then rmdir "$volume" || result=1; fi
        rmdir "$scratch" "$work" || result=1
    fi
    if [[ "$result" -eq 0 ]]; then
        if [[ "$notarized" == 1 ]]; then printf 'PASS %s (signed and notarized)\n' "$name"
        else printf 'PASS %s (signed only, not notarized)\n' "$name"; fi
    fi
    exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$volume" -plist "$dmg" > "$work/attach.plist"
mounted_here || fail "The image did not mount at its private directory"
volume_info="$(/sbin/mount | awk -v p="$volume" '$2=="on" && $3==p')"
[[ "$volume_info" == *read-only* && "$volume_info" == *nobrowse* ]] || fail "Unexpected mount flags: $volume_info"
printf 'Read-only private mount %s\n' "$volume"
app="$volume/$app_name.app"
tool="$volume/Command Line/$cli"
embedded="$app/Contents/MacOS/$cli"
resources="$app/Contents/Resources"
sample="$volume/Examples/Sample.$ext"
plist="$app/Contents/Info.plist"
[[ -d "$app" && ! -L "$app" && -x "$tool" && ! -L "$tool" ]] || fail "Missing app or CLI"
[[ -L "$volume/Applications" && "$(readlink "$volume/Applications")" == /Applications ]] || fail "Unexpected Applications shortcut"
label="$(diskutil info -plist "$volume" | plutil -extract VolumeName raw -expect string -)"
[[ "$label" == "$app_name $image_version" ]] || fail "Unexpected disk image volume label: $label"
printf 'Volume label verified · %s\n' "$label"
for file in "$sample" "$volume/CONTRIBUTING.md" "$volume/Read Me.txt" "$volume/LICENSE" "$volume/NOTICE" \
            "$volume/README.md" "$volume/THIRD_PARTY_NOTICES.md" "$volume/docs/Engine.md" \
            "$app/Contents/Resources/Assets.car" "$app/Contents/Resources/default.metallib" "$plist"; do
    [[ -f "$file" && -s "$file" && ! -L "$file" ]] || fail "Missing or unsafe payload file: $file"
done
if [[ -n "$manifest" ]]; then
    exact_payload
else
exact_files "$volume/Command Line" "$cli"
exact_files "$volume/docs" "${docs[@]}"
exact_files "$volume/Examples" "${examples[@]}"
exact_files "$volume/Resources" IconArtwork/Previews/Default-128.png
exact_files "$volume/Runtime" "${runtime[@]}"
exact_files "$resources/Runtime" "${runtime[@]}"
for member in "${runtime[@]}"; do
    cmp "$volume/Runtime/$member" "$resources/Runtime/$member" || fail "Embedded runtime differs: $member"
done
case "$cli" in
    terrain-studio|svo-bake|face-animation)
        [[ -d "$volume/Tests" && ! -L "$volume/Tests" ]] || fail "Missing public runtime tests"
        exact_files "$volume/Tests/Runtime" "${tests[@]}" ;;
    *) [[ ! -e "$volume/Tests" && ! -L "$volume/Tests" ]] || fail "Unexpected Tests directory" ;;
esac
fi
diff -qr "$volume/Runtime" "$resources/Runtime" || fail "Embedded runtime differs"
printf 'Verified %s runtime files and %s examples · public documentation present\n' "${#runtime[@]}" "${#examples[@]}"
[[ "$(plutil -extract CFBundleName raw "$plist")" == "$app_name" ]] || fail "Application label mismatch"
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "$identifier" ]] || fail "Bundle ID mismatch"
[[ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" == 27.* ]] || fail "Expected macOS 27"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
[[ "$version" == "$image_version" ]] || fail "App version and image name differ"
[[ "$(head -n 1 "$volume/Read Me.txt")" == "$label" ]] || fail "Read Me and volume labels differ"
grep -Fq "Command Line" "$volume/Read Me.txt" || fail "Expected standalone CLI instructions"
exe="$(plutil -extract CFBundleExecutable raw "$plist")"
[[ "$exe" == "$app_name" && -x "$app/Contents/MacOS/$exe" ]] || fail "Invalid executable path"
exact_files "$app/Contents/MacOS" "$exe" "$cli"
[[ -x "$embedded" && ! -L "$embedded" ]] || fail "Missing executable embedded CLI"
cmp "$tool" "$embedded" || fail "Standalone and embedded CLI differ"
lipo -verify_arch arm64 "$app/Contents/MacOS/$exe"
lipo -verify_arch arm64 "$tool"
verify_signature "$app" "$identifier" app
verify_signature "$tool" "$identifier.cli" cli
verify_signature "$embedded" "$identifier.cli" embedded-cli
if [[ "$notarized" == 1 ]]; then verify_ticket "$app" app; fi
[[ "$(plutil -extract format raw "$sample")" == "$identifier" && "$(plutil -extract version raw "$sample")" == 1 ]] || fail "Unexpected sample type or version"
cd "$scratch"
if [[ -n "$manifest" ]]; then
    [[ "$("$tool" --version)" == "$cli $version" ]] || fail "The command-line tool reports another version"
fi
external_help="$("$tool" --help)"
[[ "$external_help" == "$("$embedded" --help)" && "$external_help" == *"bench report "* ]] ||
    fail "CLI help diverged or lacks the benchmark command"
"$tool" inspect "$sample" > "$work/inspection.json"
for key in name version format; do
    [[ "$(plutil -extract "$key" raw "$work/inspection.json")" == "$(plutil -extract "$key" raw "$sample")" ]] || fail "Sample inspection returned an incorrect $key"
done
printf 'Shipped CLI inspected %s (%s) outside the volume\n' "$(basename "$sample")" "$(plutil -extract name raw "$work/inspection.json")"
if [[ "$cli" == neural-light ]]; then
    "$tool" export-decoder --out "$work/decoder"
    for file in nlight_decoder.h nlight_decode.metal; do
        [[ -s "$work/decoder/$file" ]] || fail "Missing exported decoder $file"
        cmp "$work/decoder/$file" "$volume/Runtime/$file" || fail "Decoder differs from shipped $file"
    done
    printf 'Both exported decoder files match the shipped runtime.\n'
fi
if [[ "$cli" == face-animation ]]; then
    [[ -s "$volume/Examples/Closures.speech-info.json" && -s "$volume/Examples/Closures.chunks.jsonl" ]] || fail "Missing speech fixture"
    [[ "$(plutil -extract visemes.0.viseme raw "$volume/Examples/Closures.speech-info.json")" == "PP" ]] || fail "Invalid closure fixture"
    [[ "$(plutil -extract phonemeTrack.0.phoneme raw "$volume/Examples/Closures.speech-info.json")" == "M" ]] || fail "Unexpected first phoneme"
elif [[ "$cli" == haptic-composer ]]; then
    [[ "$(plutil -extract schemaVersion raw "$volume/Examples/ContactBench.json")" == "1" ]] || fail "Unexpected bench schema"
    [[ "$(plutil -extract events.0.kind raw "$volume/Examples/ContactBench.json")" == "impact" ]] || fail "Unexpected first contact"
fi
if [[ "$cli" == terrain-studio ]]; then
    [[ -x "$volume/Examples/Interop/run.sh" ]] || fail "Terrain interoperability script is not executable"
fi
for locale in en ja; do
    catalog="$app/Contents/Resources/$locale.lproj/Localizable.strings"
    [[ -f "$catalog" && ! -L "$catalog" && -s "$catalog" ]] || fail "Missing $locale localization"
    plutil -lint -s "$catalog"
    expected_label="Open Demo"
    if [[ "$locale" == ja ]]; then expected_label="デモを開く"; fi
    [[ "$(plutil -extract 'Open Demo' raw -expect string "$catalog")" == "$expected_label" ]] ||
        fail "Open Demo menu label missing or incorrect for $locale"
    printf '%s localization and menu label verified\n' "$locale"
done
verify_benchmark "$tool"
verify_history
if [[ "$cli" == face-animation || "$cli" == haptic-composer ]]; then
    extra="$work/extra"
    mkdir -m 700 "$extra"
    if [[ "$cli" == face-animation ]]; then
        for take in 1 2; do
            "$tool" bake "$volume/Examples/Closures.speech-info.json" --emotion happy --arc-text "$volume/Examples/Arc.txt" --arc-language en --out "$extra/Arc$take.facetrack"
        done
        cmp "$extra/Arc1.facetrack" "$extra/Arc2.facetrack"
        "$tool" convert "$extra/Arc1.facetrack" --out "$extra/Arc.json"
        [[ "$(plutil -extract emotionArc raw "$extra/Arc.json")" == 2 ]] || fail "Unexpected arc length"
        plutil -extract emotionArc.0.multiplier raw "$extra/Arc.json" | awk '{exit !($1>1)}'
        plutil -extract emotionArc.1.multiplier raw "$extra/Arc.json" | awk '{exit !($1<1)}'
        if grep -Fq 'I really love this' "$extra/Arc.json"; then fail "Unexpected input text in track"; fi
        echo 'Two deterministic expression changes, correct strength directions and no text in the exported track.'
    else
        for take in 1 2; do
            "$tool" bake --rules "$sample" --profiles --library "$extra/profiles$take"
        done
        diff -qr "$extra/profiles1" "$extra/profiles2"
        [[ "$(plutil -extract entries raw "$extra/profiles1/index.json")" == 14 ]] || fail "Unexpected profile count"
        [[ "$(find "$extra/profiles1" -type f | wc -l)" -eq 24 ]] || fail "Unexpected profile files"
        echo 'Two matching profile exports with 14 entries and 24 files.'
    fi
fi

verify_link
verify_surface
verify_recovery
