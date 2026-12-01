import Foundation

/// The place an issue names, in the text the user pasted.
public struct IssueTarget: Sendable, Hashable {
    public enum Side: Sendable, Hashable {
        case response, request
    }

    public var side: Side
    /// UTF-8 bytes of that text: what to show selected; empty for a caret.
    public var range: Range<Int>
    /// `false`: the closest place on the way (a missing member's object, a document that was fetched).
    public var isExact: Bool

    public init(side: Side, range: Range<Int>, isExact: Bool) {
        self.side = side
        self.range = range
        self.isExact = isExact
    }
}

/// Finds an issue's path in the pasted text, through everything it was read from: an envelope, a log line, an escaped
/// text, JSON or VAST inside a string. Pure and linear in the text; run it off the main actor.
public enum IssueLocator {
    /// - Parameters:
    ///   - rendered: the bid that VAST issues (found while resolving it) are about.
    public static func target(of issue: ValidationIssue, in parsed: ParsedInput, response: String, request: String,
                              rendered: AdCandidate?) -> IssueTarget? {
        if issue.path.hasPrefix(requestPrefix) {
            if let position = issue.position { return caret(at: position.offset, in: request, side: .request) }
            let document = InputDocument(request) { $0.first == "{" }
            guard let tokens = JSONLocator.tokens(of: String(issue.path.dropFirst(requestPrefix.count))) else { return nil }
            return target(tokens, in: Document(text: document.text, trail: document.trail, pasted: request), side: .request)
        }
        if let position = issue.position { return caret(at: position.offset, in: response, side: .response) }
        guard let text = parsed.source.document(in: response) else { return nil }
        let document = Document(text: text, trail: parsed.source, pasted: response)
        if let tokens = JSONLocator.tokens(of: issue.path) { return target(tokens, in: document, side: .response) }
        return vastTarget(issue.path, in: document, kind: parsed.kind, rendered: rendered)
    }

    private static let requestPrefix = BidRequestReader.rootPointer.description

    /// How long a value still is shown whole.
    private static let longestSelection = 120

    /// A document and the way back to the text it is in.
    private struct Document {
        let bytes: [UInt8]
        let trail: SourceTrail
        let pasted: String

        init(text: String, trail: SourceTrail, pasted: String) {
            self.init(bytes: Array(text.utf8), trail: trail, pasted: pasted)
        }

        init(bytes: [UInt8], trail: SourceTrail, pasted: String) {
            self.bytes = bytes
            self.trail = trail
            self.pasted = pasted
        }

        /// The document inside the JSON string at `range` (quotes included).
        func inside(_ range: Range<Int>) -> Document? {
            guard range.count >= 2, bytes[range.lowerBound] == UInt8(ascii: "\"") else { return nil }
            let body = (range.lowerBound + 1)..<(range.upperBound - 1)
            return JSONEscapedText.decodedBody(bytes[body]).map {
                Document(bytes: $0, trail: trail.appending(.slice(body)).appending(.unescape), pasted: pasted)
            }
        }

        func target(_ range: Range<Int>, side: IssueTarget.Side, isExact: Bool) -> IssueTarget? {
            guard let lower = trail.offset(range.lowerBound, in: pasted), let upper = trail.offset(range.upperBound, in: pasted) else { return nil }
            return IssueTarget(side: side, range: lower..<max(lower, upper), isExact: isExact)
        }
    }

    private static func caret(at offset: Int, in text: String, side: IssueTarget.Side) -> IssueTarget {
        let offset = min(max(0, offset), text.utf8.count)
        return IssueTarget(side: side, range: offset..<offset, isExact: true)
    }

    // MARK: JSON

    private static func target(_ tokens: [String], in document: Document, side: IssueTarget.Side, depth: Int = 0) -> IssueTarget? {
        let match = document.bytes.withUnsafeBytes { JSONLocator.locate(tokens, in: $0) }
        let isExact = match.matched == tokens.count
        if !isExact, depth < InputRecoveryScan.maxEmbedding, let inner = document.inside(match.value),
           inner.bytes.first == UInt8(ascii: "{") || inner.bytes.first == UInt8(ascii: "[") {
            let rest = Array(tokens.dropFirst(match.matched))
            // Inside the string when it goes there at all, else the string itself.
            if let found = target(rest, in: inner, side: side, depth: depth + 1) { return found }
        }
        return document.target(selection(of: match), side: side, isExact: isExact)
    }

    /// The member with its value, the member's name when the value is long, or where a long element starts.
    private static func selection(of match: JSONLocator.Match) -> Range<Int> {
        let isShort = match.value.count <= longestSelection
        if let name = match.name { return isShort ? name.lowerBound..<match.value.upperBound : name }
        return isShort ? match.value : match.value.lowerBound..<min(match.value.lowerBound + 1, match.value.upperBound)
    }

