import Foundation

/// An answer's Markdown as blocks of text (pure). Nothing in it is ever loaded: images are their alternative text, HTML is
/// shown as written, and a link is a link only to a web page, with the host it goes to beside its text.
public enum AssistantMarkdown {
    public enum Block: Sendable, Hashable {
        case heading(level: Int, text: String)
        case paragraph(String)
        /// `marker`: `•`, or `3.`.
        case item(indent: Int, marker: String, text: String)
        case quote(String)
        case code(language: String, text: String)
        case table(header: [String], rows: [[String]])
        case rule
    }

    /// More than anyone reads.
    static let maxBlocks = 2_000
    static let maxColumns = 12
    static let maxInlineBytes = 60_000

    public static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        var index = 0
        while index < lines.count, blocks.count < maxBlocks {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            index += 1
            if let fence = fence(trimmed) {
                flush()
                var code: [String] = []
                while index < lines.count, !closes(lines[index], fence) {
                    code.append(lines[index])
                    index += 1
                }
                index += 1
                blocks.append(.code(language: String(trimmed.drop { $0 == "`" || $0 == "~" }.prefix(20)), text: code.joined(separator: "\n")))
            } else if trimmed.isEmpty {
                flush()
            } else if let heading = heading(trimmed) {
                flush()
                blocks.append(heading)
            } else if isRule(trimmed) {
                flush()
                blocks.append(.rule)
            } else if trimmed.hasPrefix(">") {
                flush()
                var quote = [String(trimmed.dropFirst().drop { $0 == " " })]
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quote.append(String(lines[index].trimmingCharacters(in: .whitespaces).dropFirst().drop { $0 == " " }))
                    index += 1
                }
                blocks.append(.quote(quote.joined(separator: "\n")))
            } else if trimmed.contains("|"), index < lines.count, let columns = separatorColumns(lines[index]), cells(trimmed).count == columns {
                flush()
                let header = cells(trimmed)
                index += 1
                var rows: [[String]] = []
                while index < lines.count, lines[index].contains("|"), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    let row = cells(lines[index])
                    rows.append((0..<columns).map { $0 < row.count ? row[$0] : "" })
                    index += 1
                }
                blocks.append(.table(header: header, rows: rows))
            } else if let item = item(line) {
                flush()
                blocks.append(item)
            } else if paragraph.isEmpty, line.hasPrefix("  "), case let .item(indent, marker, text)? = blocks.last {
                // The next line of an item.
                blocks[blocks.count - 1] = .item(indent: indent, marker: marker, text: text + "\n" + trimmed)
            } else {
                paragraph.append(trimmed)
            }
        }
        flush()
        return blocks
    }

    // MARK: Lines

    private static func fence(_ line: String) -> String? {
        for mark in ["`", "~"] {
            let run = line.prefix { String($0) == mark }
            if run.count >= 3, mark == "~" || !line.dropFirst(run.count).contains("`") { return String(run) }
        }
        return nil
    }

    private static func closes(_ line: String, _ fence: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.count >= fence.count && line.allSatisfy { String($0) == fence.prefix(1) }
    }

    private static func heading(_ line: String) -> Block? {
        let marks = line.prefix { $0 == "#" }
        guard (1...6).contains(marks.count), line.dropFirst(marks.count).first == " " else { return nil }
        var text = line.dropFirst(marks.count).trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return .heading(level: marks.count, text: text.trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { $0 != " " }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    private static func item(_ line: String) -> Block? {
        let spaces = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        let indent = min(6, spaces / 2)
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            return .item(indent: indent, marker: "•", text: rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
        }
        let number = rest.prefix { $0.isASCII && $0.isNumber }
        guard (1...4).contains(number.count) else { return nil }
        let after = rest.dropFirst(number.count)
        guard let mark = after.first, ".)".contains(mark), after.dropFirst().first == " " else { return nil }
        return .item(indent: indent, marker: number + ".", text: after.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    private static func separatorColumns(_ line: String) -> Int? {
        let parts = cells(line)
        guard line.contains("-"), !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } && $0.contains("-") }) else { return nil }
        return parts.count
    }

    private static func cells(_ line: String) -> [String] {
        var line = line.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|"), !line.hasSuffix("\\|") { line.removeLast() }
        var cells: [String] = [""]
        var isEscaped = false
        for character in line {
            if isEscaped {
                cells[cells.count - 1] += character == "|" ? "|" : "\\" + String(character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "|", cells.count < maxColumns {
                cells.append("")
            } else {
                cells[cells.count - 1].append(character)
            }
        }
        if isEscaped { cells[cells.count - 1] += "\\" }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    // MARK: Inline

    /// Bold, italics, code and links of one block. Only `http` and `https` links are links, and they say where they go.
    public static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard text.utf8.count <= maxInlineBytes, let parsed = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        var result = AttributedString()
        for run in parsed.runs {
            var piece = AttributedString(parsed[run.range])
            piece.imageURL = nil
            piece.replacementIndex = nil
            guard let link = run.link else {
                result += piece
                continue
            }
            piece.link = webLink(link)
            result += piece
            let shown = String(parsed[run.range].characters)
            if let host = piece.link?.host(), !shown.contains(host) { result += AttributedString(" (" + host + ")") }
        }
        return result
    }

    /// The web page a link goes to; `nil`: it is no link to one.
    public static func webLink(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host()?.isEmpty == false else { return nil }
        return url
    }
}
