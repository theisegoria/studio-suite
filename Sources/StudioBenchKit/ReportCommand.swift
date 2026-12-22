import Foundation

struct StudioError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    init(verbatim message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension StudioBench {
    public static let usage = """
    studio-bench <project folder or history.jsonl>... --out <new folder> [--aliases <map.json>] [--confirm-with <repeats.jsonl>] [--fail-on-regression | --fail-on-confirmed]
    """

    public static func run(_ arguments: [String]) throws -> String {
        try reportCommand(arguments)
    }
}
