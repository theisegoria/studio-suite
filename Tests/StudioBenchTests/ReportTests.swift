import Foundation
import Testing
@testable import StudioBenchKit

private typealias Record = StudioBench.Record

private func row(_ value: Double, step: Int = 0, machine: String = "A", gate: String = "cpu",
                 seed: Int = 761, metric: String = "sample.elapsed", dirty: Bool = false,
                 revision: String = "abc1234", direction: String = "lower",
                 threshold: Double? = nil, hash: String? = nil) -> Record {
    let id = machine == "A" ? "C034BB3B-1257-4955-90C7-1D33D46C12E1" : "7C46B30F-D385-4034-9495-8F8847B79F52"
    return Record(runID:UUID(),format:"studio.bench",schemaVersion:1,tool:"sample",toolVersion:"1.0",
                  gitCommit:revision,dirty:dirty,date:String(format:"2026-01-01T00:00:%02d.000Z",step),
                  machine:.init(id:UUID(uuidString:id)!,model:"Test",chip:"Test",memory:1 << 30,
                                os:"Test",configuration:"Release"),
                  gate:gate,metric:metric,value:value,unit:"ms",better:direction,
                  item:"0.2-S2",threshold:threshold,seed:seed,hash:hash)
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
