// Transport fixtures only. Each payload carries an independent sender ordinal.
// The temporary sender build prints a monotonic time bracket around each head rename.
import Foundation
import Darwin

@main struct HostSender {
    static func main() throws {
        guard CommandLine.arguments.count == 2, let path = getenv("STUDIO_LINK_ROOT") else {
            throw LinkError("Use script/test_host.sh with a fresh isolated root.")
        }
        let root = URL(fileURLWithPath:String(cString:path),isDirectory:true)
        let mode = CommandLine.arguments[1]
        let fm = FileManager.default
        func waitForHost(_ channel: String) throws {
            let gate = root.appendingPathComponent(channel + "/go")
            try Data().write(to:root.appendingPathComponent(channel + "/ready-" + mode))
            let start = clock_gettime_nsec_np(CLOCK_MONOTONIC)
            while !fm.fileExists(atPath:gate.path) {
                guard clock_gettime_nsec_np(CLOCK_MONOTONIC)-start < 10_000_000_000 else {
                    throw LinkError("Receiver did not open the gate.")
                }
                usleep(500)
            }
        }
        @discardableResult
        func send(_ channel: String,_ i: Int,_ id: String) throws -> StudioLink.Ticket {
            let haptic = mode == "B"
            let file = root.appendingPathComponent(mode + (haptic ? ".hapticrules":".facestyle"))
            let format = haptic ? "io.github.theisegoria.hapticcomposer":"host.fixture"
            let text = "{\"format\":\"\(format)\",\"schemaVersion\":1,\"ordinal\":\(i)}"
            try Data(text.utf8).write(to:file)
            return try StudioLink.send(file,channel:channel,id:id,
                                      tool:haptic ? "haptic-composer":"face-animation",root:root)
        }
        switch mode {
        case "A","B":
            try waitForHost("load")
            var previous: UInt64 = 0
            for i in 0..<500 {
                // 16 IDs per sender, 32 retained publications at most for each.
                let ticket = try send("load",i,"\(mode)-\(i%16)")
                guard ticket.seq > previous else { throw LinkError("Non-increasing publication sequence.") }
                previous = ticket.seq
            }
        case "latency":
            try waitForHost("latency")
            for i in 0..<90 {
                // Vary the phase against the host's 60 Hz clock without building a backlog.
                usleep(useconds_t(20_000 + i*3541%12_000))
                let ticket = try send("latency",i,"probe-\(i%4)")
                guard ticket.seq == UInt64(i+1) else { throw LinkError("Latency sequence changed.") }
            }
        case "bad":
            let first = try send("bad",0,"badCRC")
            let second = try send("bad",1,"badVersion")
            let dir = root.appendingPathComponent("bad")
            let payload = dir.appendingPathComponent(first.path)
            var bytes = try Data(contentsOf:payload)
            bytes[bytes.count-2] ^= 1
            try bytes.write(to:payload)
            let ticket = dir.appendingPathComponent("ticket-\(second.seq).json")
            let json = try String(contentsOf:ticket,encoding:.utf8)
            let patched = json.replacingOccurrences(of:"\"formatVersion\":1,",with:"\"formatVersion\":99,")
            guard patched != json else { throw LinkError("Expected canonical ticket.") }
            try Data(patched.utf8).write(to:ticket)
        case "verify":
            for (seq,reason) in [(1,"CRC32"),(2,"formatVersion")] {
                guard let a = try StudioLink.status(channel:"bad",sequence:UInt64(seq),root:root),
                      a.status == "rejected", a.message.contains(reason) else {
                    throw LinkError("Missing specific rejection for \(reason).")
                }
                print("Rejection \(seq) · \(a.message)")
            }
            guard let a = try StudioLink.status(channel:"load",sequence:1000,root:root),
                  a.status == "applied", a.message == "fixture verified" else {
                throw LinkError("Missing positive acknowledgement.")
            }
        case "retention":
            for i in 0..<80 { try send("offline",i,"single") }
            let dir = root.appendingPathComponent("offline")
            let seq = Array(49...80)
            let expected = Set(seq.flatMap { ["ticket-\($0).json","asset-\($0).facestyle"] } + ["head",".writer"])
            let names = Set(try fm.contentsOfDirectory(atPath:dir.path))
            let rows = try StudioLink.slots(dir)
            guard names == expected, rows.map(\.seq) == seq.map(UInt64.init) else {
                throw LinkError("Offline retention did not keep exactly the latest 32 pairs.")
            }
            print("Offline retention · 32/80 pairs, sequences 49–80")
        default: throw LinkError("Unknown test mode.")
        }
    }
}
