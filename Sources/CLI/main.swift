import Foundation
import StudioLink

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    if arguments.isEmpty || arguments == ["--help"] {
        print(StudioLink.usage.replacingOccurrences(of:"link ",with:"studio-link "))
    } else {
        print(try StudioLink.run(arguments))
    }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
