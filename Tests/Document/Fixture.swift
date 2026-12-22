// The same project contract as a studio, without an engine, app or renderer.
import Foundation

public enum Studio {
    public static let identifier = "io.github.theisegoria.historyfixture"
    public static let cli = "haptic-composer"
    public static let version = "0.0.0"
    public static let projectExtension = "hapticrules"
}

public struct Project: Codable, Equatable, Sendable {
    public var name = "Original"
    public var version = 1
    public var format = "io.github.theisegoria.hapticcomposer"
    public init() {}
    public static func read(_ data: Data) throws -> Self { try JSONDecoder().decode(Self.self,from:data) }
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}

public typealias StudioError = HistoryError
public enum Engine {
    public static let outputExtension = "hapticrules"
    public static func export(_ project: Project,to file: URL) throws { try project.encoded().write(to:file) }
}