    // MARK: VAST

    /// `VAST/Ad[1]/…` in the rendered bid's markup, `hop 2 › VAST/…` in a document fetched for it (the editor has only
    /// the tag that led there), `nurl` and `display.curl` the bid's members.
    private static func vastTarget(_ path: String, in document: Document, kind: InputKind, rendered: AdCandidate?) -> IssueTarget? {
        let local = path.range(of: " › ").map { String(path[$0.upperBound...]) } ?? path
        let isFetched = local != path
        if kind == .vastMarkup {
            return xmlTarget(isFetched ? "VAST" : local, in: document, isFetched: isFetched)
        }
        guard let rendered, let bid = bidPointer(rendered, kind: kind) else { return nil }
        if local == "nurl" { return target(bid + ["nurl"], in: document, side: .response) }
        if local == "display.curl" { return target(bid + ["media", "ad", "display", "curl"], in: document, side: .response) }
        let tokens = bid + markupTokens(rendered, kind: kind)
        let match = document.bytes.withUnsafeBytes { JSONLocator.locate(tokens, in: $0) }
        if !isFetched, match.matched == tokens.count, let markup = document.inside(match.value),
           let found = xmlTarget(local, in: markup, isFetched: false) { return found }
        return document.target(selection(of: match), side: .response, isExact: false)
    }

    private static func xmlTarget(_ path: String, in document: Document, isFetched: Bool) -> IssueTarget? {
        guard let path = VASTPathLocator.Path(path),
              let match = document.bytes.withUnsafeBytes({ VASTPathLocator.locate(path, in: $0) }) else { return nil }
        let isShort = match.range.count <= longestSelection
        return document.target(isShort ? match.range : match.range.lowerBound..<(match.range.lowerBound + 1), side: .response,
                               isExact: match.isExact && !isFetched)
    }

    private static func bidPointer(_ candidate: AdCandidate, kind: InputKind) -> [String]? {
        guard case let .bidResponse(version) = kind else { return nil }
        let indices = candidate.id.split(separator: ".").map(String.init)
        guard indices.count == 2 else { return nil }
        let bid = ["seatbid", indices[0], "bid", indices[1]]
        if case .v3 = version { return ["openrtb", "response"] + bid }
        return bid
    }

    private static func markupTokens(_ candidate: AdCandidate, kind: InputKind) -> [String] {
        guard case .bidResponse(.v3) = kind else { return ["adm"] }
        switch candidate.format {
        case .video: return ["media", "ad", "video", "adm"]
        case .audio: return ["media", "ad", "audio", "adm"]
        case .native: return ["media", "ad", "display", "native"]
        case .banner: return ["media", "ad", "display", "adm"]
        }
    }
}

/// Which bid an issue is about.
public enum IssueScope {
    /// The id (`"0.1"`) of the bid `issue` is about: by its path, or the rendered bid for what rendering found (VAST
    /// paths). `nil`: the response or request as a whole, so every bid.
    public static func candidateID(of issue: ValidationIssue, rendered: AdCandidate?) -> String? {
        if issue.path.isEmpty || issue.path.hasPrefix(BidRequestReader.rootPointer.description) { return nil }
        guard issue.path.hasPrefix("/") else { return rendered?.id }
        var tokens = issue.path.dropFirst().split(separator: "/", maxSplits: 6, omittingEmptySubsequences: false)[...]
        if tokens.starts(with: ["openrtb", "response"]) { tokens = tokens.dropFirst(2) }
        let parts = Array(tokens.prefix(4))
        guard parts.count == 4, parts[0] == "seatbid", parts[2] == "bid", let seat = Int(parts[1]), let bid = Int(parts[3]) else { return nil }
        return "\(seat).\(bid)"
    }

    /// The issues that concern bid `candidateID`: its own and the whole input's, not another bid's.
    public static func issues(_ issues: [ValidationIssue], about candidateID: String?, rendered: AdCandidate?) -> [ValidationIssue] {
        guard let candidateID else { return issues }
        return issues.filter { issue in
            guard let owner = Self.candidateID(of: issue, rendered: rendered) else { return true }
            return owner == candidateID
        }
    }

    /// The worst severity of each bid's own issues.
    public static func worstSeverities(_ issues: [ValidationIssue], rendered: AdCandidate?) -> [String: ValidationIssue.Severity] {
        var worst: [String: ValidationIssue.Severity] = [:]
        for issue in issues {
            guard let owner = candidateID(of: issue, rendered: rendered) else { continue }
            worst[owner] = max(worst[owner] ?? .info, issue.severity)
        }
        return worst
    }
}
