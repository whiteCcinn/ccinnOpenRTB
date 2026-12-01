import CcinnOpenRTBKit
import Foundation
import RTBKit

/// Which rows of the timeline are shown.
struct TimelineFilter: Equatable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        /// Rows that produced trackers.
        case trackers = "Trackers"
        /// Rows that fired nothing they should have, or whose requests failed or kept a macro.
        case problems = "Problems"

        var id: String { rawValue }
    }

    var kind: Kind = .all
    var search = ""

    private var needle: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var isActive: Bool { kind != .all || !needle.isEmpty }

    /// - Parameter requests: the row's requests as they are now.
    func shows(_ entry: LifecycleLogEntry, requests: [NetworkEntry]) -> Bool {
        switch kind {
        case .all: break
        case .trackers: guard requests.contains(where: \.category.isTracker) else { return false }
        case .problems: guard Self.isProblem(entry, requests: requests) else { return false }
        }
        guard !needle.isEmpty else { return true }
        let texts = [entry.label, entry.why ?? "", entry.reason ?? "", entry.origin]
        return texts.contains(where: matches) || requests.contains { matches($0.url) || matches($0.template) || matches($0.source) }
    }

    /// Expected events are what has not happened: no problem, and no tracker yet.
    func shows(_ expected: ExpectedEvent, title: String) -> Bool {
        guard kind != .problems else { return false }
        if kind == .trackers, expected.requestCount == 0 { return false }
        guard !needle.isEmpty else { return true }
        return matches(title) || expected.requests.contains { matches($0.template) || matches($0.source) }
    }

    static func isProblem(_ entry: LifecycleLogEntry, requests: [NetworkEntry]) -> Bool {
        switch entry.outcome {
        case .alreadyFired, .contradictsOutcome, .ignored, .notRendered, .waiting: return true
        case .note, .fired: break
        }
        if case .error? = entry.event { return true }
        return RequestTally(requests).hasProblem
    }

    private func matches(_ text: String) -> Bool {
        text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

extension LifecycleLogEntry {
    /// Why it fired nothing, when it did not.
    var reason: String? {
        switch outcome {
        case let .ignored(reason), let .notRendered(reason), let .waiting(reason): reason
        case .alreadyFired: "already fired in this play"
        case .contradictsOutcome: "contradicts the auction's outcome (win or loss)"
        case .fired, .note: nil
        }
    }
}

/// One play's part of the timeline, as it is shown.
struct TimelineSection: Identifiable, Equatable, Sendable {
    /// The play; `nil`: rows before any.
    var play: TimelinePlay?
    var rows: [LifecycleLogEntry]
    /// Empty for a play that is closed.
    var expected: ExpectedList
    /// How far the whole play got and what it produced, whatever is filtered.
    var summary: ExpectedEvents.Summary
    var requests: [NetworkEntry]

    var id: Int { play?.id ?? 0 }
    var podSize: Int { play?.catalogue?.adCount ?? 0 }
}

/// A play's events that have not fired, by why.
struct ExpectedList: Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        var event: ExpectedEvent
        var title: String
        var state: ExpectedEvents.State

        var id: ExpectedEvent.Subject { event.subject }

        /// When it will happen, or why not.
        var text: String {
            switch state {
            case .fired: "fired"
            case let .notYet(text), let .notApplicable(text), let .blocked(text): text
            }
        }

        var isHeldBack: Bool {
            if case .blocked = state { return true }
            return false
        }
    }

    enum Group: String, Hashable, CaseIterable, Sendable {
        case notYet, onlyIf, notApplicable
    }

    /// They happen by themselves, later.
    var notYet: [Item] = []
    /// They need the user, or something that only happens in some plays.
    var onlyIf: [Item] = []
    var notApplicable: [Item] = []
    /// Events the catalogue does not list (`ExpectedEvents.Catalogue.omitted`).
    var omitted = 0

    /// The play is over: what has not happened will not.
    var hasEnded = false

    var isEmpty: Bool { notYet.isEmpty && onlyIf.isEmpty && notApplicable.isEmpty }

    init() {}

    func items(_ group: Group) -> [Item] {
        switch group {
        case .notYet: notYet
        case .onlyIf: onlyIf
        case .notApplicable: notApplicable
        }
    }

    func title(of group: Group) -> String {
        switch group {
        case .notYet: hasEnded ? "Not reached" : "Not yet"
        case .onlyIf: "If the user acts, or it fails"
        case .notApplicable: "Not applicable"
        }
    }

    func help(for group: Group) -> String {
        switch group {
        case .notYet: hasEnded ? "Events the play ended before" : "Events that happen by themselves as the ad is shown, and when"
        case .onlyIf: "Events that need the user, or something that only happens in some plays"
        case .notApplicable: "Events this ad does not produce here, and why"
        }
    }

    init(_ catalogue: ExpectedEvents.Catalogue, progress: ExpectedEvents.Progress, filter: TimelineFilter = TimelineFilter()) {
        omitted = filter.isActive ? 0 : catalogue.omitted
        hasEnded = progress.hasEnded
        for event in catalogue.events {
            let title = event.title(podSize: catalogue.adCount)
            guard filter.shows(event, title: title) else { continue }
            let item = Item(event: event, title: title, state: ExpectedEvents.state(of: event, in: progress))
            switch item.state {
            case .fired: break
            case .notApplicable: notApplicable.append(item)
            case .notYet, .blocked:
                if event.trigger == .automatic { notYet.append(item) } else { onlyIf.append(item) }
            }
        }
    }
}

extension AdSession {
    /// The timeline as `filter` shows it, oldest play first. Plays with nothing to show are left out.
    /// - Parameter opens: which plays show what they have not fired (the others only their summary).
    func timelineSections(_ filter: TimelineFilter = TimelineFilter(), opens: (TimelinePlay) -> Bool = { _ in true }) -> [TimelineSection] {
        var rows: [Int?: [LifecycleLogEntry]] = [:]
        var requests: [Int?: [NetworkEntry]] = [:]
        for entry in timeline.entries {
            requests[entry.playID, default: []] += entry.requests
            guard filter.shows(entry, requests: filter.isActive ? current(entry.requests) : entry.requests) else { continue }
            rows[entry.playID, default: []].append(entry)
        }
        var sections: [TimelineSection] = []
        if let before = rows[nil] {
            sections.append(TimelineSection(play: nil, rows: before, expected: ExpectedList(), summary: ExpectedEvents.Summary(), requests: []))
        }
        for play in timeline.plays {
            let shown = rows[play.id] ?? []
            let progress = timelineProgress(of: play)
            var expected = ExpectedList()
            if let catalogue = play.catalogue, opens(play) { expected = ExpectedList(catalogue, progress: progress, filter: filter) }
            if filter.isActive, shown.isEmpty, expected.isEmpty { continue }
            let summary = play.endedSummary ?? play.catalogue.map { ExpectedEvents.summary(of: $0.events, in: progress) } ?? ExpectedEvents.Summary()
            sections.append(TimelineSection(play: play, rows: shown, expected: expected, summary: summary, requests: requests[play.id] ?? []))
        }
        return sections
    }
}
