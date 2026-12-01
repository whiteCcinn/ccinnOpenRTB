import Foundation

/// A strict reading of JSON text (RFC 8259) that says where it stops being JSON and what is wrong there — Foundation's
/// error says neither. One pass without recursion: the stack is bounded by the nesting limit. It never replaces
/// Foundation's verdict on whether a document parses; it explains it, and it notes what Foundation lets through that
/// strict parsers reject (a trailing comma).
enum JSONSyntaxScan {
    struct Failure: Equatable {
        /// Where, in bytes: where a caret goes to fix it.
        var offset: Int
        /// What is wrong, without its position.
        var detail: String
        /// The value being read (RFC 6901).
        var pointer: String
    }

    struct TrailingComma: Equatable {
        var offset: Int
        /// The bracket it stands before.
        var bracket: Character
        /// The array or object it ends (RFC 6901).
        var pointer: String
    }

    struct Report: Equatable {
        var failure: Failure?
        /// Where the value ends (exclusive), or where reading it stopped.
        var end = 0
        /// The first `trailingCommaLimit` of them.
        var trailingCommas: [TrailingComma] = []
        var trailingCommaCount = 0
    }

    static let trailingCommaLimit = 20

    /// Reads one JSON value from byte `start`. With `allowsTextAfter`, what follows it is not read (a log line);
    /// otherwise only white space may follow. Without `explains`, a failure is only its offset (cheap to try again and
    /// again).
    static func run(_ bytes: UnsafeRawBufferPointer, from start: Int = 0, allowsTextAfter: Bool = false, explains: Bool = true,
                    depthLimit: Int = JSONValue.maxNestingDepth) -> Report {
        var scanner = Scanner(bytes: bytes, position: max(0, start), depthLimit: depthLimit, explains: explains)
        return scanner.run(allowsTextAfter: allowsTextAfter)
    }

    static func run(_ text: String) -> Report {
        var text = text
        return text.withUTF8 { run(UnsafeRawBufferPointer($0)) }
    }

    // MARK: Scanner

    /// An array or object that is open.
    private struct Container {
        let isObject: Bool
        let opened: Int
        /// Arrays: the element being read.
        var index = 0
        /// Objects: the current member's name, quotes included.
        var name: Range<Int>?

        var closing: UInt8 { isObject ? .closingBrace : .closingBracket }
        var closingName: String { isObject ? "`}`" : "`]`" }
        var noun: String { isObject ? "object" : "array" }
    }

    private enum Expectation {
        case value
        /// Just after `[`.
        case elementOrEnd
        /// Just after `{`.
        case memberOrEnd
        /// After a comma in an object.
        case member
        case colon
        case commaOrEnd
        /// The document's value is complete.
        case nothing
    }

    private struct Scanner {
        let bytes: UnsafeRawBufferPointer
        var position: Int
        let depthLimit: Int
        let explains: Bool
        var open: [Container] = []
        var report = Report()
        /// The last comma, until a value or a member name follows it.
        var pendingComma: Int?
        /// The value just read was a string (its quotes may be the mistake).
        var lastValueWasString = false

        init(bytes: UnsafeRawBufferPointer, position: Int, depthLimit: Int, explains: Bool) {
            self.bytes = bytes
            self.position = position
            self.depthLimit = depthLimit
            self.explains = explains
            open.reserveCapacity(min(max(depthLimit, 0), 256))
        }

        mutating func run(allowsTextAfter: Bool) -> Report {
            // RFC 8259 §8.1: a parser may ignore a byte order mark.
            if position == 0, bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { position = 3 }
            var expectation = Expectation.value
            while expectation != .nothing {
                skipWhitespace()
                guard position < bytes.count else {
                    failAtEnd()
                    break
                }
                guard let next = step(expectation) else { break }
                expectation = next
            }
            report.end = min(position, bytes.count)
            if report.failure == nil, !allowsTextAfter {
                skipWhitespace()
                if position < bytes.count { fail(at: position) { $0.textAfterDocument() } }
            }
            return report
        }

        // MARK: Steps

