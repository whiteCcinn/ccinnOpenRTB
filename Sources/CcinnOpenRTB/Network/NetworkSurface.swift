import AppKit
import Observation

/// Where the Network log is shown. One place at a time: what is selected and filtered goes with it.
enum NetworkSurface: String, CaseIterable, Identifiable, Sendable {
    case off
    case bottom
    case right
    case window

    var id: String { rawValue }

    /// Docked in the main windows.
    var dockEdge: NetworkDockEdge? {
        switch self {
        case .bottom: .bottom
        case .right: .right
        case .off, .window: nil
        }
    }

    var title: String {
        switch self {
        case .off: "Hidden"
        case .bottom: "Dock at Bottom"
        case .right: "Dock at Right"
        case .window: "Separate Window"
        }
    }

    var systemImage: String {
        switch self {
        case .off: "eye.slash"
        case .bottom: "rectangle.bottomthird.inset.filled"
        case .right: "rectangle.trailingthird.inset.filled"
        case .window: "macwindow"
        }
    }

    /// The places to choose from.
    static let shown: [NetworkSurface] = [.bottom, .right, .window]
}

enum NetworkDockEdge: String, CaseIterable, Sendable {
    case bottom, right
}

/// Where the Network log shows, the dock's size and whether the Network window stays on top: for the whole app, remembered
/// across launches.
@MainActor
@Observable
final class NetworkPanelSettings {
    static let shared = NetworkPanelSettings()

    enum Key {
        static let surface = "network.surface"
        static let preferred = "network.surface.preferred"
        static let collapsed = "network.dock.collapsed"
        static let keepOnTop = "network.window.keepOnTop"
        static func extent(_ edge: NetworkDockEdge) -> String { "network.dock.extent." + edge.rawValue }
    }

    private(set) var surface: NetworkSurface
    /// What the Network button shows: the last place chosen.
    private(set) var preferred: NetworkSurface
    /// The dock shows its header only.
    var isCollapsed: Bool { didSet { defaults.set(isCollapsed, forKey: Key.collapsed) } }
    /// The Network window floats above the other windows.
    private(set) var keepsWindowOnTop: Bool
    private var extents: [NetworkDockEdge: CGFloat]

    /// The Network window while it is open.
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let closeSettles: Duration
    @ObservationIgnored private var reopened = false

    /// - Parameter closeSettles: how long after the Network window closes its closing is remembered.
    init(defaults: UserDefaults = .standard, closeSettles: Duration = .milliseconds(500)) {
        self.defaults = defaults
        self.closeSettles = closeSettles
        let stored = defaults.string(forKey: Key.surface).flatMap(NetworkSurface.init(rawValue:))
        let preferred = defaults.string(forKey: Key.preferred).flatMap(NetworkSurface.init(rawValue:))
        surface = stored ?? .off
        self.preferred = preferred.flatMap { $0 == .off ? nil : $0 } ?? (stored.flatMap { $0 == .off ? nil : $0 } ?? .bottom)
        isCollapsed = defaults.bool(forKey: Key.collapsed)
        keepsWindowOnTop = defaults.bool(forKey: Key.keepOnTop)
        extents = [:]
        for edge in NetworkDockEdge.allCases {
            // Absent, or not a number: the edge's own size. The layout clamps the rest.
            let extent = defaults.double(forKey: Key.extent(edge))
            if extent.isFinite, extent > 0 { extents[edge] = CGFloat(min(extent, 10_000)) }
        }
    }

    // MARK: Where

    /// Shows the log in `surface` (or hides it).
    func choose(_ surface: NetworkSurface) {
        self.surface = surface
        defaults.set(surface.rawValue, forKey: Key.surface)
        guard surface != .off else { return }
        preferred = surface
        defaults.set(surface.rawValue, forKey: Key.preferred)
        // Asked for: not to find it folded.
        if surface.dockEdge != nil, isCollapsed { isCollapsed = false }
    }

    /// The Network button: shows the log where it was last, or hides it.
    func toggle() {
        choose(surface == .off ? preferred : .off)
    }

    /// The Network window appeared, however it was opened.
    func windowDidOpen() {
        if surface != .window { choose(.window) }
    }

