import CcinnOpenRTBKit
import Foundation
import RTBKit

/// The timeline as plain text, for the pasteboard (pure).
enum TimelineText {
    private static let indent = "          "

    static func timeline(_ sections: [TimelineSection], droppedRows: Int, current: ([NetworkEntry]) -> [NetworkEntry]) -> String {
        var parts: [String] = []
        if droppedRows > 0 { parts.append(dropped(droppedRows)) }
        parts += sections.map { section($0, current: current) }
        return parts.joined(separator: "\n\n") + "\n"
    }

    static func dropped(_ count: Int) -> String {
        "The \(count == 1 ? "oldest row is" : "\(count) oldest rows are") gone: the log keeps \(SessionTimeline.rowCapacity)."
    }

    static func droppedInPlay(_ count: Int) -> String {
        "The first \(count == 1 ? "row" : "\(count) rows") of this play \(count == 1 ? "is" : "are") gone."
    }

    static func section(_ section: TimelineSection, current: ([NetworkEntry]) -> [NetworkEntry]) -> String {
        var lines: [String] = []
        if let play = section.play {
            lines.append("\(play.title) · \(play.subtitle) · \(TimelineFormat.timeOfDay(play.startedAt))")
            if section.summary.expected > 0 { lines.append(summary(section.summary, hasEnded: play.endedAfter != nil)) }
        } else {
            lines.append("Before the first play")
        }
        if let dropped = section.play?.droppedRows, dropped > 0 { lines.append(droppedInPlay(dropped)) }
        lines += section.rows.map { row($0, podSize: section.podSize, requests: current($0.requests)) }
        for kind in ExpectedList.Group.allCases { lines += group(section.expected.title(of: kind), section.expected.items(kind)) }
        if section.expected.omitted > 0 { lines.append("… \(section.expected.omitted) more expected events are not listed") }
        return lines.joined(separator: "\n")
    }

    /// `5 of 9 expected events fired · 3 not yet · 1 held back`.
    static func summary(_ summary: ExpectedEvents.Summary, hasEnded: Bool) -> String {
        var parts = ["\(summary.fired) of \(summary.expected) expected events fired"]
        if summary.notYet > 0 { parts.append("\(summary.notYet) not yet") }
        if summary.blocked > 0 { parts.append("\(summary.blocked) " + (hasEnded ? "not reached" : "held back")) }
        return parts.joined(separator: " · ")
    }

    /// One row: `+0.18 s   rendered — first frame of the ad — billing: 1 recorded`, then each request.
    static func row(_ entry: LifecycleLogEntry, podSize: Int, requests: [NetworkEntry]) -> String {
        let time = entry.offset.map(TimelineFormat.offset) ?? TimelineFormat.timeOfDay(entry.time)
        if entry.isSeparator { return pad(time) + "-- \(entry.label) --" }
        let title = entry.event?.title(podSize: podSize) ?? entry.label
        let line = [title, entry.why, outcome(entry, requests: requests)].compactMap { $0 }.joined(separator: " — ")
        return ([pad(time) + line] + requests.map { indent + request($0) }).joined(separator: "\n")
    }

    static func request(_ entry: NetworkEntry) -> String {
        let macros = entry.unknownMacros.isEmpty ? "" : " [unknown: \(entry.unknownMacros.joined(separator: ", "))]"
        return "\(Theme.label(for: entry.category).lowercased()) · \(RequestOutcome(entry).text) · \(entry.url)\(macros)"
    }

    /// What a row produced, or why nothing.
    static func outcome(_ entry: LifecycleLogEntry, requests: [NetworkEntry]) -> String? {
        if let reason = entry.reason { return reason }
        guard case let .fired(count) = entry.outcome else { return nil }
        guard count > 0 else { return entry.event == nil ? nil : "sends nothing" }
        return TimelineFormat.produced(requests, count: count) + ": " + RequestTally(requests).text
    }

    private static func group(_ title: String, _ items: [ExpectedList.Item]) -> [String] {
        guard !items.isEmpty else { return [] }
        return ["\(title) (\(items.count))"] + items.map { item in
            let sends = item.event.requestCount > 0 ? " — would send \(TimelineFormat.requests(item.event.requestCount))" : ""
            return indent + item.title + " — " + item.text + sends
        }
    }

    private static func pad(_ text: String) -> String {
        text.padding(toLength: max(indent.count, text.count + 1), withPad: " ", startingAt: 0)
    }
}
