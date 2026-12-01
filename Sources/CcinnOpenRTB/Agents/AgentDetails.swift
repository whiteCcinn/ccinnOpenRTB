import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit

/// get_network: entries as text and data.
@MainActor
enum AgentNetwork {
    private static let bodyCharacters = 4_000

    /// - Parameter text: looked for in what the agent may read: what it does not get, it cannot guess either.
    static func matches(_ entry: NetworkEntry, filter: String, text: String, _ writer: AgentWriter) -> Bool {
        switch filter {
        case "trackers": guard entry.category.isTracker else { return false }
        case "content": guard entry.category == .content || entry.category == .creative else { return false }
        case "navigation": guard entry.category == .navigation else { return false }
        case "problems": guard !entry.findings.isEmpty || entry.delivery == .blocked || AgentReport.isAutomatic(entry) else { return false }
        default: break
        }
        guard !text.isEmpty else { return true }
        return [entry.url, entry.trigger, entry.source, entry.template].contains { field in
            field.range(of: text, options: .caseInsensitive) != nil && writer.redactor.redact(field).range(of: text, options: .caseInsensitive) != nil
        }
    }

    static func lines(_ entries: [NetworkEntry], all: [NetworkEntry], start: Date?, _ writer: AgentWriter) -> [String] {
        let numbers = Dictionary(all.map { ($0.id, $0.sequence) }, uniquingKeysWith: { first, _ in first })
        return entries.map { entry in
            var line = writer.line(entry)
            if let start { line += " · " + TimelineFormat.offset(entry.startedAt.timeIntervalSince(start)) }
            if let parent = entry.parentID.flatMap({ numbers[$0] }) { line += entry.isRedirectHop ? " · redirected from #\(parent)" : " · caused by #\(parent)" }
            line += " · from " + writer.cut(entry.source, 160)
            if let note = entry.note, !note.isEmpty { line += " · " + writer.cut(note, 200) }
            return line
        }
    }

    static func json(_ entry: NetworkEntry, all: [NetworkEntry], _ writer: AgentWriter) -> JSONValue {
        ["entry": .int(Int64(entry.sequence)), "category": .string(entry.category.rawValue), "outcome": .string(RequestOutcome(entry).text), "url": .string(writer.url(entry.url)),
         "status": JSONValue(entry.status), "delivery": .string(entry.delivery.rawValue),
         "parent": JSONValue(entry.parentID.flatMap { id in all.first { $0.id == id }?.sequence })]
    }

    static func detail(_ entry: NetworkEntry, in monitor: NetworkMonitor, _ writer: AgentWriter) -> MCPToolResult {
        var lines = ["# Entry #\(entry.sequence)", writer.line(entry), "Method: \(entry.method.label(20))", "Delivery: \(entry.delivery.label)",
                     "As written: \(writer.url(entry.template))", "From: \(writer.cut(entry.source, 300))"]
        if !entry.replacedMacros.isEmpty { lines.append("Macros replaced: \(writer.cut(entry.replacedMacros.joined(separator: ", "), 400))") }
        if let note = entry.note { lines.append("Note: \(writer.cut(note, 400))") }
        for (title, headers) in [("Request headers" + (entry.requestHeadersAsSent ? "" : " (not sent as these)"), entry.requestHeaders), ("Response headers", entry.responseHeaders)]
            where !headers.isEmpty {
            lines.append("\(title):")
            lines += HTTPHeaders.sorted(headers).prefix(60).map { "  \($0.name.label(100)): \(writer.cut($0.value, 400))" }
        }
        let chain = monitor.chain(of: entry.id)
        if chain.count > 1 {
            lines.append("Redirects:")
            lines += chain.prefix(30).map { "  \(writer.url($0.url))" + ($0.status.map { " → HTTP \($0)" } ?? "") }
        }
        if let body = monitor.responseBody(for: entry.id), !body.isEmpty {
            let text = TextDecoding.string(from: body.prefix(200_000), charset: HTTPHeaders.charset(fromContentType: entry.responseHeader("Content-Type")))
            lines.append("Response body (\(body.count) bytes, the start):")
            lines += AgentText.data([writer.redactor.redact(text).bounded(to: bodyCharacters)])
        }
        return MCPToolResult(lines.joined(separator: "\n"), structured: json(entry, all: monitor.liveEntries, writer))
    }
}

/// get_markup: text with line numbers, marked as data.
enum AgentMarkup {
    private static let lineCharacters = 1_000

