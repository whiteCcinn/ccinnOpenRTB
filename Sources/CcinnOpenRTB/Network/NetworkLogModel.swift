import CcinnOpenRTBKit
import Foundation
import Observation
import RTBKit

/// What the user sees of one session's log: layout, filter, selection, folded media files. One per main window, shown by
/// its dock or by the Network window, so it goes from one to the other unchanged.
@MainActor
@Observable
final class NetworkLogModel {
    enum Layout: String, CaseIterable, Identifiable {
        case list = "List"
        case tree = "Tree"
        case waterfall = "Waterfall"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .list: "list.bullet"
            case .tree: "list.bullet.indent"
            case .waterfall: "chart.bar.xaxis"
            }
        }
    }

    /// What shows the log.
    enum Host: Hashable, Sendable {
        case window, dock
    }

    let monitor: NetworkMonitor
    var layout: Layout = .list
    var filter = NetworkFilter()
    var selection: UUID?
    /// The newest request is kept in view. Scrolling up stops it; `jumpToLatest()` and scrolling back to the end resume.
    var followsLatest = true {
        didSet {
            guard followsLatest != oldValue else { return }
            leftAt = followsLatest ? nil : monitor.entries.last?.sequence ?? 0
        }
    }
    var exportError: String?
    private var expansion: [UUID: Bool] = [:]
    /// The dock watches the ad on the device; the window is for the whole session.
    private var thisRender: [Host: Bool] = [.window: false, .dock: true]
    /// The newest request when the user scrolled away from the end.
    private var leftAt: Int?

    @ObservationIgnored private var cache: (key: CacheKey, value: Shown)?
    @ObservationIgnored private var version = 0

    init(monitor: NetworkMonitor) {
        self.monitor = monitor
    }

    // MARK: What is shown

    /// A snapshot and its version: equal versions show the same rows.
    struct Shown {
        var version: Int
        var snapshot: NetworkLogSnapshot
    }

    private struct CacheKey: Equatable {
        var revision: Int
        var query: NetworkLogQuery
    }

    /// The log as `host` shows it, built once per publish and query however often a view asks.
    func shown(in host: Host) -> Shown {
        let key = CacheKey(revision: monitor.revision, query: query(in: host))
        if let cache, cache.key == key { return cache.value }
        version &+= 1
        let value = Shown(version: version, snapshot: NetworkLogSnapshot.make(entries: monitor.entries, marks: monitor.marks, query: key.query))
        cache = (key, value)
        return value
    }

    func query(in host: Host) -> NetworkLogQuery {
        NetworkLogQuery(filter: filter, thisRenderOnly: showsThisRenderOnly(in: host), expansion: expansion)
    }

    var timeline: NetworkTimeline { NetworkTimeline(marks: monitor.marks, first: monitor.entries.first?.startedAt) }

    /// The selected request, while it is in the log.
    var selectedEntry: NetworkEntry? {
        _ = monitor.revision
        return selection.flatMap { monitor.entry(id: $0) }
    }

    /// Requests that arrived since the user scrolled away from the end.
    func newCount(in snapshot: NetworkLogSnapshot) -> Int {
        guard let leftAt else { return 0 }
        return snapshot.visible.reversed().prefix { $0.sequence > leftAt }.count
    }

    // MARK: Filter

    func toggle(_ category: TrackerCategory) {
        if filter.categories.contains(category) { filter.categories.remove(category) } else { filter.categories.insert(category) }
    }

    func toggle(_ delivery: NetworkDelivery) {
        if filter.deliveries.contains(delivery) { filter.deliveries.remove(delivery) } else { filter.deliveries.insert(delivery) }
    }

    /// Categories, modes and problems (the search and "This render" stay).
    func showAll() {
        filter = NetworkFilter(text: filter.text)
    }

    var isNarrowed: Bool { !filter.categories.isEmpty || !filter.deliveries.isEmpty || filter.failuresOnly }

    func showsThisRenderOnly(in host: Host) -> Bool { thisRender[host] ?? false }

    func setThisRenderOnly(_ only: Bool, in host: Host) { thisRender[host] = only }

    // MARK: Rows

    func toggleExpansion(of row: NetworkRequestRow) {
        guard row.media != nil else { return }
        expansion[row.entry.id] = !row.isExpanded
    }

    func setExpanded(_ expanded: Bool, _ id: UUID) {
        if expansion[id] != expanded { expansion[id] = expanded }
    }

    /// Selects a request from outside the list (a related request): a media file that folds it is unfolded.
    func reveal(_ id: UUID) {
        var parent = monitor.entry(id: id)?.parentID
        // Parents always come earlier, so this ends; nothing nests deeper than the tree shows.
        for _ in 0..<NetworkTree.maxDepth {
            guard let current = parent, let entry = monitor.entry(id: current) else { break }
            if entry.isMedia { setExpanded(true, entry.id) }
            parent = entry.parentID
        }
        selection = id
    }

    /// Selects a request from elsewhere (the Log), taking away whatever hides it in `host`: the scope first, then the filter.
    func show(_ id: UUID, in host: Host) {
        monitor.flush()
        guard monitor.entry(id: id) != nil else { return }
        func isShown() -> Bool { shown(in: host).snapshot.visible.contains { $0.id == id } }
        if !isShown(), showsThisRenderOnly(in: host) { setThisRenderOnly(false, in: host) }
        if !isShown() { filter = NetworkFilter() }
        reveal(id)
    }

    func jumpToLatest() {
        followsLatest = true
    }

    func clear() {
        monitor.clear()
        selection = nil
        expansion = [:]
        followsLatest = true
    }
}
