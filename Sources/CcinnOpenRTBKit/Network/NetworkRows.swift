import Foundation
import RTBKit

/// One row of the Network list: a request (a media file with the requests it folds), or the marks between two requests.
public struct NetworkRow: Sendable, Hashable, Identifiable {
    public enum ID: Sendable, Hashable {
        case request(UUID)
        case marks(Int)
    }

    public enum Content: Sendable, Hashable {
        case request(NetworkRequestRow)
        case marks([NetworkMark])
    }

    public var id: ID
    public var content: Content

    public var request: NetworkRequestRow? {
        if case let .request(row) = content { return row }
        return nil
    }

    public var marks: [NetworkMark]? {
        if case let .marks(marks) = content { return marks }
        return nil
    }

    static func request(_ row: NetworkRequestRow) -> NetworkRow { NetworkRow(id: .request(row.entry.id), content: .request(row)) }

    static func marks(_ marks: [NetworkMark]) -> NetworkRow { NetworkRow(id: .marks(marks.first?.id ?? 0), content: .marks(marks)) }
}

/// A request in the list.
public struct NetworkRequestRow: Sendable, Hashable {
    public var entry: NetworkEntry
    public var findings: NetworkFindings
    /// Seconds since the play's mark (its Render, Reset or Lose); `nil` before the first one.
    public var sincePlay: TimeInterval?
    /// The requests a media file folds; `nil` for any other request.
    public var media: NetworkMediaGroup?
    public var isExpanded: Bool
    /// Folded under a media file.
    public var isPart: Bool
    /// Shown only because requests it folds match the filter.
    public var isContext: Bool
}

/// The requests one media file made: byte ranges, or an HLS stream's playlists, keys and segments.
public struct NetworkMediaGroup: Sendable, Hashable {
    public var count = 0
    /// The ones that match the filter.
    public var matching = 0
    /// The bytes of every answer.
    public var bytes = 0
    /// The least good outcome of the file and its requests.
    public var worst: NetworkEntryState = .pending
    public var problems = 0
    private var rank = -1

    public init() {}

    mutating func include(_ entry: NetworkEntry, findings: NetworkFindings, isFile: Bool) {
        if !isFile {
            count += 1
            let (sum, overflow) = bytes.addingReportingOverflow(entry.responseBytes ?? 0)
            bytes = overflow ? .max : sum
        }
        if !findings.isEmpty { problems += 1 }
        let rank = Self.rank(of: entry, findings: findings, isFile: isFile)
        guard rank > self.rank else { return }
        self.rank = rank
        worst = entry.state
    }

    private static func rank(of entry: NetworkEntry, findings: NetworkFindings, isFile: Bool) -> Int {
        switch entry.state {
        case .failed: entry.isPlayerCancelled ? 0 : 7
        case let .completed(status) where status >= 500: 6
        case let .completed(status) where status >= 400: 5
        case .blocked: 4
        case .completed where findings.contains(.endedOnRedirect): 3
        // A followed redirect and the player's own report on the file say less than an answer.
        case let .completed(status): (200..<300).contains(status) && !isFile ? 2 : 1
        case .pending, .simulated: 0
        }
    }
}

/// What the list shows of a log.
public struct NetworkLogQuery: Sendable, Hashable {
    public var filter: NetworkFilter
    /// Only the ad of the current play: not the requests before its Render, nor those of other features.
    public var thisRenderOnly: Bool
    /// Media files the user folded or unfolded (the others are folded).
    public var expansion: [UUID: Bool]

    public init(filter: NetworkFilter = NetworkFilter(), thisRenderOnly: Bool = false, expansion: [UUID: Bool] = [:]) {
        self.filter = filter
        self.thisRenderOnly = thisRenderOnly
        self.expansion = expansion
    }
}

