import Foundation

/// One forward pass over an HTML document: its start tags, the text between tags, and the contents of raw-text elements
/// (the WHATWG tokenizer's rules, HTML §13.2.5, as far as a reader of a page needs them). Pure and linear: no byte is
/// searched twice, so an unterminated tag, quote, comment or element ends the scan, as it ends a browser's.
enum HTMLScan {
    struct Tag {
        /// Lower-case.
        var name: String
        /// The first of each name (lower-case), decoded; only of the tags asked for.
        var attributes: [String: String] = [:]
    }

    enum Token {
        case startTag(Tag)
        /// Text between two tags, trimmed, its first `maxTextBytes`; never empty.
        case text(String)
        /// What a `script`, `style`, `title` … holds.
        case rawText(Tag, ArraySlice<UInt8>)
    }

    static let maxTextBytes = 256
    static let maxAttributes = 64
    static let maxAttributeBytes = 8192

    /// Elements whose contents hold no tags (HTML §13.2.6.2, raw text and RCDATA).
    private static let rawTextElements: Set<String> = ["script", "style", "title", "textarea", "iframe", "noembed", "noframes", "xmp"]

    static func run(_ bytes: ArraySlice<UInt8>, attributesOf named: Set<String>, _ visit: (Token) -> Void) {
        var index = bytes.startIndex
        var textStart = index
        func flushText(upTo end: Int) {
            let text = trimmed(bytes[textStart..<end]).prefix(maxTextBytes)
            if !text.isEmpty { visit(.text(HTMLCharacterReferences.decode(String(decoding: text, as: UTF8.self)))) }
        }
        while index < bytes.endIndex {
            guard bytes[index] == lessThan, let kind = markup(after: index, in: bytes) else {
                index += 1
                continue
            }
            flushText(upTo: index)
            switch kind {
            case .comment:
                index = end(of: [dash, dash, greaterThan], in: bytes, from: index + 2)
            case .other:
                index = end(of: [greaterThan], in: bytes, from: index + 1)
            case .startTag:
                guard let (tag, next) = readTag(bytes, from: index + 1, attributesOf: named) else { return }
                visit(.startTag(tag))
                index = next
                if rawTextElements.contains(tag.name) {
                    guard let close = HTMLRawText.endTagStart(of: tag.name, in: bytes, from: next) else { return }
                    visit(.rawText(tag, bytes[next..<close]))
                    index = close
                }
            }
            textStart = index
        }
        flushText(upTo: bytes.endIndex)
    }

    // MARK: Markup

    private enum Markup {
        case startTag, comment
        /// An end tag, a doctype, a processing instruction.
        case other
    }

    /// What `<` at `index` opens; `nil`: it is text.
    private static func markup(after index: Int, in bytes: ArraySlice<UInt8>) -> Markup? {
        guard index + 1 < bytes.endIndex else { return nil }
        let next = bytes[index + 1]
        if isLetter(next) { return .startTag }
        if next == UInt8(ascii: "!") {
            return index + 3 < bytes.endIndex && bytes[index + 2] == dash && bytes[index + 3] == dash ? .comment : .other
        }
        return next == UInt8(ascii: "/") || next == UInt8(ascii: "?") ? .other : nil
    }

    /// After the first `pattern` at or after `start`, or the end.
    private static func end(of pattern: [UInt8], in bytes: ArraySlice<UInt8>, from start: Int) -> Int {
        var index = start
        while index + pattern.count <= bytes.endIndex {
            if bytes[index..<(index + pattern.count)].elementsEqual(pattern) { return index + pattern.count }
            index += 1
        }
        return bytes.endIndex
    }

    /// The tag whose name starts at `start`, and the index after its `>`; `nil`: it never ends.
    private static func readTag(_ bytes: ArraySlice<UInt8>, from start: Int, attributesOf named: Set<String>) -> (Tag, Int)? {
        let end = bytes.endIndex
        var index = start
        while index < end, !isSpace(bytes[index]), bytes[index] != slash, bytes[index] != greaterThan { index += 1 }
        var tag = Tag(name: lowercased(bytes[start..<index].prefix(32)))
        let keeps = named.contains(tag.name)
        while index < end {
            let byte = bytes[index]
            if byte == greaterThan { return (tag, index + 1) }
            if isSpace(byte) || byte == slash {
                index += 1
                continue
            }
            let nameStart = index
            index += 1  // an attribute's name may begin with `=`
            while index < end, !isSpace(bytes[index]), bytes[index] != slash, bytes[index] != greaterThan, bytes[index] != equals { index += 1 }
            let name = bytes[nameStart..<index]
            while index < end, isSpace(bytes[index]) { index += 1 }
            var value = bytes[index..<index]
            if index < end, bytes[index] == equals {
                index += 1
                while index < end, isSpace(bytes[index]) { index += 1 }
                guard index < end else { return nil }
                let quote = bytes[index]
                if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                    let valueStart = index + 1
                    index = valueStart
                    while index < end, bytes[index] != quote { index += 1 }
                    guard index < end else { return nil }
                    value = bytes[valueStart..<index]
                    index += 1
                } else {
                    let valueStart = index
                    while index < end, !isSpace(bytes[index]), bytes[index] != greaterThan { index += 1 }
                    value = bytes[valueStart..<index]
                }
            }
            guard keeps, name.count <= 64, value.count <= maxAttributeBytes, tag.attributes.count < maxAttributes else { continue }
            let key = lowercased(name)
            if tag.attributes[key] == nil { tag.attributes[key] = HTMLCharacterReferences.decode(String(decoding: value, as: UTF8.self)) }
        }
        return nil
    }

    // MARK: Bytes

    private static let lessThan = UInt8(ascii: "<")
    private static let greaterThan = UInt8(ascii: ">")
    private static let slash = UInt8(ascii: "/")
    private static let equals = UInt8(ascii: "=")
    private static let dash = UInt8(ascii: "-")

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (byte >= 0x09 && byte <= 0x0D && byte != 0x0B) }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z")) || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
    }

    private static func lowercased(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes.map { $0 >= UInt8(ascii: "A") && $0 <= UInt8(ascii: "Z") ? $0 + 32 : $0 }, as: UTF8.self)
    }

    private static func trimmed(_ bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var slice = bytes.drop(while: isSpace)
        while let last = slice.last, isSpace(last) { slice.removeLast() }
        return slice
    }
}

/// HTML character references (HTML §13.2.5.72), numeric and the named ones prose uses; anything else stays as written.
enum HTMLCharacterReferences {
    private static let named: [Substring: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "©", "reg": "®", "trade": "™", "hellip": "…",
        "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "times": "×", "eacute": "é",
    ]
    /// `&` and `;` aside, the longest reference read: `#x10FFFF`.
    private static let longest = 8

    static func decode(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "&")) else { return text }
        var result = ""
        var rest = Substring(text)
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[..<ampersand]
            let after = rest[rest.index(after: ampersand)...]
            if let semicolon = after.prefix(longest + 1).firstIndex(of: ";"), let character = character(after[..<semicolon]) {
                result += character
                rest = after[after.index(after: semicolon)...]
            } else {
                result += "&"
                rest = after
            }
        }
        return result + rest
    }

    private static func character(_ reference: Substring) -> String? {
        guard reference.first == "#" else { return named[reference] }
        let digits = reference.dropFirst()
        let isHex = digits.first == "x" || digits.first == "X"
        let number = isHex ? digits.dropFirst() : digits
        guard number.first?.isHexDigit == true, let value = UInt32(number, radix: isHex ? 16 : 10) else { return nil }
        return String(Unicode.Scalar(value) ?? "\u{FFFD}")
    }
}
