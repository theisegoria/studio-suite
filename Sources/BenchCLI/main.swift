import Foundation
import StudioBenchKit

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    if arguments == ["--help"] || arguments == ["-h"] {
        print(StudioBench.usage)
    } else {
        print(try StudioBench.run(arguments))
    }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
