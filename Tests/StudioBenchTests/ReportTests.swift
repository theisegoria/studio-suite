import Foundation
import Testing
@testable import StudioBenchKit

private typealias Record = StudioBench.Record

private func row(_ value: Double, step: Int = 0, machine: String = "A", gate: String = "cpu",
                 seed: Int = 761, metric: String = "sample.elapsed", dirty: Bool = false,
                 revision: String = "abc1234", direction: String = "lower",
                 threshold: Double? = nil, hash: String? = nil, version: String = "1.0",
                 item: String = "0.2-S2", unit: String = "ms") -> Record {
    let id = machine == "A" ? "C034BB3B-1257-4955-90C7-1D33D46C12E1" : "7C46B30F-D385-4034-9495-8F8847B79F52"
    return Record(runID:UUID(),format:"studio.bench",schemaVersion:1,tool:"sample",toolVersion:version,
                  gitCommit:revision,dirty:dirty,date:String(format:"2026-01-01T00:00:%02d.000Z",step),
                  machine:.init(id:UUID(uuidString:id)!,model:"Test",chip:"Test",memory:1 << 30,
                                os:"Test",configuration:"Release"),
                  gate:gate,metric:metric,value:value,unit:unit,better:direction,
                  item:item,threshold:threshold,seed:seed,hash:hash)
}

@Test func cleanBaselinesAndAcceptanceLimits() {
    let clean = (0..<5).map { row(100,step:$0) }
    let history = clean + [row(800,dirty:true),row(500,revision:"unknown")]
    #expect(StudioBench.status(row(103),history:history) == "stable")
    #expect(StudioBench.status(row(104),history:history) == "regression")
    #expect(StudioBench.status(row(110,machine:"B"),history:history) == "baseline needed")
    #expect(StudioBench.status(row(110,gate:"gpu"),history:history) == "baseline needed")
    #expect(StudioBench.status(row(110,seed:1),history:history) == "baseline needed")
    #expect(StudioBench.status(row(5,threshold:4),history:[]) == "regression")
    #expect(StudioBench.status(row(5,direction:"higher",threshold:6),history:[]) == "regression")
    let digest = String(repeating:"a",count:64)
    let original = row(100,direction:"exact",hash:digest)
    let changed = row(100,direction:"exact",hash:String(digest.dropLast())+"b")
    #expect(StudioBench.status(original,history:[original]) == "stable")
    #expect(StudioBench.status(changed,history:[original]) == "regression")
}

@Test func deterministicBoardWithRenamesAndDuplicates() throws {
    let first = row(100,metric:"old")
    let next = row(110,step:1,metric:"new")
    let other = row(300,step:2,machine:"B",metric:"new")
    let input = [first,next,other]
    let renamed = try StudioBench.board(input,aliases:["old":"new"])
    let reversed = try StudioBench.board(input.reversed()+input,aliases:["old":"new"])
    #expect(renamed.count == 3)
    #expect(renamed.markdown == reversed.markdown)
    #expect(renamed.html == reversed.html)
    #expect(renamed.markdown.contains("collecting"))
    #expect(renamed.markdown.contains("baseline needed"))
    #expect(!renamed.markdown.contains("missing"))
    #expect(try StudioBench.board(input).markdown.contains("missing"))
    #expect(throws:StudioError.self) { try StudioBench.board(input,aliases:["a":"b","b":"c"]) }
    #expect(throws:StudioError.self) { try StudioBench.board([row(1,direction:"exact",hash:"bad")]) }
    let encoded = try JSONEncoder().encode(first)
    var conflicting = try #require(JSONSerialization.jsonObject(with:encoded) as? [String:Any])
    conflicting["value"] = 1
    let conflict = try StudioBench.read(JSONSerialization.data(withJSONObject:conflicting))
    #expect(throws:StudioError.self) { try StudioBench.board(input + conflict) }
    #expect(throws:(any Error).self) { try StudioBench.read(encoded + Data("\n{".utf8)) }
    let escaped = try StudioBench.board([row(1,metric:"<script>|&")])
    #expect(escaped.markdown.contains("&lt;script&gt;&#124;&amp;"))
    #expect(!escaped.html.contains("<script>"))
}

