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

## Confirm a numeric alert

Keep the original history unchanged while investigating a regression. If repeated values enter it, three slow samples can replace the original median and hide a sustained slowdown. Use a separate JSONL file for four fresh measurements of the same clean revision.

For example, suppose the latest CPU run in Haptic Composer has a timing alert. Set `bench` as above, then run the following from the suite checkout with the tool built at the revision under investigation.

```sh
tool="../Haptic Composer"
mkdir -p build
check=$(mktemp -d "$PWD/build/confirmation.XXXXXXXX")
(
  cd "$tool" || exit 1
  for trial in 1 2 3 4; do
    .build/release/haptic-composer bench --gate cpu --out "$check/repeats.jsonl" || exit 1
  done
) && "$bench" "$tool" --confirm-with "$check/repeats.jsonl" --out "$check/board" --fail-on-confirmed
```

Use a fresh destination for each investigation. Keep other load and power conditions comparable. Start each measurement after the original one, allowing the device to settle between runs. If a busy background task affects every observation, repeated evidence can reproduce that interference as well.

**Status** always shows the original alert. **Confirmation** adds the repeat measurements in time order. The original five clean values, median and noise estimate are frozen. Each repeat must be strictly worse by more than two of those noise units in the same direction. This rule can only confirm an original alert that exceeded three units. It never suppresses the original status.

| Confirmation | Interpretation |
| --- | --- |
| immediate | A limit failed or an exact hash changed in the original run or a repeat. No extra votes are needed. |
| pending | A numeric alert has fewer than four eligible repeats. Re-run dirty or unknown revisions from a clean checkout first. |
| confirmed | All four repeats exceed the frozen two-unit boundary. |
| not reproduced | A complete group includes at least one value on or inside the two-unit boundary. The original alert remains visible. |
| not required | No original numeric alert needs confirmation. Extra timings alone do not start a new investigation. |

The repeat file must be separate from every primary history. Each record needs the same tool and version, machine and build, gate, seed, metric, unit, direction, work item, threshold and clean Git revision as the latest original observation. Repeat timestamps must be strictly later. A run ID from a primary history is ineligible. Identical copies of a repeat count once. Conflicting copies, inconsistent run metadata, unrelated metrics and more than four distinct repeats per tool, machine, gate and seed are rejected. Aliases apply to both inputs. Missing metrics on a repeat cannot be counted for that row.

Choose one exit policy. `--fail-on-regression` retains the raw signal even when follow-ups disagree. `--fail-on-confirmed` requires `--confirm-with` and fails for any immediate, confirmed or pending row. With valid inputs both files are written before either policy returns a regression exit. Invalid or conflicting evidence is an input error. The unmodified command produces the same reports as before.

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

### Independent follow-up measurements

Run `swift test -j 2 --filter ConfirmationNoise` for the trials below. The exploratory policy required three repeats beyond two units. At 5% variability, that policy had 33 false confirmations in 4,500 eligible windows for seed pair 761/763. Its first independent check, 20261215/97640821, produced **47/4,500 (1.04%)**, missing the proposed target. Four repeats brought those counts to 22 and 30 respectively. Both pairs are excluded from the fresh evaluation.

The four-repeat rule was fixed before the next 32 seed pairs were examined. For each variability, each pair supplied 100 independent 50-observation histories. Each history contributed 45 eligible decisions. The denominator is 144,000 per row. A repeat never counts as another decision. Repeats use the same Gaussian distribution for steady data. For a noisy sustained change, both the first measurement and all independent repeats are shifted upward by four population standard deviations.

| Variability | Raw false alerts | False confirmations (95% interval) | Seed pairs at or above 1% confirmed | Raw noisy shifts detected | Confirmed noisy shifts (95% interval) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1% | 494 (0.343%) | 1 (0.00069%, 0–0.00208%) | 0/32 | 101,246 (70.31%) | 87,456 (60.73%, 60.42–61.07%) |
| 5% | 10,228 (7.103%) | 620 (0.43056%, 0.39444–0.46736%) | 0/32 | 115,814 (80.43%) | 108,176 (75.12%, 74.80–75.45%) |

Every deterministic sustained shift of four estimated noise units was confirmed, 144,000 of 144,000 at each variability. The noisy-shift columns show the cost in sensitivity. Following up every steady-data alert required 1,976 extra metric readings at 1% variability and 40,912 at 5%, or 1.37% and 28.41% extra. A tool run can record several metrics at once. These are per-metric counts. Replaying the exact same noise on every repeat confirmed all 494 and 10,228 false alerts. The synthetic independent-noise result cannot guarantee an equivalent rate on a loaded Mac.

For zero-based pair index `k`, the two seeds are `118543901 + 104729*k` and `350632118 + 130363*k`. The repeat generator reserves eight draws per window so policy variants see the same random stream. Only the first four are used. The test reports each seed separately. To keep overlapping five-run windows together, the [whole-cluster bootstrap](https://journal.r-project.org/articles/RJ-2023-015/) resamples complete histories. Each of 2,000 resamples draws 3,200 histories with replacement using seed 84525741. The interval uses the 50th and 1,950th ordered bootstrap counts divided by 144,000. The very sparse 1% false-confirmation result has limited precision.

## Keep the standalone and studio reports aligned

[ReportCore.swift](Sources/StudioBenchKit/ReportCore.swift) contains the shared machine and record definitions, validation, statistics, JSONL decoding, report parser and board renderer. The measurement and machine-identification code stays in each independent studio.

The optional Python 3 check accepts explicit studio folders or their `Sources/Kit/StudioBench.swift` paths. No other checkout is needed to build or run the suite.

```sh
python3 script/check_bench_core.py "/path/to/first-studio" "/path/to/second-studio"
```

For this migration, run `python3 script/check_bench_core.py --plan "../Haptic Composer"` first. It prints the proposed source, test and guide digests without writing. Replace `--plan` with `--migrate` to apply the reviewed changes in the named tool folders. The script checks the original report and dispatch hashes, retains each tool's measurement writer, adds an independent-run test and updates the guide's source pin. Run the check again without an option and run each tool's `swift test -j 2 --filter benchmark`. To compare reports, supply the same inputs, repeat file and alias map to both commands and compare `index.md` and `index.html` with `cmp`.

For later updates originating in the tools, pass all available studio roots together with `--update`. This operation requires matching extracted sections and writes only the suite source. It refuses to restore the pre-confirmation core. Review any section boundary changes before regenerating.