/// A log as the list shows it. Built in time linear in the number of requests.
public struct NetworkLogSnapshot: Sendable {
    /// The flat list: marks, requests, and media files with the requests they fold.
    public var rows: [NetworkRow] = []
    /// Every request that matches, in sequence order (the tree and the waterfall).
    public var visible: [NetworkEntry] = []
    /// The requests in scope (all of them, or the current play's), and what became of them.
    public var summary = NetworkSummary()
    /// Requests per category when the category filter is left out (the chips).
    public var categoryCounts: [TrackerCategory: Int] = [:]
    /// Requests with a finding when the problem filter is left out.
    public var problemCount = 0
    /// The current play.
    public var play: NetworkMark?

    public init() {}

    /// `entries` in sequence order, `marks` oldest first (as the monitor publishes them). `filter.failuresOnly` keeps every
    /// request with a finding.
    public static func make(entries: [NetworkEntry], marks: [NetworkMark], query: NetworkLogQuery) -> NetworkLogSnapshot {
        var builder = NetworkLogBuilder(entries: entries, marks: marks, query: query)
        return builder.build()
    }
}

/// What the relationships of a log say about each request, by index.
private struct NetworkChains {
    /// The index of the media file a request belongs to (its own for the file).
    var media: [Int?]
    /// The sequence of the request's root: a chain belongs to the play it started in.
    var rootSequence: [Int]
    var findings: [NetworkFindings]

    init(_ entries: [NetworkEntry]) {
        media = Array(repeating: nil, count: entries.count)
        rootSequence = Array(repeating: 0, count: entries.count)
        findings = Array(repeating: [], count: entries.count)
        var indexByID: [UUID: Int] = [:]
        indexByID.reserveCapacity(entries.count)
        var lastHop: [Int: Int] = [:]
        for (index, entry) in entries.enumerated() {
            // Only an earlier request is a parent, so a cycle cannot form.
            let parent = entry.parentID.flatMap { indexByID[$0] }
            rootSequence[index] = parent.map { rootSequence[$0] } ?? entry.sequence
            media[index] = entry.isMedia ? index : parent.flatMap { media[$0] }
            if entry.isRedirectHop, let parent { lastHop[parent] = index }
            indexByID[entry.id] = index
        }
        for (index, entry) in entries.enumerated() {
            findings[index] = entry.findings
            guard entry.isRedirectAnswer else { continue }
            let root = entry.isRedirectHop ? entry.parentID.flatMap { indexByID[$0] } ?? index : index
            if lastHop[root] ?? index == index { findings[index].insert(.endedOnRedirect) }
        }
    }
}

private struct NetworkLogBuilder {
    private let entries: [NetworkEntry]
    private let marks: [NetworkMark]
    private let query: NetworkLogQuery
    private let chains: NetworkChains
    private let play: NetworkMark?
    private let searching: Bool
    /// Whether each request is in scope and matches.
    private var matches: [Bool]
    private var groups: [Int: NetworkMediaGroup] = [:]
    /// The matching requests of each media file.
    private var parts: [Int: [Int]] = [:]
    private var snapshot = NetworkLogSnapshot()

    init(entries: [NetworkEntry], marks: [NetworkMark], query: NetworkLogQuery) {
        self.entries = entries
        self.marks = marks
        self.query = query
        chains = NetworkChains(entries)
        play = marks.last { $0.kind.startsPlay }
        searching = query.filter.text.contains { !$0.isWhitespace }
        matches = Array(repeating: false, count: entries.count)
    }

    mutating func build() -> NetworkLogSnapshot {
        snapshot.play = play
        match()
        buildRows()
        return snapshot
    }

    private func isInScope(_ index: Int) -> Bool {
        guard query.thisRenderOnly else { return true }
        guard entries[index].feature == .ad else { return false }
        return play.map { chains.rootSequence[index] > $0.sequence } ?? true
    }