        /// Reads what `expectation` allows at `position`; `nil` after a failure.
        private mutating func step(_ expectation: Expectation) -> Expectation? {
            let byte = bytes[position]
            switch expectation {
            case .value, .elementOrEnd:
                if byte == .closingBracket, let container = open.last, !container.isObject, expectation == .elementOrEnd || pendingComma != nil {
                    return close(container)
                }
                return value(allowsEnd: expectation == .elementOrEnd)
            case .memberOrEnd, .member:
                if byte == .closingBrace, let container = open.last { return close(container) }
                guard byte == .quote else {
                    return failUnexpected(expectation == .member ? "a member name in double quotes" : "a member name in double quotes or `}`")
                }
                let start = position
                guard string() else { return nil }
                pendingComma = nil
                if let top = open.indices.last { open[top].name = start..<position }
                return .colon
            case .colon:
                guard byte == .colon else { return failUnexpected("`:` after the member name") }
                position += 1
                return .value
            case .commaOrEnd:
                return commaOrEnd(byte)
            case .nothing:
                return .nothing
            }
        }

        private mutating func commaOrEnd(_ byte: UInt8) -> Expectation? {
            guard let top = open.indices.last else { return .nothing }
            let container = open[top]
            if byte == .comma {
                pendingComma = position
                position += 1
                if container.isObject {
                    open[top].name = nil
                    return .member
                }
                open[top].index += 1
                return .value
            }
            if byte == container.closing { return close(container) }
            if byte == .closingBrace || byte == .closingBracket {
                return fail(at: position) {
                    "found \($0.found()) where \(container.closingName) closes the \(container.noun) opened at "
                        + TextPosition(offset: container.opened, in: $0.bytes).description
                }
            }
            return failUnexpected(container.isObject ? "`,` or `}` after the value" : "`,` or `]` after the value", quotesMayBeWrong: lastValueWasString)
        }

        private mutating func value(allowsEnd: Bool) -> Expectation? {
            let byte = bytes[position]
            switch byte {
            case .openingBrace, .openingBracket:
                guard open.count < depthLimit else {
                    return fail(at: position) { "nested deeper than \($0.depthLimit) levels of arrays and objects" }
                }
                pendingComma = nil
                open.append(Container(isObject: byte == .openingBrace, opened: position))
                position += 1
                return byte == .openingBrace ? .memberOrEnd : .elementOrEnd
            case .quote:
                guard string() else { return nil }
                lastValueWasString = true
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                guard number() else { return nil }
                lastValueWasString = false
            default:
                guard let length = literalLength() else { return failUnexpected(allowsEnd ? "a value or `]`" : "a value") }
                position += length
                lastValueWasString = false
            }
            pendingComma = nil
            return open.isEmpty ? .nothing : .commaOrEnd
        }

        /// Closes `container` (the innermost one); a comma just before is a trailing one.
        private mutating func close(_ container: Container) -> Expectation {
            if let comma = pendingComma {
                report.trailingCommaCount += 1
                if explains, report.trailingCommas.count < JSONSyntaxScan.trailingCommaLimit {
                    report.trailingCommas.append(TrailingComma(offset: comma, bracket: container.isObject ? "}" : "]",
                                                               pointer: pointer(to: open.dropLast())))
                }
            }
            position += 1
            pendingComma = nil
            lastValueWasString = false
            if !open.isEmpty { open.removeLast() }
            return open.isEmpty ? .nothing : .commaOrEnd
        }

        /// `true`, `false` or `null` at `position`.
        private func literalLength() -> Int? {
            for word: StaticString in ["true", "false", "null"] {
                let count = word.utf8CodeUnitCount
                guard position + count <= bytes.count else { continue }
                if (0..<count).allSatisfy({ bytes[position + $0] == word.utf8Start[$0] }) { return count }
            }
            return nil
        }

        // MARK: Strings

        /// Moves past the string that starts at `position`; `false` after a failure.
        private mutating func string() -> Bool {
            let opened = position
            var index = position + 1
            while index < bytes.count {
                let byte = bytes[index]
                if byte == .quote {
                    position = index + 1
                    return true
                }
                if byte < 0x20 {
                    fail(at: index) { _ in "\(Self.controlName(byte)) inside a string must be written `\(Self.controlEscape(byte))`" }
                    return false
                }
                guard byte == .backslash else {
                    index += 1
                    continue
                }
                guard let next = escapeEnd(at: index) else { return false }
                index = next
            }
            fail(at: bytes.count) { "the text ends inside the string that starts at \(TextPosition(offset: opened, in: $0.bytes))" }
            return false
        }

