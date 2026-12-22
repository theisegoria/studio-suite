/// The editors define `Studio` themselves, in Sources/Kit/Studio.swift. This stand-in lets the shared sources
/// build here on their own. It is never copied to an editor.
enum Studio {
    static let version = "1.0.0"
}