@Test func folderAndFileInputsWriteBeforeRegressionExit() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("studio-bench-"+UUID().uuidString)
    let folder = root.appendingPathComponent(".bench")
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:root) }
    let history = folder.appendingPathComponent("history.jsonl")
    let output = root.appendingPathComponent("out")
    let aliasFile = root.appendingPathComponent("names.json")
    let rows = (0..<5).map { row(100,step:$0,metric:"old") } + [row(104,step:5,metric:"new")]
    var data = Data()
    for record in rows { data.append(try JSONEncoder().encode(record)); data.append(10) }
    try data.write(to:history)
    try Data(#"{"old":"new"}"#.utf8).write(to:aliasFile)
    let arguments = [root.path,history.path,"--out",output.path,"--aliases",aliasFile.path]
    #expect(throws:StudioError.self) { try StudioBench.run(arguments+["--fail-on-regression"]) }
    let expected = try StudioBench.board(rows,aliases:["old":"new"])
    #expect(expected.regressions == 1)
    #expect(try Data(contentsOf:output.appendingPathComponent("index.html")) == Data(expected.html.utf8))
    #expect(try Data(contentsOf:output.appendingPathComponent("index.md")) == Data(expected.markdown.utf8))
    #expect(throws:StudioError.self) { try StudioBench.run(arguments) }
    #expect(throws:StudioError.self) { try StudioBench.run(["--gate","cpu"]) }
    #expect(try Data(contentsOf:history) == data)
}


@Test func confirmationsFreezeTheOriginalFiveAndNeverChangeTheDefaultBoard() throws {
    let original = (0..<5).map { row(100,step:$0,metric:"old") } + [row(104,step:5)]
    let aliases = ["old":"sample.elapsed"]
    let evidence = (6...9).map { row(104,step:$0,metric:"old") }
    let ordinary = try StudioBench.board(original,aliases:aliases)
    #expect(!ordinary.markdown.contains("Confirmation") && !ordinary.html.contains("Confirmation"))
    // Appending followups to the main history would turn the new level into
    // the median and hide the original change after just three repeats.
    #expect(try StudioBench.board(original+evidence,aliases:aliases).regressions == 0)
    let report = try StudioBench.board(original,aliases:aliases,repeats:evidence)
    #expect(report.count == 6 && report.repeatCount == 4)
    #expect(report.regressions == 1 && report.confirmed == 1 && report.pending == 0)
    #expect(report.markdown.contains("regression | confirmed · 4/4 · median 100 · noise 1"))
    let shuffled = try StudioBench.board(original.reversed(),aliases:aliases,repeats:evidence.reversed()+evidence)
    #expect(report.html == shuffled.html && report.markdown == shuffled.markdown)
    #expect(report.html.contains("repeats 104, 104, 104, 104"))
    #expect(!report.html.contains("<script"))
    let copy = try StudioBench.board(original,aliases:aliases)
    #expect(ordinary.html == copy.html && ordinary.markdown == copy.markdown)
}

@Test func confirmationsRequireFourDistinctLaterDrawsBeyondTwoFrozenUnits() throws {
    for direction in ["lower","higher"] {
        let sign = direction == "lower" ? 1.0 : -1.0
        let base = (0..<5).map { row(100,step:$0,direction:direction) }
        let current = base + [row(100+4*sign,step:5,direction:direction)]
        let repeats = (6...9).map { row(100+2.01*sign,step:$0,direction:direction) }
        for count in 0..<4 {
            let partial = Array(repeats.prefix(count))
            let report = try StudioBench.board(current,repeats:partial+partial)
            #expect(report.confirmed == 0 && report.pending == 1)
            #expect(report.markdown.contains("pending · \(count)/4"))
        }
        let confirmed = try StudioBench.board(current,repeats:repeats)
        #expect(confirmed.regressions == 1 && confirmed.confirmed == 1 && confirmed.pending == 0)
        let borderline = row(100+2*sign,step:9,direction:direction)
        let mixed = try StudioBench.board(current,repeats:Array(repeats.prefix(3))+[borderline])
        #expect(mixed.confirmed == 0 && mixed.pending == 0 && mixed.regressions == 1)
        #expect(mixed.markdown.contains("not reproduced"))
        let noAlert = try StudioBench.board(base+[row(100+3*sign,step:5,direction:direction)],repeats:repeats)
        #expect(noAlert.regressions == 0 && noAlert.confirmed == 0 && noAlert.pending == 0)
    }
}

