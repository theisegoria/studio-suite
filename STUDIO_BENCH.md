# Studio Bench

Combine local benchmark histories into an offline report. Each studio runs its own measurements. The standalone command reads existing records, writes two files and leaves the source histories untouched. It needs no receiver, network connection or sibling checkout.

## Build and report

Build with the macOS 27 SDK and Swift 6.2 or later. Run the following from the suite root, substituting the project folders or JSONL files you want to compare.

```sh
swift build -c release -j 3 --product studio-bench
bench="$(swift build -c release --show-bin-path)/studio-bench"
mkdir -p build
"$bench" "/path/to/first-studio" "/path/to/second-history.jsonl" \
  --out build/board --fail-on-regression
```

A project folder resolves to `.bench/history.jsonl`. A direct path reads that file. Choose a new output folder under an existing parent. The command refuses an existing destination. Open `index.md` for a text table or `index.html` for the same rows and inline SVG trends covering up to 30 runs. Both outputs work offline. Reports include machine and revision metadata, so review them before sharing.

By default a completed report exits successfully even when a regression appears. Add `--fail-on-regression` for a nonzero exit after both files are written if any latest row regresses. An invalid invocation, input error or write failure also exits nonzero. Missing metrics appear separately and do not trigger the regression exit.

Use `--aliases names.json` when a metric changes names. For example, `{"skin.oldTiming":"skin.poseTiming"}` merges those names before comparisons. Map each earlier name directly to the final one. Chains and cycles are rejected.

## Records and comparisons

The input is UTF-8 JSON Lines with one `studio.bench` schema 1 record per observation. All observations from one run share its UUID and timestamp.

| Fields | Meaning |
| --- | --- |
| `format`, `schemaVersion`, `runID` | Protocol identifier, version and run UUID |
| `tool`, `toolVersion`, `gitCommit`, `dirty`, `date` | Producer, revision or `unknown`, working-copy flag and UTC timestamp with milliseconds |
| `machine` | Installation UUID `id`, `model`, `chip`, `memory` in bytes, `os` and build `configuration` |
| `gate`, `metric`, `item`, `seed` | Measurement suite, metric ID, source work item and integer seed |
| `value`, `unit`, `better` | Finite measurement, units and comparison direction of `lower`, `higher` or `exact` |
| `threshold`, `hash` | Optional numeric limit and lowercase SHA-256. Exact comparisons require the full digest. |

Series isolate the tool, all machine fields, gate, seed, metric name, unit and direction. Identical copies of a run's metric count once. Conflicting copies cause an error. The latest observation is selected by UTC timestamp, with the run UUID breaking ties. If a metric drops out of the most recent run of that tool, machine, gate and seed, it appears as missing.

A threshold violation flags a regression immediately. An exact metric compares the full hash to the previous clean result. Numeric comparisons require five prior clean, known revisions. Dirty or unknown revisions can be displayed as the latest observation but cannot establish a baseline. The baseline is the median of the five values. One noise unit is the larger of 1% of the absolute median and 1.4826 times the median absolute deviation. The rule flags a change strictly worse than three noise units.

## Reproducible checks

```sh
swift test -j 3
swift test -j 3 --filter seededRegressionNoise
```

The Swift test uses a fixed 64-bit linear congruential generator seeded at 761 with a Box–Muller transform. For each noise level it draws 100 independent histories of 50 Gaussian observations at mean 100. The first five observations establish the baseline, leaving 4,500 eligible windows per level. Each window checks the original observation, a value exactly four estimated noise units above the baseline and the original noisy observation shifted by four population standard deviations.

| Relative standard deviation | False alarms | Four estimated units flagged | Noisy four-standard-deviation shifts flagged |
| --- | ---: | ---: | ---: |
| 1% | 13 / 4,500 (0.29%) | 4,500 / 4,500 | 3,140 / 4,500 (69.78%) |
| 5% | 339 / 4,500 (7.53%) | 4,500 / 4,500 | 3,601 / 4,500 (80.02%) |

The 5% series **misses the proposed false-alarm target of below 1%**. The deterministic injection checks the rule at a known distance from its own estimated baseline. Independent measurement jitter can mask a real shift. Repeat noisy measurements before acting on a single alert. These counts use the Swift generator in [ReportTests.swift](Tests/StudioBenchTests/ReportTests.swift). Other generators can give different counts at the same numeric seed.

## Keep the standalone and studio reports aligned

[ReportCore.swift](Sources/StudioBenchKit/ReportCore.swift) contains the shared machine and record definitions, validation, statistics, JSONL decoding and board renderer. The measurement and machine-identification code stays in each independent studio. The suite has a separate report-only argument parser.

The optional Python 3 check accepts explicit studio folders or their `Sources/Kit/StudioBench.swift` paths. No other checkout is needed to build or run the suite.

```sh
python3 script/check_bench_core.py "/path/to/first-studio" "/path/to/second-studio"
```

To synchronize a reviewed change, pass all available studio roots together with `--update`. The script requires the extracted sections to agree and writes only the suite's generated source. If a section boundary changed, inspect the upstream change and update the extraction anchors before regenerating. Re-run the check without `--update`, then run the package tests. To check an existing report, supply the same inputs and alias map to both commands and compare `index.md` and `index.html` with `cmp`.
