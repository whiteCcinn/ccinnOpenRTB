import Foundation

/// Finds the value an RFC 6901 pointer names in JSON text, as bytes: what a click on an issue shows, and where a response
/// inside an envelope is cut out. It reads only as much as it needs and never fails: malformed text, or a pointer that
/// goes further than the document, gives the closest value on the way.
enum JSONLocator {
    struct Match: Equatable {
        /// The value (strings with their quotes).
        var value: Range<Int>
        /// The member's name, quotes included, when the value is an object's member.
        var name: Range<Int>?
        /// How many of the pointer's tokens led here.
        var matched: Int
    }

    /// The tokens of an RFC 6901 pointer; `nil` when it is not one.
    static func tokens(of pointer: String) -> [String]? {
        guard !pointer.isEmpty else { return [] }
        guard pointer.first == "/" else { return nil }
        return pointer.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map {
            $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
        }
    }

    static func locate(_ tokens: [String], in bytes: UnsafeRawBufferPointer) -> Match {
        var start = skipWhitespace(bytes, from: hasByteOrderMark(bytes) ? 3 : 0)
        var name: Range<Int>?
        var matched = 0
        for token in tokens {
            guard start < bytes.count, let child = child(token, at: start, in: bytes) else { break }
            start = child.value
            name = child.name
            matched += 1
        }
        return Match(value: start..<valueEnd(bytes, from: start), name: name, matched: matched)
    }

    private static func hasByteOrderMark(_ bytes: UnsafeRawBufferPointer) -> Bool {
        bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF
    }

    /// Where member or element `token` of the container at `start` begins. Of members with the same name, the first: the
    /// one Foundation keeps.
    private static func child(_ token: String, at start: Int, in bytes: UnsafeRawBufferPointer) -> (value: Int, name: Range<Int>?)? {
        let isObject = bytes[start] == UInt8(ascii: "{")
        guard isObject || bytes[start] == UInt8(ascii: "[") else { return nil }
        let wanted = isObject ? nil : Int(token)
        if !isObject, wanted == nil { return nil }
        var position = start + 1
        var index = 0
        while true {
            position = skipWhitespace(bytes, from: position)
            guard position < bytes.count, bytes[position] != UInt8(ascii: "}"), bytes[position] != UInt8(ascii: "]") else { return nil }
            var name: Range<Int>?
            if isObject {
                guard bytes[position] == UInt8(ascii: "\"") else { return nil }
                let end = stringEnd(bytes, from: position)
                let nameRange = position..<end
                name = nameRange
                position = skipWhitespace(bytes, from: end)
                guard position < bytes.count, bytes[position] == UInt8(ascii: ":") else { return nil }
                position = skipWhitespace(bytes, from: position + 1)
                if isName(nameRange, equalTo: token, in: bytes) { return position < bytes.count ? (position, name) : nil }
            } else if index == wanted {
                return (position, nil)
            }
            let end = valueEnd(bytes, from: position)
            guard end > position else { return nil }
            position = skipWhitespace(bytes, from: end)
            guard position < bytes.count, bytes[position] == UInt8(ascii: ",") else { return nil }
            position += 1
            index += 1
        }
    }

    private static func isName(_ quoted: Range<Int>, equalTo token: String, in bytes: UnsafeRawBufferPointer) -> Bool {
        guard quoted.count >= 2 else { return false }
        let unquoted = (quoted.lowerBound + 1)..<(quoted.upperBound - 1)
        if bytes[unquoted].contains(UInt8(ascii: "\\")) { return JSONNestingScan.memberName(bytes[quoted]) == token }
        return unquoted.count == token.utf8.count && bytes[unquoted].elementsEqual(token.utf8)
    }

    // MARK: Values

    /// After the value at `start`, read loosely: brackets are counted outside strings, anything else ends at a separator.
    static func valueEnd(_ bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        guard start < bytes.count else { return bytes.count }
        switch bytes[start] {
        case UInt8(ascii: "\""):
            return stringEnd(bytes, from: start)
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            var depth = 0
            var position = start
            while position < bytes.count {
                switch bytes[position] {
                case UInt8(ascii: "\""):
                    position = stringEnd(bytes, from: position)
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    if depth == 0 { return position + 1 }
                default:
                    break
                }
                position += 1
            }
            return bytes.count
        default:
            var position = start
            while position < bytes.count {
                switch bytes[position] {
                case UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]"), 0x20, 0x09, 0x0A, 0x0D: return position
                default: position += 1
                }
            }
            return position
        }
    }

    /// After the string that starts at `start`.
    private static func stringEnd(_ bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        var position = start + 1
        while position < bytes.count {
            switch bytes[position] {
            case UInt8(ascii: "\""): return position + 1
            case UInt8(ascii: "\\"): position += 2
            default: position += 1
            }
        }
        return bytes.count
    }

    static func skipWhitespace(_ bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        var position = start
        while position < bytes.count {
            switch bytes[position] {
            case 0x20, 0x09, 0x0A, 0x0D: position += 1
            default: return position
            }
        }
        return bytes.count
    }
}
