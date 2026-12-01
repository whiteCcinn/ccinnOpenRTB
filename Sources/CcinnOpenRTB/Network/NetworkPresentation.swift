import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// What the Network window shows about a request and the session, as plain values the views draw (and tests check).
enum NetworkPresentation {
    /// The category cell. Content (VAST tags and wrappers, media, images, markup) is fetched to render the ad in every
    /// mode; it is no tracker, so it has a colour and an icon of its own (`Theme`) and its tooltip says so.
    struct CategoryLabel: Equatable {
        var text: String
        var systemImage: String
        var help: String
    }

    static func categoryBadge(for entry: NetworkEntry) -> CategoryLabel {
        CategoryLabel(text: Theme.label(for: entry.category), systemImage: Theme.icon(for: entry.category), help: help(for: entry.category))
    }

    static func help(for category: TrackerCategory) -> String {
        if category == .content {
            return "Content: fetched to render the ad in Simulated and Real mode, recorded and not sent when Offline (not a tracker)"
        }
        if category.isTracker { return "Tracker: sent only in Real mode" }
        if category == .bidRequest { return "Bid request: sent from the Client tab or the Prebid page in Simulated and Real mode, recorded and not sent when Offline" }
        if category == .userSync {
            return "User sync: a cookie-sync run from the Sync tab, with the in-app cookie jar; sent in Simulated and Real mode, recorded and not sent when Offline"
        }
        return Theme.label(for: category)
    }

    /// The session's network state, for the window's subtitle and status bar.
    struct Session: Equatable {
        var title: String
        var subtitle: String
        var systemImage: String
        var delivery: NetworkDelivery
    }

    static func session(mode: TrackingMode, offline: Bool) -> Session {
        if offline {
            return Session(title: "Offline", subtitle: "Offline — trackers and remote content are recorded, not sent", systemImage: Theme.icon(for: .offline),
                           delivery: .offline)
        }
        return switch mode {
        case .real: Session(title: "Real", subtitle: "Real mode — trackers are sent", systemImage: "antenna.radiowaves.left.and.right", delivery: .network)
        case .simulated: Session(title: "Simulated", subtitle: "Simulated mode — trackers are recorded, not sent", systemImage: "circle.dashed",
                                 delivery: .simulated)
        }
    }

    // MARK: Time

    static func elapsed(_ elapsed: NetworkElapsed) -> String { Format.elapsed(elapsed.sincePlay ?? elapsed.sinceFirst) }

    /// The exact times, for the tooltip and the details.
    static func exactElapsed(_ elapsed: NetworkElapsed) -> String {
        let first = "\(Format.offset(elapsed.sinceFirst)) ms since the first request"
        guard let since = elapsed.sincePlay, let play = elapsed.play else { return first }
        return "\(Format.offset(since)) ms since \(name(of: play)) · \(first)"
    }

    static func name(of play: NetworkMark.Kind) -> String {
        switch play {
        case .render: "Render"
        case .reset: "Reset"
        case .loss: "Lose"
        case .mode: "the mode change"
        }
    }

    static func systemImage(of mark: NetworkMark.Kind) -> String {
        switch mark {
        case .render: "play.fill"
        case .reset: "arrow.counterclockwise"
        case .loss: "xmark.circle"
        case .mode: "switch.2"
        }
    }

    // MARK: Summary

    enum Tone: Equatable, Sendable {
        case quiet, sent, problem, warning

        var color: Color {
            switch self {
            case .quiet: .secondary
            case .sent: Theme.color(for: .network)
            case .problem: Theme.problem
            case .warning: Theme.warning
            }
        }
    }

    struct SummaryPart: Equatable, Sendable, Identifiable {
        var text: String
        var tone: Tone
        var id: String { text }
    }