@Test func confirmationsRejectStaleSharedAndIncompatibleEvidence() throws {
    let clean = (0..<5).map { row(100,step:$0) }
    let target = row(104,step:5)
    let history = clean+[target]
    for invalid in [target,clean[0],row(104,step:5),row(104,step:6,revision:"unknown"),
                    row(104,step:7,dirty:true),row(104,step:7,revision:"1234567"),row(104,step:7,version:"1.1"),
                    row(104,step:7,item:"other"),row(104,step:7,unit:"s"),row(104,step:7,direction:"higher"),
                    row(104,step:6,threshold:120),row(104,step:7,seed:7),row(104,step:6,machine:"B"),
                    row(104,step:7,metric:"other"),row(104,step:6,gate:"gpu")] {
        #expect(throws:StudioError.self) { try StudioBench.board(history,repeats:[invalid]) }
    }
    let otherRun = row(100,step:6,metric:"new")
    #expect(throws:StudioError.self) { try StudioBench.board(history+[otherRun],repeats:[row(104,step:8)]) }
    let five = (6...10).map { row(104,step:$0) }
    #expect(throws:StudioError.self) { try StudioBench.board(history,repeats:five) }
    for unclean in [row(104,step:5,dirty:true),row(104,step:5,revision:"unknown")] {
        let pending = try StudioBench.board(clean+[unclean],repeats:[])
        #expect(pending.pending == 1 && pending.regressions == 1)
        #expect(throws:StudioError.self) { try StudioBench.board(clean+[unclean],repeats:[five[0]]) }
    }
}

@Test func confirmationsNeverSuppressHardLimitsOrDigestChanges() throws {
    let digest = String(repeating:"a",count:64), changed = String(digest.dropLast())+"b"
    let exact = row(100,step:0,direction:"exact",hash:digest)
    let different = row(100,step:1,direction:"exact",hash:changed)
    let recovered = row(100,step:2,direction:"exact",hash:digest)
    let broken = row(12,step:2,threshold:10)
    let good = row(9,step:1,threshold:10)
    let high = row(11,step:1,direction:"higher",threshold:10)
    let low = row(9,step:2,direction:"higher",threshold:10)
    for (history,repeats) in [([exact,different],[recovered]),([exact],[different,recovered]),
                              ([good],[broken]),([high],[low]),([broken],[])] {
        let report = try StudioBench.board(history,repeats:repeats)
        #expect(report.regressions == 1 && report.confirmed == 1 && report.pending == 0)
        #expect(report.html.contains("immediate"))
    }
}

@Test func confirmedExitFailsClosedEvenWithDuplicateOrPartialEvidence() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("bench-repeat-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
    defer { try? FileManager.default.removeItem(at:root) }
    func save(_ rows: [Record], to file: URL) throws -> Data {
        var data = Data()
        for entry in rows { data.append(try JSONEncoder().encode(entry)); data.append(10) }
        try data.write(to:file)
        return data
    }
    let target = root.appendingPathComponent("first.jsonl")
    let extra = root.appendingPathComponent("extra.jsonl")
    let history = (0..<5).map { row(100,step:$0) }+[row(104,step:5)]
    let source = try save(history,to:target)
    let repeat1 = row(105,step:6), repeat2 = row(104,step:7)
    let pre = [repeat1,repeat2,row(104,step:8)]
    let full = pre + [row(104,step:9)], stable = pre + [row(101,step:9)]
    for (n,rows) in [[],pre+[repeat1],full,stable,stable].enumerated() {
        let data = try save(rows,to:extra)
        let folder = root.appendingPathComponent("board-\(n)")
        let flag = n == 4 ? "--fail-on-regression" : "--fail-on-confirmed"
        let args = [target.path,"--out",folder.path,"--confirm-with",extra.path,flag]
        if n == 3 { #expect(try StudioBench.run(args).contains("0 confirmed or immediate, 0 pending")) }
        else { #expect(throws:StudioError.self) { try StudioBench.run(args) } }
        let expected = try StudioBench.board(history,repeats:rows)
        #expect(try Data(contentsOf:folder.appendingPathComponent("index.md")) == Data(expected.markdown.utf8))
        #expect(try Data(contentsOf:folder.appendingPathComponent("index.html")) == Data(expected.html.utf8))
        #expect(try Data(contentsOf:target) == source)
        #expect(try Data(contentsOf:extra) == data)
    }
    let destination = root.appendingPathComponent("invalid")
    for flags in [["--fail-on-confirmed"],["--confirm-with",target.path],["--confirm-with"],
                  ["--confirm-with",extra.path,"--confirm-with",extra.path],
                  ["--confirm-with",extra.path,"--fail-on-confirmed","--fail-on-regression"]] {
        #expect(throws:StudioError.self) {
            try StudioBench.run([target.path,"--out",destination.path]+flags)
        }
        #expect(!FileManager.default.fileExists(atPath:destination.path))
    }
}

private struct Gaussian {
    // Fixed 64-bit LCG and Box–Muller transform. Avoid random system seeding.
    var state: UInt64 = 761
    mutating func uniform() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return (Double(state >> 12) + 0.5) / 4_503_599_627_370_496
    }
    mutating func sample() -> Double {
        let magnitude = sqrt(-2 * log(uniform()))
        return magnitude * cos(2 * .pi * uniform())
    }
}