        /// After the escape at `index` (a backslash); `nil` after a failure.
        private mutating func escapeEnd(at index: Int) -> Int? {
            guard index + 1 < bytes.count else {
                fail(at: bytes.count) { _ in "the text ends inside a string, after a backslash" }
                return nil
            }
            switch bytes[index + 1] {
            case .quote, .backslash, UInt8(ascii: "/"), UInt8(ascii: "b"), UInt8(ascii: "f"), UInt8(ascii: "n"), UInt8(ascii: "r"), UInt8(ascii: "t"):
                return index + 2
            case UInt8(ascii: "u"):
                guard let unit = hexUnit(at: index + 2) else {
                    fail(at: index) { _ in "`\\u` takes four hexadecimal digits" }
                    return nil
                }
                return surrogateEnd(of: unit, at: index)
            default:
                fail(at: index) { "`\\\($0.scalarName(at: index + 1))` is not a JSON escape" }
                return nil
            }
        }

        /// A high surrogate needs its low half; Foundation rejects either half alone.
        private mutating func surrogateEnd(of unit: UInt32, at index: Int) -> Int? {
            switch unit {
            case 0xD800...0xDBFF:
                guard index + 7 < bytes.count, bytes[index + 6] == .backslash, bytes[index + 7] == UInt8(ascii: "u"),
                      let low = hexUnit(at: index + 8), (0xDC00...0xDFFF).contains(low) else {
                    fail(at: index) { _ in "half of a surrogate pair: the `\\u` escape of its other half must follow" }
                    return nil
                }
                return index + 12
            case 0xDC00...0xDFFF:
                fail(at: index) { _ in "the second half of a surrogate pair, without the first" }
                return nil
            default:
                return index + 6
            }
        }

        private func hexUnit(at index: Int) -> UInt32? {
            guard index + 4 <= bytes.count else { return nil }
            var value: UInt32 = 0
            for offset in 0..<4 {
                guard let digit = JSONEscapedText.hexValue(bytes[index + offset]) else { return nil }
                value = value << 4 | UInt32(digit)
            }
            return value
        }

        // MARK: Numbers

        /// RFC 8259 §6: an optional minus, an integer without leading zeros, an optional fraction and exponent.
        private mutating func number() -> Bool {
            let start = position
            var index = position
            if bytes[index] == UInt8(ascii: "-") { index += 1 }
            let integer = index
            index = digitsEnd(from: integer)
            if index == integer { return failNumber(at: start, "a minus sign needs digits after it") }
            if index - integer > 1, bytes[integer] == UInt8(ascii: "0") { return failNumber(at: start, "a number cannot start with a zero") }
            if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
                let fraction = index + 1
                index = digitsEnd(from: fraction)
                if index == fraction { return failNumber(at: index, "a decimal point needs digits after it") }
            }
            if index < bytes.count, bytes[index] | 0x20 == UInt8(ascii: "e") {
                index += 1
                if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
                let exponent = index
                index = digitsEnd(from: exponent)
                if index == exponent { return failNumber(at: index, "an exponent needs digits") }
            }
            position = index
            return true
        }

        private func digitsEnd(from start: Int) -> Int {
            var index = start
            while index < bytes.count, bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") { index += 1 }
            return index
        }

        private mutating func failNumber(at offset: Int, _ detail: StaticString) -> Bool {
            fail(at: offset) { _ in "\(detail)" }
            return false
        }

        // MARK: Failures

        private mutating func skipWhitespace() {
            while position < bytes.count {
                switch bytes[position] {
                case 0x20, 0x09, 0x0A, 0x0D: position += 1
                default: return
                }
            }
        }

        /// Always `nil`: no further step.
        @discardableResult
        private mutating func fail(at offset: Int, _ detail: (Scanner) -> String) -> Expectation? {
            let detail = explains ? detail(self) : ""
            position = min(offset, bytes.count)
            report.failure = Failure(offset: position, detail: detail, pointer: explains ? pointer(to: open[...]) : "")
            return nil
        }

        private mutating func failUnexpected(_ expected: StaticString, quotesMayBeWrong: Bool = false) -> Expectation? {
            fail(at: position) { scanner in
                let detail = "expected \(expected), found \(scanner.found())"
                if let hint = scanner.hint() { return detail + "; " + hint }
                return quotesMayBeWrong ? detail + "; a `\"` inside the string before it must be written `\\\"`" : detail
            }
        }

