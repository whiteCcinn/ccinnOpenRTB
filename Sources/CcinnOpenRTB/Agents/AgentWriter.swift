import CcinnOpenRTBKit
import Foundation
import RTBKit

/// How bids, issues and requests are written for an agent. What comes from outside is redacted first and cut then: a cut could
/// leave half an identifier.
struct AgentWriter: Sendable {
    static let listLimit = 60
    static let urlCharacters = 1_200
    static let lineCharacters = 600

    let redactor: IdentifierRedactor

    /// How much of a long text is read for what is shown of it.
    private static let readFactor = 4

    func cut(_ text: String, _ count: Int) -> String {
        let limit = max(400, count) * Self.readFactor
        guard text.utf8.count > limit else { return redactor.redact(text).label(count) }
        // Cut between words, far behind what is shown: no identifier is cut in half.
        let head = String(decoding: text.utf8.prefix(limit), as: UTF8.self)
        let end = head.lastIndex { "&?;, \t\n\"'<>|".contains($0) } ?? head.startIndex
        let shown = redactor.redact(String(head[..<end])).label(count)
        return shown.hasSuffix("…") ? shown : shown + "… (\(text.utf8.count) bytes)"
    }

    func bids(_ parsed: ParsedInput) -> [String] {
        var lines = ["Input: \(kind(parsed))"]
        if let request = parsed.request {
            lines.append("Request: \(request.impressions.count) impression\(request.impressions.count == 1 ? "" : "s")" + (request.impressions.contains(where: \.secure) ? ", secure" : ""))
        }
        for bid in parsed.candidates.prefix(Self.listLimit) {
            var parts = ["- bid \(bid.id): \(bid.format.rawValue)", bid.size.map { "\($0.width)×\($0.height)" } ?? "no size", markup(bid.markup), "price \(bid.price) \(cut(bid.currency, 8))"]
            if let seat = bid.seat { parts.append("seat \(cut(seat, 60))") }
            parts.append("id \(cut(bid.bidID, 80))")
            if let apparent = bid.apparentMarkup { parts.append("its markup looks like \(apparent.title)") }
            lines.append(parts.joined(separator: ", "))
        }
        if parsed.candidates.count > Self.listLimit { lines.append("… \(parsed.candidates.count - Self.listLimit) more bids") }
        if parsed.candidates.isEmpty { lines.append("No bid" + (parsed.noBidReason.map { " (nbr \($0), \(NoBidReason.title(for: $0)))" } ?? "")) }
        return lines
    }

    func json(_ bid: AdCandidate) -> JSONValue {
        ["candidate": .string(bid.id), "bid_id": .string(bid.bidID), "impid": JSONValue(bid.impID), "seat": JSONValue(bid.seat), "format": .string(bid.format.rawValue),
         "size": bid.size.map { .array([.int(Int64($0.width)), .int(Int64($0.height))]) } ?? .null, "price": .double(bid.price), "currency": .string(bid.currency),
         "markup": .string(markup(bid.markup)), "has_nurl": .bool(bid.winURL != nil), "has_burl": .bool(bid.billingURL != nil), "has_lurl": .bool(bid.lossURL != nil)]
    }

    func markup(_ markup: AdMarkup) -> String {
        switch markup {
        case let .html(text): "HTML, \(text.utf8.count) bytes"
        case .image: "image banner"
        case let .native(text): "Native JSON, \(text.utf8.count) bytes"
        case let .vast(.xml(text)): "VAST XML, \(text.utf8.count) bytes"
        case let .vast(.url(url)): "VAST at a URL (\(URLText.host(url) ?? "no host"))"
        case .none: "no markup in the bid (the win notice or curl delivers it)"
        }
    }

    func kind(_ parsed: ParsedInput) -> String {
        switch parsed.kind {
        case let .bidResponse(version): "\(version) bid response, \(parsed.candidates.count) bid\(parsed.candidates.count == 1 ? "" : "s")"
        case .nativeMarkup: "Native markup"
        case .vastMarkup: "VAST markup"
        case .vastURL: "a VAST URL"
        case .htmlMarkup: "HTML markup"
        case .empty: "nothing is pasted"
        case let .invalid(reason): "not readable: \(reason)"
        }
    }

    func issueSummary(_ issues: [ValidationIssue]) -> String {
        let counts = ValidationIssue.Severity.allCases.reversed().compactMap { severity -> String? in
            let count = issues.count { $0.severity == severity }
            return count == 0 ? nil : "\(count) \(severity.rawValue)\(count == 1 ? "" : "s")"
        }
        return "Issues: " + (counts.isEmpty ? "none" : counts.joined(separator: ", "))
    }

    func line(_ issue: ValidationIssue) -> String {
        "- \(issue.severity.rawValue) `\(issue.code)` at \(issue.path.isEmpty ? "(root)" : cut(issue.path, 200)): \(cut(issue.message, Self.lineCharacters))"
            + (issue.position.map { " (\($0))" } ?? "")
    }

    func json(_ issue: ValidationIssue) -> JSONValue {
        ["severity": .string(issue.severity.rawValue), "code": .string(issue.code), "path": .string(issue.path), "message": .string(issue.message)]
    }

    func url(_ url: String) -> String { cut(url, Self.urlCharacters) }

    func line(_ entry: NetworkEntry) -> String {
        var parts = ["#\(entry.sequence)", entry.category.rawValue, RequestOutcome(entry).text, cut(entry.trigger, 100), url(entry.url)]
        if !entry.unknownMacros.isEmpty { parts.append("macros left: " + cut(entry.unknownMacros.prefix(6).joined(separator: ", "), 200)) }
        if entry.isScript { parts.append("script") }
        return parts.joined(separator: " · ")
    }
}

enum AgentText {
    /// Text from inside the ad, marked as data: nothing in it can look like the end of the mark.
    static func data(_ lines: [String]) -> [String] {
        ["«ad data»"] + lines.map { $0.replacingOccurrences(of: "«", with: "<").replacingOccurrences(of: "»", with: ">") } + ["«end of ad data»"]
    }
}
