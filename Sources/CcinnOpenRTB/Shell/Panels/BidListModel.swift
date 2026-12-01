import Foundation
import RTBKit

/// What the bid list shows (pure): the bids under the impressions they are for, everything in response order. It ranks
/// nothing: which bid wins is the exchange's business, and the user picks the one to render.
struct BidListModel: Equatable {
    struct Row: Equatable, Identifiable {
        let id: String
        /// "1.50 EUR"; `nil` for markup pasted without a bid.
        let price: String?
        /// "Banner 320×50".
        let format: String
        let seat: String?
        let bidID: String
        let dealID: String?
        /// The worst of the bid's own issues.
        let severity: ValidationIssue.Severity?
        /// What the user had its markup read as.
        let reading: ApparentMarkup?

        var accessibilityLabel: String {
            var parts = [price ?? "No price", format]
            if let seat { parts.append("seat \(seat)") }
            if let dealID { parts.append("deal \(dealID)") }
            if let reading { parts.append("read as \(reading.title)") }
            if let severity { parts.append("\(severity.rawValue)s") }
            parts.append(price == nil ? bidID : "bid \(bidID)")
            return parts.joined(separator: ", ")
        }
    }

    struct Group: Equatable, Identifiable {
        /// The impression's id; empty when the bids name none.
        let impID: String
        var rows: [Row]

        var id: String { impID }
        var title: String { impID.isEmpty ? "No impression" : "Impression \(impID)" }
    }

    let groups: [Group]

    init(_ input: ParsedInput, issues: [ValidationIssue], rendered: AdCandidate?, choices: InputChoices) {
        let severities = IssueScope.worstSeverities(issues, rendered: rendered)
        let isBid = if case .bidResponse = input.kind { true } else { false }
        var groups: [Group] = []
        var indices: [String: Int] = [:]
        for candidate in input.candidates {
            let row = Self.row(candidate, isBid: isBid, severity: severities[candidate.id], choices: choices)
            let impID = candidate.impID ?? ""
            if let index = indices[impID] {
                groups[index].rows.append(row)
            } else {
                indices[impID] = groups.count
                groups.append(Group(impID: impID, rows: [row]))
            }
        }
        self.groups = groups
    }

    var count: Int { groups.reduce(0) { $0 + $1.rows.count } }

    func row(_ id: String?) -> Row? {
        guard let id else { return nil }
        for group in groups { if let row = group.rows.first(where: { $0.id == id }) { return row } }
        return nil
    }

    private static func row(_ original: AdCandidate, isBid: Bool, severity: ValidationIssue.Severity?, choices: InputChoices) -> Row {
        let candidate = choices.applied(to: original)
        var format = InputSummary.formatTitle(candidate.format)
        if let size = candidate.size { format += " \(size.width)×\(size.height)" }
        return Row(id: candidate.id, price: isBid ? "\(InputSummary.price(candidate.price)) \(candidate.currency)" : nil, format: format,
                   seat: nonBlank(candidate.seat), bidID: isBid ? nonBlank(candidate.bidID) ?? candidate.id : "pasted without a bid",
                   dealID: nonBlank(candidate.dealID), severity: severity, reading: choices.readings[candidate.id])
    }

    private static func nonBlank(_ text: String?) -> String? {
        text.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }
}

extension BidListModel {
    static let rowHeight: CGFloat = 24
    static let headerHeight: CGFloat = 28
    static let maximumHeight: CGFloat = 178

    /// The list's height: all of it when short, else enough to see that it scrolls.
    var listHeight: CGFloat {
        min(Self.maximumHeight, CGFloat(count) * Self.rowHeight + CGFloat(groups.count) * Self.headerHeight + 4)
    }
}