@Test func seededRegressionNoise() {
    for sigma in [1.0,5.0] {
        var rng = Gaussian()
        var falseAlarms = 0, injected = 0, noisyShifts = 0, total = 0
        var expectedAlarms = 0, expectedNoisy = 0
        for _ in 0..<100 {
            let series = (0..<50).map { step in row(100 + sigma*rng.sample(),step:step) }
            for end in 5..<series.count {
                let history = Array(series[end-5..<end])
                let sorted = history.map(\.value).sorted()
                let baseline = sorted[2]
                let mad = sorted.map { abs($0-baseline) }.sorted()[2]
                let noise = max(0.01*abs(baseline),1.4826*mad)
                let boundary = baseline+3*noise
                if series[end].value > boundary { expectedAlarms += 1 }
                if series[end].value+4*sigma > boundary { expectedNoisy += 1 }
                if StudioBench.status(series[end],history:history) == "regression" { falseAlarms += 1 }
                if StudioBench.status(row(baseline+4*noise),history:history) == "regression" { injected += 1 }
                if StudioBench.status(row(series[end].value+4*sigma),history:history) == "regression" { noisyShifts += 1 }
                total += 1
            }
        }
        print("Gaussian σ \(sigma), \(total) windows, \(falseAlarms) false alarms, \(injected) four-unit flags, \(noisyShifts) noisy shifts detected.")
        #expect(total == 4500 && injected == total)
        #expect(falseAlarms == expectedAlarms)
        #expect(noisyShifts == expectedNoisy)
        // Exercise both regimes. Keep the high-variability miss visible.
        if sigma == 1 { #expect(falseAlarms < total/100) }
        #expect(noisyShifts > 0 && noisyShifts < total)
    }
}

/// Counts for one independent 50-observation history. Neighbouring windows
/// share observations, so the bootstrap below resamples entire histories.
private struct Counts {
    var alerts = 0, falseAlarms = 0, shifts = 0, detected = 0
    var injected = 0, sameNoise = 0, threeFalse = 0, threeDetected = 0

    mutating func append(_ sample: Counts) {
        alerts += sample.alerts
        falseAlarms += sample.falseAlarms
        shifts += sample.shifts
        detected += sample.detected
        injected += sample.injected
        sameNoise += sample.sameNoise
        threeFalse += sample.threeFalse
        threeDetected += sample.threeDetected
    }
}

private func histories(_ historySeed: UInt64, _ repeatSeed: UInt64, _ sigma: Double) -> [Counts] {
    var main = Gaussian(state:historySeed), extra = Gaussian(state:repeatSeed)
    return (0..<100).map { _ in
        let values = (0..<50).map { _ in 100 + sigma*main.sample() }
        var counts = Counts()
        for i in 5..<50 {
            let ref = StudioBench.Reference(Array(values[i-5..<i]),lowerIsBetter:true)
            let first = values[i]
            // Use common random numbers across policy variants. The independent
            // stream reserves eight draws per window. Only the first four count.
            let follow = Array((0..<8).map { _ in 100+sigma*extra.sample() }.prefix(4))
            let shifted = first+4*sigma, persistent = follow.map { $0+4*sigma }
            if ref.exceeds(first,units:3) {
                counts.alerts += 1
                if follow.prefix(3).allSatisfy({ ref.exceeds($0,units:2) }) { counts.threeFalse += 1 }
            }
            if ref.exceeds(shifted,units:3) {
                counts.shifts += 1
                if persistent.prefix(3).allSatisfy({ ref.exceeds($0,units:2) }) { counts.threeDetected += 1 }
            }
            if ref.followUp(first,repeats:follow) == .confirmed { counts.falseAlarms += 1 }
            if ref.followUp(shifted,repeats:persistent) == .confirmed { counts.detected += 1 }
            let injected = ref.baseline+4*ref.noise
            if ref.followUp(injected,repeats:Array(repeating:injected,count:4)) == .confirmed { counts.injected += 1 }
            if ref.followUp(first,repeats:Array(repeating:first,count:4)) == .confirmed { counts.sameNoise += 1 }
        }
        return counts
    }
}

@Test func seededConfirmationNoise() {
    for (a,b) in [(UInt64(761),UInt64(763)),(20_261_215,97_640_821)] {
        for sigma in [1.0,5.0] {
            let c = histories(a,b,sigma).reduce(into:Counts()) { $0.append($1) }
            print("Exploratory seeds \(a)/\(b), σ \(sigma), 4500 windows, false \(c.alerts) → three \(c.threeFalse) → four \(c.falseAlarms), noisy shifts \(c.shifts) → three \(c.threeDetected) → four \(c.detected), deterministic \(c.injected), repeated noise \(c.sameNoise)")
            #expect(c.injected == 4500 && c.sameNoise == c.alerts)
            #expect(c.falseAlarms <= c.threeFalse && c.threeFalse <= c.alerts)
            #expect(c.detected > 0 && c.detected <= c.threeDetected && c.threeDetected <= c.shifts)
            if a == 761 {
                #expect(c.alerts == (sigma == 1 ? 13 : 339))
                #expect(c.shifts == (sigma == 1 ? 3140 : 3601))
                #expect(c.threeFalse == (sigma == 1 ? 1 : 33))
                #expect(c.threeDetected == (sigma == 1 ? 2805 : 3420))
            } else if sigma == 5 {
                // Three follow-ups failed the proposed target on the original
                // holdout. Keep that miss visible in future comparisons.
                #expect(c.threeFalse == 47 && c.threeDetected == 3506)
            }
        }
    }
}

private func intervals(_ groups: [Counts]) -> (falseAlarms: ClosedRange<Int>, detection: ClosedRange<Int>) {
    var rng = Gaussian(state:84_525_741)
    var falseAlarms = [Int](), detected = [Int]()
    for _ in 0..<2000 {
        var alarms = 0, shifts = 0
        for _ in groups.indices {
            let index = Int(rng.uniform()*Double(groups.count))
            alarms += groups[index].falseAlarms
            shifts += groups[index].detected
        }
        falseAlarms.append(alarms)
        detected.append(shifts)
    }
    // Nearest-rank endpoints for the 2.5th and 97.5th percentiles.
    falseAlarms.sort()
    detected.sort()
    return (falseAlarms[49]...falseAlarms[1949],detected[49]...detected[1949])
}

/// The four-repeat policy and these 32 fresh pairs were fixed before evaluation.
/// Each seed gets 100 histories and 4,500 decision opportunities. Extra draws
/// are not counted in the denominator or allowed into the original history.
@Test func heldOutConfirmationNoise() {
    for sigma in [1.0,5.0] {
        var groups = [Counts](), misses = 0
        for k in 0..<32 {
            let a = UInt64(118_543_901+104_729*k), b = UInt64(350_632_118+130_363*k)
            let sample = histories(a,b,sigma)
            groups += sample
            let c = sample.reduce(into:Counts()) { $0.append($1) }
            print("Fresh seeds \(a)/\(b), σ \(sigma), N 4500, false \(c.alerts) → \(c.falseAlarms), noisy shifts \(c.shifts) → \(c.detected)")
            if c.falseAlarms >= 45 { misses += 1 }
        }
        let c = groups.reduce(into:Counts()) { $0.append($1) }
        let n = groups.count*45, ci = intervals(groups)
        print("Held-out σ \(sigma), \(n) windows, false \(c.alerts) → \(c.falseAlarms) CI \(ci.falseAlarms), noisy shifts \(c.shifts) → \(c.detected) CI \(ci.detection), deterministic \(c.injected), repeated noise \(c.sameNoise), null repeat cost \(4*c.alerts), misses \(misses)/32.")
        #expect(n == 144000 && c.injected == n && c.sameNoise == c.alerts)
        #expect(c.falseAlarms < n/100 && c.falseAlarms <= c.alerts)
        #expect(c.detected > 0 && c.detected <= c.shifts && c.shifts < n)
    }
}
