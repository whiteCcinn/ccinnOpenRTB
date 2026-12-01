import CryptoKit
import Foundation

/// Replaces a request's identifiers in any text (pure): as they are, in either case, with or without dashes,
/// percent-encoded (once or more, by any encoder), JSON- or HTML-escaped, as base64 (also inside a longer base64 text) and
/// as their usual hashes. Values of URL parameters and JSON members whose names say they are identifiers go too, whatever
/// they hold: a bid's URLs name people the pasted request does not.
public struct IdentifierRedactor: Sendable {
    /// Shorter values are only replaced where they are a whole parameter value.
    static let minimumLength = 4
    /// From this length a value is replaced inside a longer word too.
    static let anywhereLength = 8
    private static let decodingRounds = 3

    private struct Pattern: Sendable {
        var bytes: [UInt8]
        var label: String
        var isWholeWord: Bool
        /// A coordinate: the digits that follow belong to it.
        var takesDigits: Bool
    }

    /// Patterns by their first four bytes, folded.
    private let patterns: [UInt32: [Pattern]]
    /// Whole parameter values, lowercased.
    private let exact: [String: String]
    /// `false`: it changes nothing.
    public let isActive: Bool

    /// - Parameter identifiers: `nil` replaces nothing (the user chose to include them).
    public init(_ identifiers: [RequestIdentifier]?) {
        isActive = identifiers != nil
        var patterns: [UInt32: [Pattern]] = [:]
        var exact: [String: String] = [:]
        func add(_ text: String, _ label: String, isWholeWord: Bool, takesDigits: Bool = false) {
            let bytes = Array(text.utf8).map(Self.folded)
            guard bytes.count >= Self.minimumLength else { return }
            // A plus may have been read as a space (`Layer.decoded`).
            let spaced = bytes.map { $0 == UInt8(ascii: "+") ? UInt8(ascii: " ") : $0 }
            for bytes in spaced == bytes ? [bytes] : [bytes, spaced] {
                patterns[Self.key(bytes[0], bytes[1], bytes[2], bytes[3]), default: []].append(
                    Pattern(bytes: bytes, label: label, isWholeWord: isWholeWord, takesDigits: takesDigits))
            }
        }
        for identifier in identifiers ?? [] {
            let value = identifier.value
            guard !value.isEmpty else { continue }
            // Two characters of a place or a person say too little, and mean too much else.
            if identifier.strength != .weak || value.count >= 3 { exact[value.lowercased()] = identifier.label }
            switch identifier.strength {
            case .weak: continue
            case .coordinate:
                for form in Self.coordinateForms(value) { add(form, identifier.label, isWholeWord: true, takesDigits: true) }
            case .strong:
                add(value, identifier.label, isWholeWord: value.utf8.count < Self.anywhereLength)
                guard value.utf8.count >= Self.minimumLength else { continue }
                for form in Self.forms(value) { add(form, identifier.label, isWholeWord: form.utf8.count < Self.anywhereLength) }
            }
        }
        // The longest first: a value inside another goes with it.
        self.patterns = patterns.mapValues { $0.sorted { $0.bytes.count > $1.bytes.count } }
        self.exact = exact
    }

    static func mark(_ label: String) -> String { "[redacted:" + (label.isEmpty ? "id" : label) + "]" }

    /// A URL parameter's value, decoded or not, as it may be shown.
    public func value(_ value: String, ofParameter name: String) -> String {
        guard isActive, !value.isEmpty, !Self.isPlaceholder(value) else { return value }
        let decoded = value.removingPercentEncoding ?? value
        if RequestIdentifiers.identifierNames.contains(name.lowercased()) || Self.isAddress(decoded) { return Self.mark(name.lowercased()) }
        if let label = exact[value.lowercased()] ?? exact[decoded.lowercased()] { return Self.mark(label) }
        return redact(value)
    }

    public func redact(_ text: String) -> String {
        guard isActive, !text.isEmpty else { return text }
        let source = Array(text.utf8)
        var ranges: [(Range<Int>, String)] = []
        // The text as it is, and decoded: each round knows where its bytes come from.
        var layer = Layer(source)
        for round in 0...Self.decodingRounds {
            for (range, label) in namedRanges(in: layer.bytes) {
                ranges.append((Int(layer.starts[range.lowerBound])..<Int(layer.ends[range.upperBound - 1]), label))
            }
            if !patterns.isEmpty { search(layer, of: source, into: &ranges) }
            guard round < Self.decodingRounds, let next = layer.decoded() else { break }
            layer = next
        }
        return Self.replace(ranges, in: source)
    }

