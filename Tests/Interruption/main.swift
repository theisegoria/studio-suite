// Entry point for both the untouched and the fault-injected child.
import Foundation
import Darwin

let args = CommandLine.arguments
guard args.count == 5, let path = ProcessInfo.processInfo.environment["STUDIO_LINK_ROOT"],
      path.hasPrefix("/"), path.hasSuffix("/channels") else { exit(2) }
let asset = URL(fileURLWithPath:args[1])
let tool = asset.pathExtension == "nlightcurves" ? "neural-light" : "neural-skin"
do {
    _ = try StudioLink.send(asset,channel:"interruptions",id:args[2],tool:tool,
                            root:URL(fileURLWithPath:path,isDirectory:true))
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(3)
}
