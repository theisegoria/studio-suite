# Studio Suite

Local development tools for the seven standalone macOS editors. Each public repository builds without this checkout. This project owns the shared offline [asset link](STUDIOLINK.md), its C99 receiver, [portable project history](STUDIO_PROJECT.md) and the [benchmark board](STUDIO_BENCH.md). It has no production network or game engine dependency.

## Source workspace

The local **Game Tools.xcworkspace** sits beside the seven clean public repositories. The **Game Tools** scheme selects all seven native test targets. **Game Tools Extended** adds Motion holdout and soak tests, full Skin contact cases and full-size Skin release preview, 1,000-sequence project history checks and long Voxel refinement tests. The extended run can take several minutes. Use an individual app scheme to launch an editor.

For a source-only ZIP, run the following from this directory after the repos have been pushed and their remote heads checked.

```sh
mkdir -p build
python3 -B script/workspace_source.py build/GameToolsSource.zip
```

The archive takes source files from each committed tree. The packer checks the configured GitHub origins, current branches, clean trees and local origin/main references. It does not contact GitHub. It resolves the two schemes against each app, CLI and test bundle, including their shared kit and companion libraries. It checks for product collisions, missing dependencies, cycles and disconnected libraries. Run `python3 -B script/test_workspace_source.py` for the layout checks.

The packer preserves script permissions, records commit IDs and adds per-file SHA-256 checksums. Use a new output name each time. The receiver needs Xcode and the extracted source folders. Python is only used here to prepare and check the archive.

## Build

Use macOS 27 and Xcode 27 on Apple silicon. Open `StudioSuite.xcodeproj` and select **Studio Suite** to build and run all three test targets. Choose **LinkCLI** or **BenchCLI** to run the corresponding command in the debugger. `project.yml` can regenerate the project with XcodeGen.

```sh
swift build -c release
swift test
./script/test_document.sh
./script/test_session.sh
./script/test_host.sh
./script/test_interruption.sh
```

`studio-link send` publishes an existing supported asset into a private channel. The app and CLI variants in each editor restrict publication to that tool’s formats. The shared command accepts all supported senders. The Swift and C code run without Python. The optional interruption harness uses Python 3 to orchestrate 1,000 short-lived test processes. See [the methodology](Tests/Interruption/README.md).

`studio-bench` reads histories recorded by each tool's `bench` command. Run it on one or more project directories or history files with `--out` pointing to a new report folder. Each report includes an HTML file and a Markdown table.

To investigate a noisy timing alert, [collect four fresh repeats](STUDIO_BENCH.md#confirm-a-numeric-alert) in a separate JSONL file and add `--confirm-with`. The original five-sample reference stays fixed. `--fail-on-confirmed` rejects pending evidence, confirmed regressions and immediate limit or hash failures.

## Project history

The seven tools include independent copies of StudioHistory and their own project replay tests. The app restores the window’s undo and redo actions from the saved cursor. Each tool accepts the same `history` subcommands. `STUDIO_HISTORY_LONG=1 swift test -c release` runs the full 1,000-sequence seeded suite. Run `./script/test_history.sh` in an editor checkout for file-level CLI checks, including recovery of the original sample. You can pass a current and previous CLI as its first and second arguments to check older-reader compatibility.

The document harness exercises the shared SwiftUI writer, a native document and undo manager, copy and reopen, budget changes, local asset references and verified game payloads. The example documents in the tool repositories stay in their original plain formats.

## Distribution

`Runtime/studiolink.h` is the portable receiver. `Examples/receiver.c` validates the transport and deliberately rejects updates. The Face Animation Studio project contains an example of a running host actually accepting and swapping a supported asset. `Examples/GameLinkButton.swift` is compiled in the editors because it uses their document and export APIs.

The seven tools pin copies under `script/studio-link-1.0.sha256`. Verify them with `./script/check_link.sh` inside each project. The tool-specific format readers remain responsible for semantic validation.

[Apache License 2.0](LICENSE) · [NOTICE](NOTICE)

## Voxel depth regression

The [column depth check](Tests/ToolFixtures/VoxelDepth/README.md) compares the front surface of a Terrain Studio mesh with its voxel bake, including each cell’s coverage and conservative padding. It reports geometry differences independently from a point-ray visibility comparison. This standalone development test needs only Python 3. The apps and training tools remain native.

## Signed disk image checks

Use [verify_signed_preview.sh](script/verify_signed_preview.sh) on each signed image before sending it to Apple, and again on the notarized image. A file name without `-signed-not-notarized` claims notarization, so the script then requires Apple’s ticket on the disk image and the app, and Gatekeeper’s approval of both. Set `DEVELOPER_TEAM_ID` to the team you expect from the signing account. The script requires the actual image file and its adjacent SHA-256 file. Supply an absolute path from the product’s `dist` directory.

```sh
./script/verify_signed_preview.sh --field --files "$PWD/../Terrain Studio/script/release-files.txt" "$PWD/../Terrain Studio/dist/TerrainStudio-0.2.0-macOS-arm64-signed-not-notarized.dmg"
```

The script checks the disk image signature before mounting it privately and read-only. It verifies the app, both CLI copies, runtime sources, examples, documentation and localisations. It compiles small bundled host programs and runs the payload tests from a separate working directory. With `--files`, every file outside the app must be on the tool’s own `script/release-files.txt` and every listed file must be in the image, and the app must carry the same licenses. Without it, the script uses its own older lists, which match the first previews. A passing result requires successful cleanup and detachment. The test leaves controller hardware alone and opens no GUI. Use the default mode for the earlier recovery preview. The precision mode checks body support, deep contacts, nonlinear trigger delivery, matched probe files, water replay, capsule painting and imported face rigs. Use `--field` in place of `--precision` for the next set of images. This adds whole-take replay, calibrated off-handle forces, a controller framework and localization check, lighting corrections, local scatter updates, precise triangle rays and Sorrel’s glTF round trip.

## Validation on one Apple M5

Two Swift processes submitted 500 updates each. The C99 receiver observed all 1,000 in order, rejected a corrupted payload and an unknown format version, and kept the most recent 32 updates from 80 offline submissions for the same ID. With 90 small transfers at 60 Hz, the time from the start of the head rename to return from polling measured 10.8 ms median and 24.0 ms maximum. A warm sequence of 20,000 idle polls averaged 0.55 µs per poll. At 60 Hz the idle cost averaged 12.84 µs. The harness counted zero caller allocator callbacks or direct header allocations after open. Private system library allocation is outside that measurement.

The process-exit test covered all 28 checkpoints, including 172 exits after the commit point. It verified 130,065 visible ticket observations across the interruption and recovery cycles. Run `./script/test_session.sh` for the UI session state and cancellation checks. Run `./script/check_copies.sh` with all seven checkouts alongside this one to compare pins, source files and the shared report core.
