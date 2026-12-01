import Foundation

/// "Would an exchange keep this bid?" — as far as the pasted request and the bid tell, with the reasons. An exchange has
/// rules of its own (creative review, its own lists) that neither says.
public struct BidVerdict: Sendable, Hashable {
    /// One reason, and the issue that has the details.
    public struct Reason: Sendable, Hashable, Identifiable {
        public var title: String
        /// OpenRTB 3.0 "Loss Reason Codes"; `nil` when none of them says it.
        public var lossReason: Int?
        public var issue: ValidationIssue

        public var id: String { issue.id }
    }

    public static let question = "Would an exchange keep this bid?"

    /// Why an exchange would drop it.
    public var reasons: [Reason]
    /// What is worth a look.
    public var notes: [Reason]
    /// The limits of a video or audio ad are checked once its VAST is resolved (the ad was rendered).
    public var awaitsVAST: Bool
    private let bid: String

    /// `nil` without a request: there is nothing to compare with.
    ///
    /// - Parameters:
    ///   - issues: the input's and the last render's.
    ///   - rendered: the bid that render was of.
    ///   - isVASTChecked: the render resolved this bid's VAST.
    public init?(candidate: AdCandidate, issues: [ValidationIssue], parsed: ParsedInput, rendered: AdCandidate? = nil, isVASTChecked: Bool) {
        guard parsed.request != nil else { return nil }
        let own = IssueScope.issues(issues, about: candidate.id, rendered: rendered ?? candidate).filter { Self.isAbout($0, seatOf: candidate) }
        reasons = own.compactMap(Self.reason)
        notes = own.compactMap(Self.note)
        if case .vast = candidate.markup { awaitsVAST = !isVASTChecked } else { awaitsVAST = false }
        bid = Self.describe(candidate)
    }

    // MARK: Words

    /// "No: 2 reasons", "Not ruled out so far", "Nothing in the request rules it out".
    public var answer: String {
        if !reasons.isEmpty { return "No: \(reasons.count) reason" + (reasons.count == 1 ? "" : "s") }
        let nothing = awaitsVAST ? "Not ruled out so far" : "Nothing in the request rules it out"
        return notes.isEmpty ? nothing : nothing + "; \(notes.count) to look at"
    }

    /// The whole, to paste into a ticket or a chat.
    public var text: String {
        var lines = [Self.question, bid, answer + "."]
        for (index, reason) in reasons.enumerated() { lines.append("\(index + 1). " + Self.line(reason)) }
        if !notes.isEmpty {
            lines.append("Worth a look:")
            lines += notes.map { "- " + Self.line($0) }
        }
        if awaitsVAST { lines.append("The VAST is not resolved yet: its duration, media and version are checked when the ad is rendered.") }
        lines.append("Compared with the pasted bid request only; an exchange has rules of its own.")
        return lines.joined(separator: "\n")
    }

    private static func line(_ reason: Reason) -> String {
        let loss = reason.lossReason.map { ", loss reason \($0) \(OpenRTBCodes.lossReasonName($0))" } ?? ""
        return "\(reason.title) — \(reason.issue.message) [\(reason.issue.code)\(reason.issue.path.isEmpty ? "" : " at \(reason.issue.path)")\(loss)]"
    }

    private static func describe(_ candidate: AdCandidate) -> String {
        let price = "\(MacroEncoding.decimal(candidate.price) ?? "0") \(candidate.currency)"
        let parts = [candidate.bidID.isEmpty ? nil : "Bid \(candidate.bidID)", candidate.seat.map { "seat \($0)" }, candidate.impID.map { "impid \($0)" }, price,
                     candidate.format.rawValue, candidate.creativeID.map { "crid \($0)" }]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Reasons

    /// `/seatbid/1/…` is about the bids of that seat.
    private static func isAbout(_ issue: ValidationIssue, seatOf candidate: AdCandidate) -> Bool {
        let tokens = issue.path.split(separator: "/", maxSplits: 5).map(String.init)
        guard let index = tokens.firstIndex(of: "seatbid"), index <= 2, tokens.indices.contains(index + 1) else { return true }
        return candidate.id.split(separator: ".").first.map(String.init) == tokens[index + 1]
    }

    private static func reason(_ issue: ValidationIssue) -> Reason? {
        if let rule = RequestRule(issue: issue) {
            return issue.severity >= .warning ? Reason(title: rule.title, lossReason: rule.lossReason, issue: issue) : nil
        }
        if issue.code == "openrtb.bid.price.nonpositive" { return Reason(title: "No price", lossReason: nil, issue: issue) }
        guard issue.severity == .error, invalidResponse.contains(where: issue.code.hasPrefix) else { return nil }
        switch issue.code {
        case "openrtb.bid.price.missing": return Reason(title: "No price", lossReason: 9, issue: issue)
        case "openrtb.bid.markup.missing", "adcom.ad.media.missing": return Reason(title: "No markup", lossReason: 7, issue: issue)
        default: return Reason(title: "Invalid response", lossReason: 3, issue: issue)
        }
    }

    private static func note(_ issue: ValidationIssue) -> Reason? {
        guard let rule = RequestRule(issue: issue), issue.severity == .info else { return nil }
        return Reason(title: rule.title, lossReason: nil, issue: issue)
    }

    private static let invalidResponse = ["openrtb.", "openrtb3.", "adcom."]
}
