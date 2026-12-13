import Foundation

struct StudioError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension StudioBench {
    public static let usage = """
    studio-bench <project folder or history.jsonl>... --out <new folder> [--aliases <map.json>] [--fail-on-regression]
    """

    public static func run(_ arguments: [String]) throws -> String {
        var inputs = [URL]()
        var output: URL?
        var aliasFile: URL?
        var fail = false
        var args = arguments.makeIterator()
        var options = Set<String>()
        while let token = args.next() {
            guard token.hasPrefix("-") else {
                inputs.append(URL(fileURLWithPath:token))
                continue
            }
            guard options.insert(token).inserted else { throw StudioError(usage) }
            switch token {
            case "--fail-on-regression": fail = true
            case "--out", "--aliases":
                guard let path = args.next(), !path.isEmpty, !path.hasPrefix("--") else {
                    throw StudioError(usage)
                }
                let url = URL(fileURLWithPath:path)
                if token == "--out" { output = url } else { aliasFile = url }
            default: throw StudioError(usage)
            }
        }
        let fm = FileManager.default
        guard let output, !inputs.isEmpty else { throw StudioError(usage) }
        guard !fm.fileExists(atPath:output.path) else {
            throw StudioError("Choose a new report folder. \(output.path) already exists.")
        }
        var records = [Record]()
        var paths = Set<String>()
        for input in inputs {
            let url = input.hasDirectoryPath ? input.appendingPathComponent(".bench/history.jsonl") : input
            guard paths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path).inserted else { continue }
            do { records += try read(Data(contentsOf:url)) }
            catch { throw StudioError("Cannot read \(url.path). \(error.localizedDescription)") }
        }
        let aliases = try aliasFile.map { try JSONDecoder().decode([String:String].self,from:Data(contentsOf:$0)) } ?? [:]
        let result = try board(records,aliases:aliases)
        try fm.createDirectory(at:output,withIntermediateDirectories:false)
        try Data(result.markdown.utf8).write(to:output.appendingPathComponent("index.md"),options:.withoutOverwriting)
        try Data(result.html.utf8).write(to:output.appendingPathComponent("index.html"),options:.withoutOverwriting)
        let verdict = result.regressions == 1 ? "1 regression" : "\(result.regressions) regressions"
        if fail && result.regressions > 0 { throw StudioError("\(verdict). See \(output.path).") }
        let recordsLabel = result.count == 1 ? "1 record" : "\(result.count) records"
        return "\(recordsLabel), \(verdict) · \(output.path)"
    }
}
