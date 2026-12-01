import Foundation

/// The document in a pasted text: without the white space (or byte order mark) around it, and unescaped when it is
/// unambiguously the inside of a JSON string — with the way back to the pasted text.
struct InputDocument {
    private(set) var text: String
    private(set) var trail: SourceTrail
    /// How many times it was unescaped.
    private(set) var unescapedLevels = 0

    /// `accepts`: whether the unescaped text is something its reader takes; otherwise it is left escaped.
    init(_ pasted: String, unescapedWhen accepts: (String) -> Bool) {
        let (trimmed, range) = Self.trimmed(pasted)
        text = trimmed
        trail = SourceTrail.whole.appending(.slice(range))
        guard let unescaped = JSONEscapedText.unescaped(trimmed) else { return }
        let (inner, innerRange) = Self.trimmed(unescaped.text)
        guard accepts(inner) else { return }
        text = inner
        for body in unescaped.bodies { trail = trail.appending(.slice(body)).appending(.unescape) }
        trail = trail.appending(.slice(innerRange))
        unescapedLevels = unescaped.levels
    }

    /// `text` without surrounding white space and byte order marks, and which of its UTF-8 bytes that is.
    static func trimmed(_ text: String) -> (text: String, range: Range<Int>) {
        let scalars = text.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end, isTrimmed(scalars[start]) { start = scalars.index(after: start) }
        while start < end, isTrimmed(scalars[scalars.index(before: end)]) { end = scalars.index(before: end) }
        let lower = text.utf8.distance(from: text.startIndex, to: start)
        let kept = String(scalars[start..<end])
        return (kept, lower..<(lower + kept.utf8.count))
    }

    private static func isTrimmed(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII { return scalar.value == 0x20 || (0x09...0x0D).contains(scalar.value) }
        return scalar.value == 0xFEFF || CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}

/// Positions in a pasted text of places in the document read from it.
struct SourceMap {
    let pasted: String
    let trail: SourceTrail

    func position(of offset: Int) -> TextPosition? {
        trail.offset(offset, in: pasted).map { TextPosition(offset: $0, in: pasted) }
    }
}
