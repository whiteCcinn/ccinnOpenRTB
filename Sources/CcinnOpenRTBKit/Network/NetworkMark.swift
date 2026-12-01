import Foundation

/// A boundary in the session's log: a play starts (Render, Reset, Lose) or the network mode changes. The Network list
/// shows it as a separator, and a play's mark is what "since Render" and "This render" count from. Marks are no requests:
/// exports and totals never see them.
public struct NetworkMark: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case render, reset, loss, mode

        /// What happens after the mark belongs to a new play.
        public var startsPlay: Bool { self != .mode }
    }

    public var id: Int
    public var kind: Kind
    public var label: String
    public var date: Date
    /// The last request recorded before the mark (0: none); later requests come after it.
    public var sequence: Int

    public init(id: Int, kind: Kind, label: String, date: Date, sequence: Int) {
        self.id = id
        self.kind = kind
        self.label = label
        self.date = date
        self.sequence = sequence
    }
}

/// The monitor's marks, oldest first and bounded.
struct NetworkMarkLog: Sendable {
    static let capacity = 1_000

    private(set) var marks: [NetworkMark] = []
    private var nextID = 1

    /// The mark of the current play.
    var currentPlay: NetworkMark? { marks.last { $0.kind.startsPlay } }

    /// Adds a mark after request `sequence`. One of the same kind with no request in between is replaced: nothing
    /// happened in its section.
    mutating func append(_ kind: NetworkMark.Kind, label: String, date: Date, after sequence: Int) {
        marks.removeAll { $0.kind == kind && $0.sequence == sequence }
        marks.append(NetworkMark(id: nextID, kind: kind, label: label, date: date, sequence: sequence))
        nextID &+= 1
        trim()
    }

    /// Drops the marks whose section has no request left once every request before `oldest` is gone.
    mutating func prune(before oldest: Int) {
        let current = currentPlay?.id
        var kept: [NetworkMark] = []
        for (index, mark) in marks.enumerated() {
            let next = index + 1 < marks.count ? marks[index + 1] : nil
            if mark.id == current || next.map({ $0.sequence >= oldest }) ?? true { kept.append(mark) }
        }
        marks = kept
    }

    /// The log was emptied and its sequence restarts: the play goes on, so its mark stays, before every request to come.
    mutating func clear() {
        marks = currentPlay.map { play in
            var mark = play
            mark.sequence = 0
            return [mark]
        } ?? []
    }

    private mutating func trim() {
        guard marks.count > Self.capacity else { return }
        let current = currentPlay?.id
        if let index = marks.firstIndex(where: { $0.id != current }) { marks.remove(at: index) }
    }
}