    // MARK: Values

    /// A text read through encodings: its bytes, and for each where it starts and ends in the original.
    private struct Layer {
        var bytes: [UInt8]
        var starts: [Int32]
        var ends: [Int32]

        init(_ source: [UInt8]) {
            bytes = source.map(IdentifierRedactor.folded)
            starts = source.indices.map { Int32(clamping: $0) }
            ends = source.indices.map { Int32(clamping: $0 + 1) }
        }

        private init(capacity: Int) {
            bytes = []
            starts = []
            ends = []
            bytes.reserveCapacity(capacity)
            starts.reserveCapacity(capacity)
            ends.reserveCapacity(capacity)
        }

        /// One round of `%XX`, `+` (a space, in a query), `\/`, `\u00XX` and `&amp;`; `nil`: nothing is encoded.
        func decoded() -> Layer? {
            var next = Layer(capacity: bytes.count)
            var changed = false
            var index = 0
            while index < bytes.count {
                let (byte, length) = decodedByte(at: index)
                if length > 1 || byte != bytes[index] { changed = true }
                next.bytes.append(byte)
                next.starts.append(starts[index])
                next.ends.append(ends[index + length - 1])
                index += length
            }
            return changed ? next : nil
        }

        private func decodedByte(at index: Int) -> (UInt8, Int) {
            let byte = bytes[index]
            switch byte {
            case UInt8(ascii: "%"):
                if let value = hex(index + 1, 2) { return (IdentifierRedactor.folded(value), 3) }
            case UInt8(ascii: "+"):
                return (UInt8(ascii: " "), 1)
            case UInt8(ascii: "\\"):
                if has("/", at: index + 1) { return (UInt8(ascii: "/"), 2) }
                if has("u00", at: index + 1), let value = hex(index + 4, 2) { return (IdentifierRedactor.folded(value), 6) }
            case UInt8(ascii: "&"):
                for (name, value) in [("amp;", UInt8(ascii: "&")), ("#38;", UInt8(ascii: "&")), ("#x2f;", UInt8(ascii: "/")), ("#47;", UInt8(ascii: "/")),
                                      ("quot;", UInt8(ascii: "\"")), ("#58;", UInt8(ascii: ":")), ("#x3a;", UInt8(ascii: ":"))] where has(name, at: index + 1) {
                    return (value, 1 + name.utf8.count)
                }
            default: break
            }
            return (byte, 1)
        }

        private func has(_ text: String, at index: Int) -> Bool {
            index + text.utf8.count <= bytes.count && bytes[index...].starts(with: text.utf8)
        }

        private func hex(_ index: Int, _ count: Int) -> UInt8? {
            guard index + count <= bytes.count else { return nil }
            var value: UInt8 = 0
            for byte in bytes[index..<index + count] {
                guard let digit = IdentifierRedactor.hexDigit(byte) else { return nil }
                value = value << 4 | digit
            }
            return value
        }
    }

    private func search(_ layer: Layer, of source: [UInt8], into ranges: inout [(Range<Int>, String)]) {
        let bytes = layer.bytes
        guard bytes.count >= Self.minimumLength else { return }
        var index = 0
        while index + Self.minimumLength <= bytes.count {
            defer { index += 1 }
            guard let candidates = patterns[Self.key(bytes[index], bytes[index + 1], bytes[index + 2], bytes[index + 3])] else { continue }
            for pattern in candidates {
                var end = index + pattern.bytes.count
                guard end <= bytes.count, bytes[index..<end].elementsEqual(pattern.bytes) else { continue }
                if pattern.takesDigits {
                    while end < bytes.count, Self.isDigit(bytes[end]) { end += 1 }
                }
                if pattern.isWholeWord {
                    if index > 0, Self.isWordByte(bytes[index - 1]) { continue }
                    if end < bytes.count, Self.isWordByte(bytes[end]) { continue }
                }
                let range = Int(layer.starts[index])..<Int(layer.ends[end - 1])
                if pattern.takesDigits, Self.isOffset(range, in: source) { continue }
                ranges.append((range, pattern.label))
                index = end - 1
                break
            }
        }
    }