    /// The Network window closed (a dock that took its place closes it too, and stays). Quitting closes it as well, which
    /// is not the user hiding the log: the close is remembered once the app has outlived it.
    func windowDidClose() {
        guard surface == .window else { return }
        surface = .off
        let delay = closeSettles
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.surface == .off else { return }
            self.defaults.set(NetworkSurface.off.rawValue, forKey: Key.surface)
        }
    }

    /// Another window is over the Network window, or it is in the Dock: asking for it brings it forward.
    var isWindowCovered: Bool {
        guard let window else { return false }
        guard window.isVisible, !window.isMiniaturized else { return true }
        return Self.isCovered(window, by: NSApp?.orderedWindows ?? [])
    }

    /// `ordered` front to back.
    static func isCovered(_ window: NSWindow, by ordered: [NSWindow]) -> Bool {
        ordered.prefix { $0 !== window }.contains { $0.isVisible && $0.frame.intersects(window.frame) }
    }

    /// Whether to open the Network window because the last launch left it open. Once per launch, for the first main window.
    func reopensWindow() -> Bool {
        guard !reopened else { return false }
        reopened = true
        return surface == .window
    }

    /// For this run only (launch arguments).
    func override(_ surface: NetworkSurface) {
        self.surface = surface
        if surface != .off { preferred = surface }
    }

    /// Floats the Network window, or lets it go behind. A docked log moves to the window to float.
    func setKeepsWindowOnTop(_ keeps: Bool) {
        keepsWindowOnTop = keeps
        defaults.set(keeps, forKey: Key.keepOnTop)
        if keeps, surface != .window { choose(.window) }
    }

    // MARK: Size

    /// The dock's height at the bottom, its width at the right; `nil`: the user has not chosen one.
    func extent(_ edge: NetworkDockEdge) -> CGFloat? { extents[edge] }

    func setExtent(_ extent: CGFloat, _ edge: NetworkDockEdge) {
        guard extent.isFinite else { return }
        extents[edge] = min(max(extent, 0), 10_000)
    }

    /// Remembers the size once the user let go of the divider.
    func commitExtent(_ edge: NetworkDockEdge) {
        if let extent = extents[edge] { defaults.set(Double(extent), forKey: Key.extent(edge)) }
    }

    func resetExtent(_ edge: NetworkDockEdge) {
        extents[edge] = nil
        defaults.removeObject(forKey: Key.extent(edge))
    }
}

/// Where the main window's content and the dock go.
struct NetworkDockGeometry: Equatable, Sendable {
    static let dividerThickness: CGFloat = 1
    /// What can be grabbed around the divider.
    static let dividerGrip: CGFloat = 9
    /// The header of a collapsed dock at the bottom; the rail at the right.
    static let collapsedHeight: CGFloat = 36
    static let collapsedWidth: CGFloat = 40

    /// About a third of the window, so the device keeps most of a small one.
    static func defaultExtent(_ edge: NetworkDockEdge, available: CGFloat) -> CGFloat {
        edge == .bottom ? min(max(available * 0.34, 230), 340) : min(max(available * 0.32, 340), 460)
    }

    static func minimumExtent(_ edge: NetworkDockEdge) -> CGFloat { edge == .bottom ? 170 : 320 }
    /// What the simulator and the editor keep: the device stays usable, its controls whole.
    static func minimumContent(_ edge: NetworkDockEdge) -> CGFloat { edge == .bottom ? 420 : 760 }
    /// The panes' own minimum widths while the dock takes its part of a narrow window (they add up to `minimumContent`).
    static let narrowSimulatorWidth: CGFloat = 440
    static let narrowPanelWidth: CGFloat = 310

    var content: CGRect
    var divider: CGRect
    var dock: CGRect

    init(size: CGSize, edge: NetworkDockEdge, extent: CGFloat?, isCollapsed: Bool) {
        let length = edge == .bottom ? size.height : size.width
        let taken = Self.clamped(extent, edge: edge, available: length, isCollapsed: isCollapsed)
        let rest = max(0, length - taken - Self.dividerThickness)
        switch edge {
        case .bottom:
            content = CGRect(x: 0, y: 0, width: size.width, height: rest)
            divider = CGRect(x: 0, y: rest, width: size.width, height: Self.dividerThickness)
            dock = CGRect(x: 0, y: rest + Self.dividerThickness, width: size.width, height: taken)
        case .right:
            content = CGRect(x: 0, y: 0, width: rest, height: size.height)
            divider = CGRect(x: rest, y: 0, width: Self.dividerThickness, height: size.height)
            dock = CGRect(x: rest + Self.dividerThickness, y: 0, width: taken, height: size.height)
        }
    }

    /// `extent` within its minimum and what the content needs, of `available` points. In a window too small for both, the
    /// dock keeps its minimum up to half of it.
    static func clamped(_ extent: CGFloat?, edge: NetworkDockEdge, available: CGFloat, isCollapsed: Bool = false) -> CGFloat {
        guard available.isFinite, available > 0 else { return 0 }
        let extent = extent ?? defaultExtent(edge, available: available)
        if isCollapsed { return min(available, edge == .bottom ? collapsedHeight : collapsedWidth) }
        let minimum = min(minimumExtent(edge), available / 2)
        let maximum = max(minimum, available - minimumContent(edge) - dividerThickness)
        return min(max(extent.isFinite ? extent : minimum, minimum), maximum)
    }
}
