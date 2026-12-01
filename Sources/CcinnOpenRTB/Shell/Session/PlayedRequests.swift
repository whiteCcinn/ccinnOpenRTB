import Foundation

/// The bid requests a session's plays were made with, newest last: what a play recorded holds its request's identifiers,
/// also after the request was edited or cleared. Bounded, the newest kept.
struct PlayedRequests: Equatable {
    static let limit = 40
    static let byteLimit = 16 * 1024 * 1024

    private(set) var texts: [String] = []

    mutating func add(_ text: String) {
        guard text.contains(where: { !$0.isWhitespace }) else { return }
        texts.removeAll { $0 == text }
        texts.append(text)
        var bytes = texts.reduce(0) { $0 + $1.utf8.count }
        while texts.count > 1, texts.count > Self.limit || bytes > Self.byteLimit { bytes -= texts.removeFirst().utf8.count }
    }
}
