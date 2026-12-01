import Foundation

/// How a document was reached inside a longer text — cut out of it, unescaped from a JSON string, put in an envelope —
/// as steps from the outside in. It finds the document again and says where one of its bytes is in the outer text, so
/// an issue found in an unescaped response inside a log line is shown where the user can edit it.
public struct SourceTrail: Sendable, Hashable {
    enum Step: Sendable, Hashable {
        /// These bytes only.
        case slice(Range<Int>)
        /// The contents of a JSON string, decoded.
        case unescape
        /// Between these: a lone bid as the only bid of a response.
        case wrap(prefix: String, suffix: String)
    }

    private(set) var steps: [Step] = []

    /// The text itself.
    public static let whole = SourceTrail()

    func appending(_ step: Step) -> SourceTrail {
        var trail = self
        trail.steps.append(step)
        return trail
    }

    func appending(_ other: SourceTrail) -> SourceTrail {
        var trail = self
        trail.steps.append(contentsOf: other.steps)
        return trail
    }

    /// The document inside `text`; `nil` when the trail does not lead anywhere in it (it was made for another text).
    public func document(in text: String) -> String? {
        steps.isEmpty ? text : layers(of: Array(text.utf8))?.last.map { String(decoding: $0, as: UTF8.self) }
    }

    /// Where byte `offset` of the document is in `text` (both UTF-8 offsets); the start of what it came from when it is in
    /// something the trail added.
    public func offset(_ offset: Int, in text: String) -> Int? {
        if steps.isEmpty { return min(max(0, offset), text.utf8.count) }
        guard let layers = layers(of: Array(text.utf8)), let document = layers.last else { return nil }
        var offset = min(max(0, offset), document.count)
        for (step, outer) in zip(steps, layers).reversed() {
            switch step {
            case let .slice(range): offset += range.lowerBound
            case .unescape: offset = JSONEscapedText.decode(outer[...], limit: offset).end
            case let .wrap(prefix, _): offset = min(max(0, offset - prefix.utf8.count), outer.count)
            }
        }
        return offset
    }

    /// The text before the first step, then after each one.
    private func layers(of text: [UInt8]) -> [[UInt8]]? {
        var layers = [text]
        var current = text
        for step in steps {
            switch step {
            case let .slice(range):
                guard range.lowerBound >= 0, range.upperBound <= current.count else { return nil }
                current = Array(current[range])
            case .unescape:
                guard let decoded = JSONEscapedText.decodedBody(current[...]) else { return nil }
                current = decoded
            case let .wrap(prefix, suffix):
                current = Array(prefix.utf8) + current + Array(suffix.utf8)
            }
            layers.append(current)
        }
        return layers
    }
}
