// The application-specific export operation is the only delayed seam. The
// sender, debounce, publication, status decoder and cancellation are production code.
import Darwin
import Dispatch
import Foundation

private func require(_ condition: Bool,_ message: String) throws {
    guard condition else { throw LinkError(verbatim:message) }
}

/// Models a synchronous engine which cannot be interrupted halfway through a bake.
/// Only the background exporter blocks. The main actor remains available for edits.
final class ExportGate: Sendable {
    private let entered = DispatchSemaphore(value:0)
    private let resume = DispatchSemaphore(value:0)
    func block() throws {
        entered.signal()
        try require(resume.wait(timeout:.now()+10) == .success,"Export gate timed out")
    }
    func started() -> Bool { entered.wait(timeout:.now()) == .success }
    func release() { resume.signal() }
    @MainActor func waitUntilStarted() async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !started() {
            try require(ContinuousClock.now < deadline,"Expected the delayed exporter to start")
            try await Task.sleep(for:.milliseconds(2))
        }
    }
}

enum Studio {
    static let version = "0.0.0"
    static let cli = "terrain-studio"
    static let projectExtension = "terrainproject"
}

struct Project: Sendable {
    let tag: String
    let gate: ExportGate?
    init(_ tag: String,_ gate: ExportGate? = nil) { self.tag=tag; self.gate=gate }
    func encoded() throws -> Data { Data(tag.utf8) }
}

enum Engine {
    static let outputExtension = "terrain"
    static func export(_ project: Project,to folder: URL) throws {
        try project.gate?.block()
        try FileManager.default.createDirectory(at:folder.appendingPathComponent("scatter"),withIntermediateDirectories:true)
        let manifest = #"{"format":"terrain","version":1,"versionMinor":2,"scatter":[{"id":"pine"}]}"#
        try Data(manifest.utf8).write(to:folder.appendingPathComponent("manifest.json"))
        // Small distinguishable transport fixtures. No game-readable raster is needed.
        let names = ["rivers.json","lakes.json","scene.gltf","height.u16","soil.u16","sediment.u16",
                     "bedrock.u16","wetness.u8","protected.u8","filled.u16","flow_direction.u8",
                     "flow_accumulation.u32","scatter/pine.json","scatter/pine.instances.f32",
                     "scatter/pine.class.u16","scatter/pine.cell.u32"]
        for name in names {
            try project.encoded().write(to:folder.appendingPathComponent(name))
        }
    }
}

@MainActor @main struct SessionChecks {
    static func session(_ name: String) -> GameLinkSession {
        let s = GameLinkSession()
        s.channel = name
        s.assetID = "fixture"
        s.automatic = true
        return s
    }

    static func verify(_ name: String,_ tags: [String],scatter: Bool = false) throws {
        let dir = try StudioLink.directory(name)
        let slots = try StudioLink.slots(dir)
        try require(slots.count == tags.count,"Unexpected publication count for \(name): \(slots.count)")
        for (index,slot) in slots.enumerated() {
            let payload = try Data(contentsOf:dir.appendingPathComponent(slot.file))
            let ticket = try JSONDecoder().decode(StudioLink.Ticket.self,
                from:Data(contentsOf:dir.appendingPathComponent("ticket-\(slot.seq).json")))
            try require(slot.seq == UInt64(index+1) && ticket.seq == slot.seq && ticket.assetId == "fixture",
                        "Publication order or asset mismatch in \(name)")
            try require(ticket.authority == (scatter ? "presentation":"simulation"),"Wrong authority for \(name)")
            try require(ticket.assetKind == (scatter ? "terrain_scatter":"terrain_bundle"),"Wrong asset kind for \(name)")
            try require(payload.range(of:Data(tags[index].utf8)) != nil && StudioLink.checksum(payload) == ticket.crc32,
                        "Wrong snapshot or corrupt bytes in \(name)")
            try require((payload.range(of:Data("height.u16".utf8)) == nil) == scatter,"Wrong terrain content")
        }
    }