    private mutating func match() {
        var others = query.filter
        others.categories = []
        others.failuresOnly = false
        let matchesOthers = others.predicate()
        for (index, entry) in entries.enumerated() where isInScope(index) {
            let findings = chains.findings[index]
            snapshot.summary.add(entry, findings: findings)
            // The totals of a media file are the file's, whatever the filter hides.
            if let media = chains.media[index] {
                groups[media, default: NetworkMediaGroup()].include(entry, findings: findings, isFile: media == index)
            }
            guard matchesOthers(entry) else { continue }
            let inCategory = query.filter.categories.isEmpty || query.filter.categories.contains(entry.category)
            if inCategory, !findings.isEmpty { snapshot.problemCount += 1 }
            guard !findings.isEmpty || !query.filter.failuresOnly else { continue }
            snapshot.categoryCounts[entry.category, default: 0] += 1
            guard inCategory else { continue }
            matches[index] = true
            snapshot.visible.append(entry)
            if let media = chains.media[index], media != index {
                parts[media, default: []].append(index)
                groups[media, default: NetworkMediaGroup()].matching += 1
            }
        }
    }

    // MARK: Rows

    private mutating func buildRows() {
        var pendingMarks = marks[...]
        if query.thisRenderOnly, let play, let index = marks.firstIndex(where: { $0.id == play.id }) { pendingMarks = marks[index...] }
        var playMarks = marks.filter(\.kind.startsPlay)[...]
        var currentPlay: NetworkMark?
        for (index, entry) in entries.enumerated() {
            while let next = playMarks.first, next.sequence < entry.sequence {
                currentPlay = next
                playMarks.removeFirst()
            }
            guard isListed(index) else { continue }
            emitMarks(before: entry.sequence, from: &pendingMarks)
            emit(index, play: currentPlay)
        }
        // A Render or a mode change nothing followed yet is still news.
        if !snapshot.rows.isEmpty { emitMarks(before: .max, from: &pendingMarks) }
    }

    /// A row of its own: requests folded under a media file are emitted with it.
    private func isListed(_ index: Int) -> Bool {
        guard let media = chains.media[index] else { return matches[index] }
        return media == index && (matches[index] || parts[index] != nil)
    }

    private mutating func emit(_ index: Int, play: NetworkMark?) {
        let folded = parts[index] ?? []
        let isContext = !matches[index]
        let group = chains.media[index] == index ? groups[index].flatMap { $0.count > 0 ? $0 : nil } : nil
        let isExpanded = !folded.isEmpty && (query.expansion[entries[index].id] ?? (isContext || searching))
        snapshot.rows.append(.request(row(index, play: play, media: group, isExpanded: isExpanded, isContext: isContext)))
        guard isExpanded else { return }
        for part in folded { snapshot.rows.append(.request(row(part, play: play, isPart: true))) }
    }

    private func row(_ index: Int, play: NetworkMark?, media: NetworkMediaGroup? = nil, isExpanded: Bool = false, isPart: Bool = false,
                     isContext: Bool = false) -> NetworkRequestRow {
        let entry = entries[index]
        return NetworkRequestRow(entry: entry, findings: chains.findings[index], sincePlay: play.map { entry.startedAt.timeIntervalSince($0.date) },
                                 media: media, isExpanded: isExpanded, isPart: isPart, isContext: isContext)
    }

    /// The marks before request `sequence` since the row above: those no request separates, and the play and the mode they
    /// leave (older ones belong to requests the filter hides).
    private mutating func emitMarks(before sequence: Int, from pending: inout ArraySlice<NetworkMark>) {
        var passed: [NetworkMark] = []
        while let next = pending.first, next.sequence < sequence {
            passed.append(next)
            pending.removeFirst()
        }
        guard let last = passed.last else { return }
        let play = passed.last { $0.kind.startsPlay }?.id
        let mode = passed.last { $0.kind == .mode }?.id
        let shown = passed.filter { $0.sequence == last.sequence || $0.id == play || $0.id == mode }
        snapshot.rows.append(.marks(shown))
    }
}