    static func result(_ arguments: JSONValue, what: String, _ documents: [(title: String, text: String)], redactor: IdentifierRedactor) -> MCPToolResult {
        var output: [String] = []
        for (title, text) in documents {
            // Redacted before anything is cut.
            let text = redactor.redact(text)
            if let offset = arguments["offset"]?.intValue.flatMap({ Int(exactly: $0) }) {
                let part = text.dropFirst(offset).prefix(6_000)
                output += ["\(title): \(text.count) characters, from \(offset)"] + AgentText.data([String(part)])
                continue
            }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let first = max(1, arguments["line"]?.intValue.flatMap { Int(exactly: $0) } ?? 1)
            let count = arguments["lines"]?.intValue.flatMap { Int(exactly: $0) } ?? 120
            let shown = lines.dropFirst(first - 1).prefix(count)
            output.append("\(title): \(lines.count) lines, \(text.utf8.count) bytes; lines \(first)–\(first - 1 + shown.count)")
            output += AgentText.data(shown.enumerated().map { index, line in
                let cut = line.count > lineCharacters ? "… (\(line.count) characters in this line: use `offset`)" : ""
                return "\(first + index): \(line.prefix(lineCharacters))\(cut)"
            })
        }
        return MCPToolResult(output.joined(separator: "\n"), structured: ["what": .string(what), "documents": .int(Int64(documents.count))])
    }

    @MainActor
    static func documents(_ what: String, _ session: AdSession) -> [(title: String, text: String)] {
        let candidate = session.prepared?.candidate ?? session.selectedCandidate
        switch what {
        case "adm":
            return candidate.flatMap { text(of: $0.markup) }.map { [("Markup of bid \(candidate?.id ?? "")", $0)] } ?? []
        case "html":
            guard let prepared = session.prepared, let text = text(of: prepared.deviceMarkup ?? prepared.candidate.markup) else { return [] }
            return [("Markup as the device received it", text)]
        case "resolved_vast":
            let vast = session.prepared?.native != nil ? session.nativeVideoVAST : session.prepared?.vast
            return (vast?.chain ?? []).prefix(12).enumerated().compactMap { index, hop in
                let text: String?
                if let body = hop.requestID.flatMap(session.monitor.responseBody(for:)) {
                    text = TextDecoding.string(from: body, charset: nil)
                } else if hop.url == nil, let prepared = session.prepared {
                    text = Self.text(of: prepared.deviceMarkup ?? prepared.candidate.markup)
                } else {
                    text = nil
                }
                return text.map { ("VAST document \(index + 1)" + (hop.url.map { " (\(URLText.host($0) ?? "fetched"))" } ?? " (in the bid)"), $0) }
            }
        default: return []
        }
    }

    private static func text(of markup: AdMarkup) -> String? {
        switch markup {
        case let .html(text), let .native(text), let .vast(.xml(text)), let .vast(.url(text)): text
        case let .image(banner): banner.imageURL
        case .none: nil
        }
    }
}

/// A picture of the device alone: the window has the pasted request next to it.
@MainActor
enum DevicePicture {
    static func png(of window: NSWindow, layout: ScreenLayout) async -> Data? {
        guard window.isVisible, let view = window.contentView?.superview ?? window.contentView, view.bounds.width > 0,
              let device = DeviceOnScreen(window: window, layout: layout)?.visibleFrame(in: view), window.sheets.isEmpty,
              let data = await SnapshotTool.render(window), let image = NSBitmapImageRep(data: data)?.cgImage else { return nil }
        let scale = CGFloat(image.width) / view.bounds.width
        let top = view.isFlipped ? device.minY : view.bounds.height - device.maxY
        let crop = CGRect(x: device.minX * scale, y: top * scale, width: device.width * scale, height: device.height * scale).integral
        guard let cut = image.cropping(to: crop) else { return nil }
        return NSBitmapImageRep(cgImage: cut).representation(using: .png, properties: [:])
    }
}

/// What an issue code is about, by its area.
enum AgentIssues {
    static func about(_ code: String) -> String {
        let areas: [(String, String)] = [
            ("openrtb.bid", "a bid of the response (OpenRTB 2.6 §4.2.3, or OpenRTB 3.0 “Bid” with AdCOM 1.0)"),
            ("openrtb.seatbid", "a `seatbid` (OpenRTB 2.6 §4.2.2)"),
            ("openrtb", "the bid response object (OpenRTB 2.6 §4.2.1, or the OpenRTB 3.0 envelope)"),
            ("request", "the bid request (OpenRTB 2.6 §3.2, or OpenRTB 3.0): it changes how the response is read"),
            ("native", "Native markup (OpenRTB Native Ads 1.2 §5)"),
            ("vast", "a VAST document (VAST 4.2; earlier versions by their own rules)"),
            ("adcom", "AdCOM 1.0 media"),
            ("macro", "macro substitution (OpenRTB 2.6 §4.4, VAST 4.2 §6)"),
            ("input", "the pasted text as a whole"),
            ("json", "the JSON text"),
        ]
        let area = areas.first { code == $0.0 || code.hasPrefix($0.0 + ".") }?.1
        let end = code.split(separator: ".").last.map(String.init) ?? ""
        let kind = switch end {
        case "missing": "Something required is missing"
        case "invalid": "A value is not what the specification allows"
        case "unknown": "A value is not one the specification lists"
        case "mismatch": "Two places disagree"
        case "empty": "Something is empty"
        case "duplicate": "Something occurs twice"
        default: "A finding"
        }
        return area.map { "\(kind), in \($0). The message of each place says what to change." } ?? "The app knows no area for this code; the message of each place says what it is."
    }
}