    static func debounce() async throws {
        let s = session("debounce")
        s.automatic = false
        s.saved(Project("not-enabled"))
        try require(s.testAutomatic == nil,"Opt-out scheduled a send")
        s.automatic = true
        let obsolete = ExportGate(), last = ExportGate()
        s.saved(Project("obsolete",obsolete))
        let first = s.testAutomatic
        try await Task.sleep(for:.milliseconds(170))
        let start = ContinuousClock.now
        s.saved(Project("latest-save",last))
        await first?.value
        try require(!obsolete.started() && s.scheduled && !s.working,"Debounce did not coalesce")
        try await Task.sleep(for:.milliseconds(320))
        try verify("debounce",[])
        try await last.waitUntilStarted()
        let elapsed = start.duration(to:.now)
        try require(elapsed >= .milliseconds(500),"Published before 500 ms elapsed")
        last.release()
        await s.testAutomatic?.value
        try require(!s.scheduled && !s.working && s.issue == nil && s.receipt?.seq == 1,"Automatic send failed")
        try verify("debounce",["latest-save"])
        print("Debounce · one latest snapshot after \(elapsed)")
    }

    static func supersededExport() async throws {
        let s = session("superseded")
        let old = ExportGate()
        s.saved(Project("superseded-export",old))
        let previous = s.testAutomatic
        try await old.waitUntilStarted()
        s.saved(Project("replacement-export"))
        old.release()
        await previous?.value
        try require(previous?.isCancelled == true,"Previous operation survived a newer save")
        await s.testAutomatic?.value
        try require(!s.working && !s.scheduled && s.issue == nil,"Previous operation disturbed replacement")
        try verify("superseded",["replacement-export"])
        print("Running automatic export · superseded snapshot discarded")
    }

    static func manualOverlap() async throws {
        let s = session("overlap")
        let manual = ExportGate(), automatic = ExportGate()
        s.send(Project("manual-start",manual))
        try await manual.waitUntilStarted()
        let explicit = s.testManual
        s.saved(Project("replaced"))
        let cancelled = s.testAutomatic
        s.saved(Project("final-autosave",automatic))
        await cancelled?.value
        try await Task.sleep(for:.milliseconds(550))
        try require(s.scheduled && s.working && !automatic.started(),"Autosave overtook the manual send")
        try require(explicit?.isCancelled == false,"Manual delivery cancelled by autosave")
        try verify("overlap",[])
        manual.release()
        await explicit?.value
        try await automatic.waitUntilStarted()
        try require(s.receipt?.seq == 1 && s.receiptChannel == "overlap","Lost manual receipt")
        try verify("overlap",["manual-start"])
        automatic.release()
        await s.testAutomatic?.value
        try verify("overlap",["manual-start","final-autosave"])
        try require(s.receipt?.seq == 2 && !s.working && !s.scheduled && s.issue == nil,"Missing final receipt")
        print("Overlapping manual and automatic exports · manual first, latest save second")
    }

