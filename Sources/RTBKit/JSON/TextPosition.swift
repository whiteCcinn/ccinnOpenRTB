import Foundation

/// A place in a text: where an editor puts its caret, and what a message calls it ("line 3, column 12").
public struct TextPosition: Sendable, Hashable, CustomStringConvertible {
    /// UTF-8 bytes from the start of the text.
    public var offset: Int
    /// From 1. CR, LF and CRLF each end a line, as an editor counts.
    public var line: Int
    /// From 1, in Unicode scalars.
    public var column: Int

    public init(offset: Int, line: Int, column: Int) {
        self.offset = offset
        self.line = line
        self.column = column
    }

    public var description: String { "line \(line), column \(column)" }

    /// The position of byte `offset` of `text` (clamped to the text; one pass).
    public init(offset: Int, in text: String) {
        var text = text
        self = text.withUTF8 { TextPosition(offset: offset, in: UnsafeRawBufferPointer($0)) }
    }

    init(offset: Int, in bytes: UnsafeRawBufferPointer) {
        let end = min(max(0, offset), bytes.count)
        var line = 1
        var lineStart = 0
        var index = 0
        while index < end {
            let byte = bytes[index]
            index += 1
            if byte == 0x0A || (byte == 0x0D && !(index < bytes.count && bytes[index] == 0x0A)) {
                line += 1
                lineStart = index
            }
        }
        var column = 1
        for index in min(lineStart, end)..<end where bytes[index] & 0xC0 != 0x80 { column += 1 }
        self.init(offset: end, line: line, column: column)
    }
}
