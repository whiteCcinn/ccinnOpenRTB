import Foundation

/// Finds the element a VAST issue's path names (`VAST/Ad[1]/InLine/Creatives/Creative[2]/Linear@skipoffset`) in the
/// document's text, as the bytes of its start tag: what a click on the issue shows. One pass over the text, which need
/// not be well-formed; a path that goes further than the document gives the closest element on the way (the place where
/// a missing element belongs).
enum VASTPathLocator {
    /// `path` without its attribute: element names with their 1-based position among siblings of that name.
    struct Path: Equatable {
        var elements: [Element]
        var attribute: String?

        struct Element: Equatable {
            var name: String
            var index: Int
        }

        /// `nil` when `path` does not start at `VAST` (a path in a document fetched later names its hop).
        init?(_ path: String) {
            var text = Substring(path)
            if let at = text.lastIndex(of: "@") {
                attribute = String(text[text.index(after: at)...])
                text = text[..<at]
            }
            elements = text.split(separator: "/").map { part in
                guard part.last == "]", let open = part.lastIndex(of: "["),
                      let index = Int(part[part.index(after: open)...].dropLast()) else { return Element(name: String(part), index: 1) }
                return Element(name: String(part[..<open]), index: index)
            }
            guard elements.first?.name == "VAST" else { return nil }
        }
    }

    struct Match: Equatable {
        /// A start tag, or an attribute of it.
        var range: Range<Int>
        /// `false`: the path goes further than the document.
        var isExact: Bool
    }

    static func locate(_ path: Path, in bytes: UnsafeRawBufferPointer) -> Match? {
        var depth = 0
        var matched = 0
        var seen = 0
        var best: Match?
        var position = 0
        while position < bytes.count {
            guard bytes[position] == UInt8(ascii: "<") else {
                position += 1
                continue
            }
            if let end = skipped(bytes, at: position) {
                position = end
                continue
            }
            let isClosing = position + 1 < bytes.count && bytes[position + 1] == UInt8(ascii: "/")
            let end = tagEnd(bytes, from: position)
            if isClosing {
                depth -= 1
                if depth < matched { return best }
                position = end
                continue
            }
            let isEmpty = end - position >= 2 && bytes[end - 1] == UInt8(ascii: ">") && bytes[end - 2] == UInt8(ascii: "/")
            if depth == matched, matched < path.elements.count, localName(bytes, at: position + 1) == path.elements[matched].name {
                seen += 1
                if seen == path.elements[matched].index {
                    best = Match(range: position..<end, isExact: false)
                    matched += 1
                    seen = 0
                    if matched == path.elements.count {
                        guard let name = path.attribute else { return Match(range: position..<end, isExact: true) }
                        return attribute(name, of: position..<end, in: bytes).map { Match(range: $0, isExact: true) } ?? best
                    }
                    if isEmpty { return best }
                }
            }
            if !isEmpty { depth += 1 }
            position = end
        }
        return best
    }

    // MARK: Tags

    /// After a comment, a CDATA section, a processing instruction or a declaration at `position`.
    private static func skipped(_ bytes: UnsafeRawBufferPointer, at position: Int) -> Int? {
        if hasPrefix(bytes, at: position, "<!--") { return find("-->", in: bytes, from: position + 4) }
        if hasPrefix(bytes, at: position, "<![CDATA[") { return find("]]>", in: bytes, from: position + 9) }
        if hasPrefix(bytes, at: position, "<?") { return find("?>", in: bytes, from: position + 2) }
        if hasPrefix(bytes, at: position, "<!") { return find(">", in: bytes, from: position + 2) }
        guard position + 1 < bytes.count else { return bytes.count }
        let next = bytes[position + 1]
        // A `<` that starts no tag is text.
        return next == UInt8(ascii: "/") || isNameByte(next) ? nil : position + 1
    }

    /// After the tag at `position`; a `>` inside a quoted attribute does not end it.
    private static func tagEnd(_ bytes: UnsafeRawBufferPointer, from position: Int) -> Int {
        var quote: UInt8?
        var index = position + 1
        while index < bytes.count {
            let byte = bytes[index]
            if let open = quote {
                if byte == open { quote = nil }
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                quote = byte
            } else if byte == UInt8(ascii: ">") {
                return index + 1
            }
            index += 1
        }
        return bytes.count
    }

    private static func localName(_ bytes: UnsafeRawBufferPointer, at start: Int) -> String {
        var end = start
        var nameStart = start
        while end < bytes.count, isNameByte(bytes[end]) {
            if bytes[end] == UInt8(ascii: ":") { nameStart = end + 1 }
            end += 1
        }
        return String(decoding: UnsafeRawBufferPointer(rebasing: bytes[nameStart..<end]), as: UTF8.self)
    }

    /// `name="…"` in a start tag.
    private static func attribute(_ name: String, of tag: Range<Int>, in bytes: UnsafeRawBufferPointer) -> Range<Int>? {
        var index = tag.lowerBound
        while index < tag.upperBound, isNameByte(bytes[index]) || bytes[index] == UInt8(ascii: "<") { index += 1 }
        while index < tag.upperBound {
            guard isNameByte(bytes[index]) else {
                index += 1
                continue
            }
            let start = index
            while index < tag.upperBound, isNameByte(bytes[index]) { index += 1 }
            let found = String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self)
            while index < tag.upperBound, bytes[index] != UInt8(ascii: "\""), bytes[index] != UInt8(ascii: "'") { index += 1 }
            guard index < tag.upperBound else { return nil }
            let quote = bytes[index]
            index += 1
            while index < tag.upperBound, bytes[index] != quote { index += 1 }
            index = min(index + 1, tag.upperBound)
            if found == name { return start..<index }
        }
        return nil
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: ":"), UInt8(ascii: "_"), UInt8(ascii: "-"), UInt8(ascii: "."), 0x80...: true
        default: false
        }
    }

    private static func hasPrefix(_ bytes: UnsafeRawBufferPointer, at position: Int, _ prefix: StaticString) -> Bool {
        let count = prefix.utf8CodeUnitCount
        guard position + count <= bytes.count else { return false }
        return (0..<count).allSatisfy { bytes[position + $0] == prefix.utf8Start[$0] }
    }

    /// After the next `needle`, or the end of the text.
    private static func find(_ needle: StaticString, in bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        var position = start
        while position < bytes.count {
            if hasPrefix(bytes, at: position, needle) { return position + needle.utf8CodeUnitCount }
            position += 1
        }
        return bytes.count
    }
}