    static func explicitFileAndReceipts() async throws {
        let s = session("explicit")
        let folder = try StudioLink.directory(s.channel)
        let selected = folder.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("selected.terrain")
        try Engine.export(Project("selected-file"),to:selected)
        // A second writer holds the real publication lock past the debounce window.
        // This forces the explicit file path to overlap the saved snapshot.
        let fd = open(folder.appendingPathComponent(".writer").path,O_CREAT|O_RDWR,0o600)
        try require(fd >= 0,"Cannot open test writer lock")
        defer { close(fd) }
        try require(flock(fd,LOCK_EX|LOCK_NB) == 0,"Cannot hold test writer lock")
        s.send(Project("must-not-export"),from:selected)
        let manual = s.testManual
        s.saved(Project("following-save"))
        try await Task.sleep(for:.milliseconds(550))
        try require(s.working && s.scheduled && manual?.isCancelled == false,"Explicit send lost priority")
        try verify("explicit",[])
        try require(flock(fd,LOCK_UN) == 0,"Cannot release test writer lock")
        await manual?.value
        await s.testAutomatic?.value
        try verify("explicit",["selected-file","following-save"])
        try require(s.receipt?.seq == 2 && s.issue == nil,"Explicit send left a stale receipt")

        // Simulate a host which responds to the previous send after a newer one.
        func reply(_ seq: UInt64,_ status: String) throws {
            let ack = StudioLink.Acknowledgement(format:"studiolink.ack",schemaVersion:1,seq:seq,
                                                 status:status,message:"fixture")
            try StudioLink.encode(ack).write(to:folder.appendingPathComponent("ack-\(seq).json"),options:.atomic)
        }
        let obsolete = Task { await s.observeReceipt() }
        try await Task.sleep(for:.milliseconds(40))
        s.send(Project("new-current"))
        await s.testManual?.value
        try reply(2,"applied")
        await obsolete.value
        try require(s.receipt?.seq == 3 && s.acknowledgement == nil,"Stale reply replaced current receipt")
        let observer = Task { await s.observeReceipt() }
        try await Task.sleep(for:.milliseconds(40))
        observer.cancel()
        await observer.value
        try require(s.issue == nil && s.acknowledgement == nil,"Cancelled observation produced an error")
        try reply(3,"rejected")
        await s.observeReceipt()
        try require(s.acknowledgement?.status == "rejected" && s.acknowledgement?.seq == 3,"Missing current reply")
        try verify("explicit",["selected-file","following-save","new-current"])
        print("Send File · explicit bytes first, stale and cancelled polls ignored, current reply accepted")
    }

    static func reconfigure(_ action: String) async throws {
        let s = session(action)
        let gate = ExportGate()
        s.saved(Project("old-destination",gate))
        let pending = s.testAutomatic
        try await gate.waitUntilStarted()
        try require(s.working && !s.scheduled,"Automatic export had not entered delivery")
        switch action {
        case "channel": s.channel = "changed"
        case "asset": s.assetID = "newID"
        case "authority": s.scatter = true
        default: s.automatic = false
        }
        gate.release()
        await pending?.value
        try require(!s.automatic && !s.working && !s.scheduled && pending?.isCancelled == true,"Stale automatic operation for \(action)")
        try require(s.issue == nil && s.receipt == nil,"Cancelled operation leaked a receipt or error")
        try verify(action,[])
        if action == "channel" { try verify("changed",[]) }
        if action == "authority" {
            s.send(Project("presentation-only"))
            await s.testManual?.value
            try verify(action,["presentation-only"],scatter:true)
        }
        print("In-flight automatic cancellation · \(action)")
    }

    static func release(_ automatic: Bool) async throws {
        let name = automatic ? "releaseAuto":"releaseManual"
        let gate = ExportGate()
        var s: GameLinkSession? = session(name)
        weak let lifetime = s
        if automatic { s?.saved(Project("abandoned",gate)) }
        else { s?.send(Project("abandoned",gate)) }
        let pending = automatic ? s?.testAutomatic:s?.testManual
        try await gate.waitUntilStarted()
        s = nil
        let released = lifetime == nil
        gate.release()
        await pending?.value
        try require(released && pending?.isCancelled == true,"Session retained during \(name)")
        try verify(name,[])
        print("Release · cancelled \(name) before publication")
    }

    static func run() async throws {
        guard let path = ProcessInfo.processInfo.environment["STUDIO_LINK_ROOT"],path.hasPrefix("/"),
              path.contains("/build/session."),path.hasSuffix("/channels") else {
            throw LinkError("Use script/test_session.sh to create an isolated channel root")
        }
        try await debounce()
        try await supersededExport()
        try await manualOverlap()
        try await explicitFileAndReceipts()
        for action in ["channel","asset","authority","disable"] { try await reconfigure(action) }
        try await release(false)
        try await release(true)
    }

    static func main() async {
        let timeout = Task.detached {
            try await Task.sleep(for:.seconds(45))
            FileHandle.standardError.write(Data("FAIL · stalled session or acknowledgement check\n".utf8))
            exit(1)
        }
        defer { timeout.cancel() }
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("FAIL · \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