    /// `+3.14 s`: how the app writes when something happened. A place is not written so.
    private static func isOffset(_ range: Range<Int>, in source: [UInt8]) -> Bool {
        guard range.lowerBound > 0, source[range.lowerBound - 1] == UInt8(ascii: "+") else { return false }
        return ["s", "ms"].contains { unit in
            let end = range.upperBound + 1 + unit.utf8.count
            return end <= source.count && source[range.upperBound] == UInt8(ascii: " ") && source[(range.upperBound + 1)..<end].elementsEqual(unit.utf8)
                && (end == source.count || !isWordByte(source[end]))
        }
    }

    // MARK: Named values

    /// `name=value` in a query and `"name":"value"` in JSON, where the name says it is an identifier.
    /// - Parameter bytes: folded.
    private func namedRanges(in bytes: [UInt8]) -> [(Range<Int>, String)] {
        var ranges: [(Range<Int>, String)] = []
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "="), let name = name(endingAt: index, in: bytes) {
                let end = bytes[(index + 1)...].firstIndex { Self.endsValue($0) } ?? bytes.count
                add(index + 1..<end, named: name, in: bytes, to: &ranges)
                index = end
            } else if byte == UInt8(ascii: "\""), let member = member(at: index, in: bytes) {
                add(member.value, named: member.name, in: bytes, to: &ranges)
                index = member.value.upperBound
            } else {
                index += 1
            }
        }
        return ranges
    }

    private func add(_ range: Range<Int>, named name: String, in bytes: [UInt8], to ranges: inout [(Range<Int>, String)]) {
        guard !range.isEmpty else { return }
        let value = String(decoding: bytes[range], as: UTF8.self)
        guard !Self.isPlaceholder(value) else { return }
        let decoded = (value.removingPercentEncoding ?? value).lowercased()
        if RequestIdentifiers.identifierNames.contains(name) {
            ranges.append((range, name))
        } else if let label = exact[value.lowercased()] ?? exact[decoded] {
            ranges.append((range, label))
        } else if Self.isAddress(decoded) {
            ranges.append((range, "ip"))
        }
    }

    /// The parameter name before the `=` at `index`: after `?`, `&`, `;` or `&amp;`.
    private func name(endingAt index: Int, in bytes: [UInt8]) -> String? {
        var start = index
        while start > 0, index - start < 40, Self.isNameByte(bytes[start - 1]) { start -= 1 }
        guard start < index, start > 0, [UInt8(ascii: "?"), UInt8(ascii: "&"), UInt8(ascii: ";")].contains(bytes[start - 1]) else { return nil }
        return String(decoding: bytes[start..<index], as: UTF8.self).lowercased()
    }

    /// `"name": "value"` or `\"name\": 12` whose opening quote is at `index`.
    private func member(at index: Int, in bytes: [UInt8]) -> (name: String, value: Range<Int>)? {
        var position = index + 1
        let nameStart = position
        while position < bytes.count, position - nameStart < 40, Self.isNameByte(bytes[position]) { position += 1 }
        let nameEnd = position
        func skip(_ allowed: [UInt8]) { while position < bytes.count, allowed.contains(bytes[position]) { position += 1 } }
        skip([UInt8(ascii: "\\")])
        guard nameEnd > nameStart, position < bytes.count, bytes[position] == UInt8(ascii: "\"") else { return nil }
        position += 1
        skip([UInt8(ascii: " "), 0x0A, 0x0D, 0x09])
        guard position < bytes.count, bytes[position] == UInt8(ascii: ":") else { return nil }
        position += 1
        skip([UInt8(ascii: " "), 0x0A, 0x0D, 0x09])
        let isText = position < bytes.count && (bytes[position] == UInt8(ascii: "\"") || bytes[position] == UInt8(ascii: "\\"))
        skip([UInt8(ascii: "\\")])
        if isText, position < bytes.count, bytes[position] == UInt8(ascii: "\"") { position += 1 }
        let end = bytes[position...].firstIndex { isText ? $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "\\") : [0x2C, 0x7D, 0x5D, 0x20, 0x0A, 0x0D].contains($0) }
            ?? bytes.count
        let name = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self).lowercased()
        guard RequestIdentifiers.identifierNames.contains(name) else { return nil }
        return (name, position..<end)
    }

    // MARK: Forms

    /// How else a value is written in a tracker.
    static func forms(_ value: String) -> [String] {
        var forms: [String] = []
        let cased = [value, value.lowercased(), value.uppercased()]
        let undashed = value.filter { $0 != "-" && $0 != ":" }
        if undashed.count >= anywhereLength, undashed != value { forms.append(undashed) }
        for text in Set(cased) {
            let data = Data(text.utf8)
            forms += [hex(Insecure.MD5.hash(data: data)), hex(Insecure.SHA1.hash(data: data)), hex(SHA256.hash(data: data))]
            forms += base64Forms(data)
        }
        return Array(Set(forms)).sorted()
    }

    private static func hex(_ digest: some Sequence<UInt8>) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The value as base64, on its own or at any place in a longer base64 text: the characters its bytes alone decide.
    private static func base64Forms(_ data: Data) -> [String] {
        var forms: [String] = []
        for shift in 0..<3 {
            let encoded = Array((Data(repeating: 0, count: shift) + data).base64EncodedString().utf8)
            let first = (shift * 8 + 5) / 6, last = (shift + data.count) * 8 / 6
            guard first < last, last <= encoded.count, last - first >= 6 else { continue }
            let text = String(decoding: encoded[first..<last], as: UTF8.self)
            forms.append(text)
            forms.append(text.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_"))
        }
        // All of it, the last character included.
        var whole = data.base64EncodedString()
        while whole.hasSuffix("=") { whole.removeLast() }
        forms += [whole, whole.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")]
        return forms.filter { $0.utf8.count >= 6 }
    }

    /// `31.230416` as trackers round it: `31.23`, `31.230`, … ; whole and one-decimal numbers are too common to look for.
    static func coordinateForms(_ value: String) -> [String] {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count >= 2, let number = Double(value), number.isFinite else { return [] }
        let truncated = parts[0] + "." + parts[1].prefix(2)
        let rounded = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), number)
        return Array(Set([String(truncated), rounded])).sorted()
    }

    // MARK: Bytes

    private static func replace(_ ranges: [(Range<Int>, String)], in source: [UInt8]) -> String {
        guard !ranges.isEmpty else { return String(decoding: source, as: UTF8.self) }
        var output: [UInt8] = []
        output.reserveCapacity(source.count)
        var position = 0
        for (range, label) in ranges.sorted(by: { $0.0.lowerBound != $1.0.lowerBound ? $0.0.lowerBound < $1.0.lowerBound : $0.0.upperBound > $1.0.upperBound }) {
            guard range.upperBound > position else { continue }
            if range.lowerBound >= position {
                output += source[position..<range.lowerBound]
                output += Array(mark(label).utf8)
            }
            // Overlapping ranges are one hole.
            position = range.upperBound
        }
        output += source[position...]
        return String(decoding: output, as: UTF8.self)
    }

    private static func key(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> UInt32 {
        UInt32(a) << 24 | UInt32(b) << 16 | UInt32(c) << 8 | UInt32(d)
    }

    fileprivate static func folded(_ byte: UInt8) -> UInt8 { (0x41...0x5A).contains(byte) ? byte + 32 : byte }
    private static func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
    private static func isWordByte(_ byte: UInt8) -> Bool { isDigit(byte) || (0x61...0x7A).contains(byte) || (0x41...0x5A).contains(byte) || byte >= 0x80 }
    private static func isNameByte(_ byte: UInt8) -> Bool { isWordByte(byte) && byte < 0x80 || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ".") }

    private static func endsValue(_ byte: UInt8) -> Bool {
        byte <= 0x20 || [UInt8(ascii: "&"), UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: ")"), UInt8(ascii: "\\"),
                         UInt8(ascii: "#"), UInt8(ascii: "`"), UInt8(ascii: "]"), UInt8(ascii: ";")].contains(byte)
    }

    fileprivate static func hexDigit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: byte - 0x30
        case 0x61...0x66: byte - 0x61 + 10
        case 0x41...0x46: byte - 0x41 + 10
        default: nil
        }
    }

    /// A macro that was not replaced, or no value at all: it names nobody.
    private static func isPlaceholder(_ value: String) -> Bool {
        let lowered = value.lowercased()
        return ["${", "[", "{", "%%", "%5b", "%7b", "%24%7b", "__"].contains { lowered.hasPrefix($0) } || ["-1", "0", "1", ""].contains(lowered)
    }

    /// An IPv4 or IPv6 address.
    private static func isAddress(_ value: String) -> Bool {
        var four = in_addr(), six = in6_addr()
        return value.split(separator: ".", omittingEmptySubsequences: false).count == 4 && inet_pton(AF_INET, value, &four) == 1
            || value.contains(":") && inet_pton(AF_INET6, value, &six) == 1
    }
}
