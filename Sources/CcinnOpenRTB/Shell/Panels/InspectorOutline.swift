import CcinnOpenRTBKit
import Foundation
import RTBKit

/// A tracker of the bid, as written in its markup.
struct InspectorTracker: Hashable, Sendable {
    var template: String
    /// The VAST ad it belongs to.
    var adIndex: Int?
    /// The VAST event it is for.
    var event: VASTEvent?
}

/// What the play on the device has fired, by tracker.
struct InspectorFirings: Equatable, Sendable {
    /// One request of the play.
    struct Firing: Equatable, Sendable {
        var kind: RequestOutcome.Kind
        var adIndex: Int?
        var event: VASTEvent?
    }

    /// The play it is of: `First play`, `Replay 1`, `Lost`.
    var play: String
    private var byTemplate: [String: [Firing]] = [:]

    init(play: String) {
        self.play = play
    }

    mutating func add(_ template: String, _ firing: Firing) {
        byTemplate[template, default: []].append(firing)
    }

    /// The same URL may be several trackers: those of another ad or another event did not fire with this one.
    func firings(of tracker: InspectorTracker) -> [Firing] {
        (byTemplate[tracker.template] ?? []).filter { firing in
            func agree<Value: Equatable>(_ first: Value?, _ second: Value?) -> Bool { first == nil || second == nil || first == second }
            return agree(firing.adIndex, tracker.adIndex) && agree(firing.event, tracker.event)
        }
    }
}

extension AdSession {
    /// What the play of `candidate` on the device has fired; `nil` while none is. The requests are the monitor's (the ones
    /// the timeline has no row for included, such as a verification script's), the events the timeline's.
    func inspectorFirings(of candidate: AdCandidate) -> InspectorFirings? {
        guard let play = timeline.currentPlay, play.candidateID == candidate.id else { return nil }
        var events: [UUID: AdLifecycleEvent] = [:]
        for row in timeline.entries where row.playID == play.id {
            guard let event = row.event else { continue }
            for request in row.requests { events[request.id] = event }
        }
        let source = AuctionReplays.sourceRoot(candidateID: candidate.id, replay: play.replay)
        var firings = InspectorFirings(play: play.title)
        for request in monitor.entries.reversed() {
            // Recorded in order: everything before is another play's.
            if request.startedAt < play.startedAt { break }
            guard request.source == source || request.source.hasPrefix(source + " ›") else { continue }
            firings.add(request.template, InspectorFirings.Firing(request, event: events[request.id]))
        }
        return firings
    }
}

private extension InspectorFirings.Firing {
    init(_ request: NetworkEntry, event: AdLifecycleEvent?) {
        kind = RequestOutcome(request).kind
        adIndex = event?.vastAdIndex
        // An impression fires under the player's first event: it is no tracker of that event.
        if case let .video(videoEvent, _)? = event, request.category == .event { self.event = videoEvent }
    }
}

/// Which rows of the outline are open. A row opens by itself when it matters (`InspectorNode.opensByItself`); what the user
/// opened or closed stays so for every bid: rows are named by their place in the outline, never by what is pasted.
struct InspectorExpansion: Equatable, Sendable {
    /// The user's choices, oldest first.
    private(set) var choices: [Choice] = []

    /// Its own: a `RawRepresentable`'s would compare the text it is stored as.
    static func == (first: InspectorExpansion, second: InspectorExpansion) -> Bool { first.choices == second.choices }

    struct Choice: Codable, Equatable, Sendable {
        var id: String
        var isOpen: Bool
    }

    /// More than an outline has that anyone opens by hand.
    static let capacity = 200

    func isOpen(_ node: InspectorNode) -> Bool {
        choices.last { $0.id == node.id }?.isOpen ?? node.opensByItself
    }

    mutating func set(_ node: InspectorNode, open isOpen: Bool) {
        guard node.children != nil else { return }
        choices.removeAll { $0.id == node.id }
        if isOpen != node.opensByItself { choices.append(Choice(id: node.id, isOpen: isOpen)) }
        if choices.count > Self.capacity { choices.removeFirst(choices.count - Self.capacity) }
    }

    mutating func toggle(_ node: InspectorNode) {
        set(node, open: !isOpen(node))
    }

    /// `node` and everything under it.
    mutating func setAll(_ nodes: [InspectorNode], open isOpen: Bool) {
        for node in nodes where node.children != nil {
            set(node, open: isOpen)
            setAll(node.children ?? [], open: isOpen)
        }
    }

    mutating func reset() { choices = [] }
}

extension InspectorExpansion: RawRepresentable {
    init?(rawValue: String) {
        guard let choices = try? JSONDecoder().decode([Choice].self, from: Data(rawValue.utf8)) else { return nil }
        self.choices = Array(choices.suffix(Self.capacity))
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(choices)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}

/// The outline as rows, top to bottom (pure).
enum InspectorOutline {
    /// What became of a row's trackers.
    struct Tally: Equatable, Sendable {
        var fired = 0
        var total = 0
        /// The most pressing outcome of what fired.
        var worst: RequestOutcome.Kind?
        /// Requests sent or recorded; more than `fired` when a tracker fired twice.
        var requests = 0

        static func + (first: Tally, second: Tally) -> Tally {
            Tally(fired: first.fired + second.fired, total: first.total + second.total, worst: [first.worst, second.worst].compactMap { $0 }.max(),
                  requests: first.requests + second.requests)
        }
    }

    struct Row: Identifiable, Equatable, Sendable {
        var node: InspectorNode
        var depth: Int
        /// `nil`: nothing under it.
        var isOpen: Bool?
        var tally: Tally

        var id: String { node.id }
    }

    static func rows(_ nodes: [InspectorNode], expansion: InspectorExpansion, firings: InspectorFirings?) -> [Row] {
        var rows: [Row] = []
        /// Every node once, shown or not: a closed row tells what is under it.
        func add(_ node: InspectorNode, depth: Int, isShown: Bool) -> Tally {
            let isOpen = node.children == nil ? nil : expansion.isOpen(node)
            let index = rows.count
            if isShown { rows.append(Row(node: node, depth: depth, isOpen: isOpen, tally: Tally())) }
            var tally = ownTally(of: node, firings)
            for child in node.children ?? [] { tally = tally + add(child, depth: depth + 1, isShown: isShown && isOpen == true) }
            if isShown { rows[index].tally = tally }
            return tally
        }
        for node in nodes { _ = add(node, depth: 0, isShown: true) }
        return rows
    }

    static func tally(of node: InspectorNode, _ firings: InspectorFirings?) -> Tally {
        (node.children ?? []).reduce(ownTally(of: node, firings)) { $0 + tally(of: $1, firings) }
    }

    private static func ownTally(of node: InspectorNode, _ firings: InspectorFirings?) -> Tally {
        guard let tracker = node.tracker else { return Tally() }
        let fired = firings?.firings(of: tracker) ?? []
        return Tally(fired: fired.isEmpty ? 0 : 1, total: 1, worst: fired.map(\.kind).max(), requests: fired.count)
    }

    /// The parent of `id` among `rows`.
    static func parent(of id: String, in rows: [Row]) -> Row? {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        return rows[..<index].last { $0.depth < rows[index].depth }
    }
}