        private mutating func failAtEnd() {
            guard let container = open.last else {
                fail(at: bytes.count) { _ in "there is no JSON value" }
                return
            }
            fail(at: bytes.count) {
                "the text ends before \(container.closingName) closes the \(container.noun) opened at "
                    + TextPosition(offset: container.opened, in: $0.bytes).description
            }
        }

        private func textAfterDocument() -> String {
            switch bytes[position] {
            case .openingBrace, .openingBracket: "another JSON value starts after the first one"
            default: "text after the JSON, starting with \(found())"
            }
        }

        /// What is at `position`, quoted: a word, or one character (its code point when it cannot be seen).
        private func found() -> String {
            "`\(word() ?? scalarName(at: position))`"
        }

        private func word() -> String? {
            var end = position
            while end < bytes.count, end - position < 24, Self.isWordByte(bytes[end]) { end += 1 }
            return end - position > 1 ? String(decoding: UnsafeRawBufferPointer(rebasing: bytes[position..<end]), as: UTF8.self) : nil
        }

        private func hint() -> String? {
            switch scalar(at: position)?.value {
            case 0x27: return "JSON strings take double quotes"
            case 0x2018, 0x2019, 0x201C, 0x201D, 0x201E: return "a typographic quote: JSON takes the straight `\"`"
            case 0x2F, 0x23: return "JSON has no comments"
            case 0x2B, 0x2E: return "a number starts with a digit or a minus sign"
            case 0x5C: return "a backslash only stands inside a string"
            case 0xA0, 0x200B, 0x202F, 0x3000, 0xFEFF: return "an invisible character that is not JSON white space"
            default: break
            }
            switch word()?.lowercased() {
            case "none"?, "nil"?, "undefined"?: return "JSON writes `null`"
            case "true"?: return "JSON writes `true` in lower case"
            case "false"?: return "JSON writes `false` in lower case"
            case "nan"?, "infinity"?, "inf"?: return "JSON has no such number"
            default: return nil
            }
        }

        private func scalar(at offset: Int) -> Unicode.Scalar? {
            guard offset >= 0, offset < bytes.count else { return nil }
            let character = UnsafeRawBufferPointer(rebasing: bytes[offset..<min(offset + 4, bytes.count)])
            return String(decoding: character, as: UTF8.self).unicodeScalars.first
        }

        private func scalarName(at offset: Int) -> String {
            guard let scalar = scalar(at: offset) else { return "the end" }
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                return "U+" + String(format: "%04X", scalar.value)
            default:
                return String(scalar)
            }
        }

        private static func isWordByte(_ byte: UInt8) -> Bool {
            (byte | 0x20 >= UInt8(ascii: "a") && byte | 0x20 <= UInt8(ascii: "z")) || byte == UInt8(ascii: "_")
        }

        private static func controlName(_ byte: UInt8) -> String {
            switch byte {
            case 0x0A, 0x0D: "a line break"
            case 0x09: "a tab"
            default: "a control character (U+" + String(format: "%04X", byte) + ")"
            }
        }

        private static func controlEscape(_ byte: UInt8) -> String {
            switch byte {
            case 0x0A: "\\n"
            case 0x0D: "\\r"
            case 0x09: "\\t"
            default: "\\u" + String(format: "%04x", byte)
            }
        }

        // MARK: Pointer

        /// The value being read inside `containers`.
        private func pointer(to containers: ArraySlice<Container>) -> String {
            var pointer = JSONPointer.root
            for container in containers {
                if container.isObject {
                    guard let name = container.name else { break }
                    pointer = pointer.appending(JSONNestingScan.memberName(bytes[name]))
                } else {
                    pointer = pointer.appending(container.index)
                }
            }
            return pointer.description
        }
    }
}

private extension UInt8 {
    static let quote = UInt8(ascii: "\"")
    static let backslash = UInt8(ascii: "\\")
    static let comma = UInt8(ascii: ",")
    static let colon = UInt8(ascii: ":")
    static let openingBrace = UInt8(ascii: "{")
    static let closingBrace = UInt8(ascii: "}")
    static let openingBracket = UInt8(ascii: "[")
    static let closingBracket = UInt8(ascii: "]")
}