    /// "23 sent · 2 failed · 1 unknown macro", most telling first; what nobody asks about (served on this Mac) stays in
    /// `summaryHelp`.
    static func summary(_ summary: NetworkSummary) -> [SummaryPart] {
        guard summary.total > 0 else { return [SummaryPart(text: "No requests", tone: .quiet)] }
        var parts: [SummaryPart] = []
        func add(_ count: Int, _ text: String, _ tone: Tone) {
            if count > 0 { parts.append(SummaryPart(text: "\(count.formatted()) \(text)", tone: tone)) }
        }
        let deliveries = summary.deliveries
        add(deliveries[.network] ?? 0, "sent", .quiet)
        add(deliveries[.simulated] ?? 0, "simulated", .quiet)
        add(deliveries[.renderer] ?? 0, "by the renderer", .quiet)
        add(deliveries[.blocked] ?? 0, "blocked", .quiet)
        add(deliveries[.offline] ?? 0, "offline", .quiet)
        if parts.isEmpty { add(summary.total, summary.total == 1 ? "request" : "requests", .quiet) }
        add(summary.pending, "in flight", .quiet)
        add(summary.failed, "failed", .problem)
        add(summary.notSent, "not sent", .problem)
        add(summary.endedOnRedirect, summary.endedOnRedirect == 1 ? "ended on a redirect" : "ended on redirects", .warning)
        add(summary.unknownMacros, summary.unknownMacros == 1 ? "unknown macro" : "unknown macros", .warning)
        return parts
    }

    /// Every delivery, in the words of the Mode column.
    static func summaryHelp(_ summary: NetworkSummary) -> String {
        let deliveries = NetworkDelivery.allCases.compactMap { delivery in
            summary.deliveries[delivery].map { "\($0.formatted()) \(delivery.label.lowercased())" }
        }
        let total = "\(summary.total.formatted()) request\(summary.total == 1 ? "" : "s")"
        return deliveries.isEmpty ? total : total + ": " + deliveries.joined(separator: ", ")
    }

    // MARK: Rows

    /// What a row says about its findings.
    static func findings(_ row: NetworkRequestRow) -> String? {
        var lines: [String] = []
        if let message = NetworkCells.failureMessage(row.entry), !row.entry.isPlayerCancelled { lines.append(message) }
        if row.findings.contains(.failed), let status = row.entry.status {
            lines.append("HTTP \(status) \(HTTPHeaders.reasonPhrase(status))".trimmingCharacters(in: .whitespaces))
        }
        if row.findings.contains(.notSent) { lines.append("Not sent in Real mode" + (row.entry.note.map { ": \($0)" } ?? "")) }
        if row.findings.contains(.endedOnRedirect) { lines.append("Ended on a redirect that was not followed") }
        if row.findings.contains(.unknownMacros) { lines.append("Unknown macros: \(row.entry.unknownMacros.joined(separator: ", "))") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// "14 requests · 8.2 MB".
    static func media(_ group: NetworkMediaGroup) -> String {
        let count = group.matching < group.count && group.matching > 0 ? "\(group.matching.formatted()) of \(group.count.formatted())" : group.count.formatted()
        return "\(count) request\(group.count == 1 ? "" : "s") · \(Format.bytes(group.bytes))"
    }

    /// The state the Status column shows: a folded media file's is the least good of what it folds.
    static func state(of row: NetworkRequestRow) -> NetworkEntryState {
        guard let media = row.media, !row.isExpanded else { return row.entry.state }
        // The player has reported nothing yet: its requests say more.
        return media.worst
    }

    /// Copy as curl for an entry; `nil` when the request had a body the monitor did not keep (over its 512 KiB preview
    /// limit): a command without it would not repeat the request.
    static func curl(for entry: NetworkEntry, body: Data?) -> String? {
        if let bytes = entry.requestBodyBytes, bytes > 0, body == nil { return nil }
        return CurlCommand.make(for: entry, body: body)
    }

    /// Whether the headers shown are the ones that went over the wire: reported by the transport ("as sent"), the ones a
    /// request is being or was set up with when the wire never reported (a failed connection; the media entry, whose
    /// requests are its children), or the ones a request never sent would have had.
    static func requestHeadersTitle(for entry: NetworkEntry) -> String {
        if entry.requestHeadersAsSent { return "Request Headers (as sent)" }
        guard entry.delivery == .network else { return "Request Headers (not sent)" }
        return entry.state == .pending ? "Request Headers (to be sent)" : "Request Headers (planned)"
    }
}

/// The category cell.
struct RequestCategoryBadge: View {
    let entry: NetworkEntry

    var body: some View {
        CategoryBadge(category: entry.category)
            .help(NetworkPresentation.help(for: entry.category))
    }
}
