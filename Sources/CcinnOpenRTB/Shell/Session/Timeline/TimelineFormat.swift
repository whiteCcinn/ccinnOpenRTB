import CcinnOpenRTBKit
import Foundation
import RTBKit

/// What became of a request, in the timeline's words (pure).
struct RequestOutcome: Equatable, Sendable {
    /// Least to most pressing.
    enum Kind: Int, Comparable, CaseIterable, Sendable {
        /// Recorded only: what Simulated and Offline do.
        case recorded
        /// Opened on the device, or by the Mac's browser.
        case opened
        /// Content: the ad's documents and media, from the network or this Mac.
        case loaded
        case sent
        case pending
        /// Not sent though the session was in Real mode, or refused.
        case withheld
        case failed

        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }

        var word: String {
            switch self {
            case .recorded: "recorded"
            case .opened: "opened"
            case .loaded: "loaded"
            case .sent: "sent"
            case .pending: "in flight"
            case .withheld: "not sent"
            case .failed: "failed"
            }
        }
    }

    var kind: Kind
    var text: String

    init(_ entry: NetworkEntry) {
        switch entry.state {
        case .pending:
            (kind, text) = (.pending, "in flight")
        case let .completed(status):
            let took = entry.duration.map { " in " + Format.duration(seconds: $0) } ?? ""
            if status >= 400 {
                (kind, text) = (.failed, "HTTP \(status)" + took)
            } else if entry.delivery == .local {
                (kind, text) = (.loaded, "loaded on this Mac")
            } else {
                (kind, text) = (entry.category == .content ? .loaded : .sent, (status > 0 ? "HTTP \(status)" : "loaded") + took)
            }
        case let .failed(message):
            (kind, text) = (.failed, "failed: " + message)
        case .blocked:
            (kind, text) = entry.delivery == .offline ? (.recorded, "recorded, not sent (Offline)") : (.withheld, "blocked" + Self.noted(entry))
        case .simulated:
            (kind, text) = Self.recorded(entry)
        }
    }

    private static func recorded(_ entry: NetworkEntry) -> (Kind, String) {
        if entry.delivery == .browser { return (.opened, "opened in the Mac's browser") }
        if entry.category == .navigation { return (.opened, "not requested" + noted(entry)) }
        if entry.delivery == .offline { return (.recorded, "recorded, not sent (Offline)") }
        return entry.sessionMode == .real ? (.withheld, "not sent" + noted(entry)) : (.recorded, "recorded, not sent")
    }

    private static func noted(_ entry: NetworkEntry) -> String {
        guard var note = entry.note else { return "" }
        for opening in ["Not sent: ", "Not sent"] where note.hasPrefix(opening) {
            note.removeFirst(opening.count)
            break
        }
        return note.isEmpty ? "" : ": " + note
    }
}

/// How a row's or a play's requests went, counted.
struct RequestTally: Equatable, Sendable {
    private(set) var counts: [RequestOutcome.Kind: Int] = [:]
    /// Requests with a macro left in them.
    private(set) var unknownMacros = 0

    init(_ entries: [NetworkEntry] = []) {
        for entry in entries { add(entry) }
    }

    mutating func add(_ entry: NetworkEntry) {
        counts[RequestOutcome(entry).kind, default: 0] += 1
        if !entry.unknownMacros.isEmpty { unknownMacros += 1 }
    }

    var total: Int { counts.values.reduce(0, +) }

    /// The most pressing outcome.
    var worst: RequestOutcome.Kind? { counts.keys.max() }

    /// `2 sent · 1 failed`.
    var text: String {
        RequestOutcome.Kind.allCases.compactMap { kind in counts[kind].map { "\($0) \(kind.word)" } }.joined(separator: " · ")
    }

    var hasProblem: Bool { (worst ?? .recorded) >= .withheld || unknownMacros > 0 }
}

enum TimelineFormat {
    /// `+0.18 s`, `+1:02.5`.
    static func offset(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "+?" }
        let value = min(359_999, max(0, seconds))
        let locale = Locale(identifier: "en_US_POSIX")
        if value < 59.995 { return String(format: "+%.2f s", locale: locale, value) }
        let tenths = Int(value * 10)
        return String(format: "+%d:%02d.%d", locale: locale, tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    static func timeOfDay(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3)))
    }

    /// What was produced, by category: `billing`, `impression ×2, event`.
    static func produced(_ entries: [NetworkEntry], count: Int) -> String {
        var order: [TrackerCategory] = []
        var counts: [TrackerCategory: Int] = [:]
        for entry in entries {
            if counts[entry.category] == nil { order.append(entry.category) }
            counts[entry.category, default: 0] += 1
        }
        var parts = order.map { category in
            let name = Theme.label(for: category).lowercased()
            let count = counts[category] ?? 0
            return count > 1 ? "\(name) ×\(count)" : name
        }
        if count > entries.count { parts.append("\(count - entries.count) more") }
        return parts.joined(separator: ", ")
    }

    static func requests(_ count: Int) -> String {
        count == 1 ? "1 request" : "\(count) requests"
    }
}

extension AdLifecycleEvent {
    /// The label in a pod of `podSize` ads: a single ad needs no number.
    func title(podSize: Int) -> String {
        let firstAd = " · ad 1"
        guard podSize <= 1, label.hasSuffix(firstAd) else { return label }
        return String(label.dropLast(firstAd.count))
    }
}

extension ExpectedEvent {
    func title(podSize: Int) -> String {
        switch subject {
        case let .lifecycle(event):
            switch event {
            // One expected error stands for every code, one loss for every reason, one verification for every reason.
            case let .error(_, adIndex): "VAST error" + (podSize > 1 ? adIndex.map { " · ad \($0 &+ 1)" } ?? "" : "")
            case .loss: "loss"
            case let .verificationNotExecuted(adIndex, index, _):
                "VAST verificationNotExecuted · verification \(index &+ 1)" + (podSize > 1 ? " · ad \(adIndex &+ 1)" : "")
            default: event.title(podSize: podSize)
            }
        case let .unreported(name): name
        }
    }
}

extension AdSession {
    /// Where a row's requests are now; what it recorded once the monitor has forgotten them. While one is in flight, reading
    /// this observes the monitor.
    func current(_ requests: [NetworkEntry]) -> [NetworkEntry] {
        let live = requests.map { monitor.entry(id: $0.id) ?? $0 }
        if live.contains(where: { $0.state == .pending }) { _ = monitor.entries.count }
        return live
    }
}
