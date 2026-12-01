import AppKit
import CcinnOpenRTBKit
import SwiftUI

extension View {
    /// The Network log docked under or beside a main window's content, where `settings` says.
    func networkDock(_ model: NetworkLogModel, settings: NetworkPanelSettings = .shared) -> some View {
        modifier(NetworkDockModifier(model: model, settings: settings))
    }
}

struct NetworkDockModifier: ViewModifier {
    let model: NetworkLogModel
    let settings: NetworkPanelSettings
    @State private var size = CGSize.zero
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        let edge = settings.surface.dockEdge
        // One layout for every edge: the content keeps its identity (the ad on the device is never reloaded) as the dock
        // opens, moves and closes.
        NetworkDockLayout(edge: edge, extent: edge.flatMap(settings.extent), isCollapsed: settings.isCollapsed) {
            content
            if let edge {
                NetworkDockDivider(edge: edge, available: edge == .bottom ? size.height : size.width, settings: settings)
                NetworkDock(model: model, edge: edge, settings: settings)
            }
        }
        .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { size = $0 })
        .onAppear { if settings.reopensWindow() { openWindow.openNetworkWindow() } }
    }
}

/// The content, then (docked) the divider and the dock.
struct NetworkDockLayout: Layout {
    let edge: NetworkDockEdge?
    let extent: CGFloat?
    let isCollapsed: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1_100, height: 720))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let edge, subviews.count >= 3 else {
            for subview in subviews { subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
            return
        }
        let geometry = NetworkDockGeometry(size: bounds.size, edge: edge, extent: extent, isCollapsed: isCollapsed)
        for (subview, frame) in zip(subviews, [geometry.content, geometry.divider, geometry.dock]) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// The main panes' minimum widths, narrower while the dock or a panel takes the side of the window: the window's own
/// minimum stays.
enum MainPaneWidths {
    @MainActor
    static func minimum(_ settings: NetworkPanelSettings = .shared, sharesWindowWidth: Bool = false) -> (simulator: CGFloat, panel: CGFloat) {
        sharesWindowWidth || (settings.surface == .right && !settings.isCollapsed)
            ? (NetworkDockGeometry.narrowSimulatorWidth, NetworkDockGeometry.narrowPanelWidth) : (520, 420)
    }

    /// What the panes need at least, with the dock beside them.
    @MainActor
    static func narrowTotal(_ settings: NetworkPanelSettings = .shared) -> CGFloat {
        let panes = NetworkDockGeometry.minimumContent(.right)
        guard settings.surface == .right else { return panes }
        let dock = settings.isCollapsed ? NetworkDockGeometry.collapsedWidth : NetworkDockGeometry.minimumExtent(.right)
        return panes + dock + NetworkDockGeometry.dividerThickness
    }
}

/// The simulator and the input panel, side by side.
struct MainPanes<Simulator: View, Panel: View>: View {
    var settings: NetworkPanelSettings = .shared
    @ViewBuilder let simulator: Simulator
    @ViewBuilder let panel: Panel
    @Environment(\.sharesWindowWidth) private var sharesWindowWidth

    var body: some View {
        let widths = MainPaneWidths.minimum(settings, sharesWindowWidth: sharesWindowWidth)
        HSplitView {
            simulator.frame(minWidth: widths.simulator, idealWidth: 880, maxWidth: .infinity, maxHeight: .infinity)
            panel.frame(minWidth: widths.panel, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Divider

private struct NetworkDockDivider: View {
    let edge: NetworkDockEdge
    let available: CGFloat
    let settings: NetworkPanelSettings

    var body: some View {
        ZStack(alignment: edge == .bottom ? .top : .leading) {
            Rectangle().fill(.bar)
            Rectangle().fill(Color(nsColor: .separatorColor))
                .frame(width: edge == .right ? 1 : nil, height: edge == .bottom ? 1 : nil)
            if !settings.isCollapsed {
                DockDividerGrip(isHorizontal: edge == .bottom, current: { settings.extentShown(edge, available: available) },
                                drag: { settings.setExtent(NetworkDockGeometry.clamped($0, edge: edge, available: available), edge) },
                                end: { settings.commitExtent(edge) }, reset: { settings.resetExtent(edge) })
            }
        }
    }
}

extension NetworkPanelSettings {
    /// The dock's size as laid out in `available` points.
    func extentShown(_ edge: NetworkDockEdge, available: CGFloat) -> CGFloat {
        NetworkDockGeometry.clamped(extent(edge), edge: edge, available: available)
    }
}

/// Drags the dock's size (a double click restores its own), with the resize cursor.
private struct DockDividerGrip: NSViewRepresentable {
    let isHorizontal: Bool
    let current: () -> CGFloat
    let drag: (CGFloat) -> Void
    let end: () -> Void
    let reset: () -> Void

    func makeNSView(context: Context) -> DockDividerGripView {
        let view = DockDividerGripView(isHorizontal: isHorizontal)
        update(view)
        return view
    }

    func updateNSView(_ view: DockDividerGripView, context: Context) {
        update(view)
    }

    private func update(_ view: DockDividerGripView) {
        view.isHorizontal = isHorizontal
        view.current = current
        view.drag = drag
        view.end = end
        view.reset = reset
    }
}

final class DockDividerGripView: NSView {
    var isHorizontal: Bool { didSet { if isHorizontal != oldValue { window?.invalidateCursorRects(for: self) } } }
    var current: () -> CGFloat = { 0 }
    var drag: (CGFloat) -> Void = { _ in }
    var end: () -> Void = {}
    var reset: () -> Void = {}
    private var start: (pointer: CGFloat, extent: CGFloat)?

    init(isHorizontal: Bool) {
        self.isHorizontal = isHorizontal
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel("Resize the Network log")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isHorizontal ? .resizeUpDown : .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            start = nil
            reset()
            return
        }
        start = (pointer(event), current())
    }

    /// The dock is below or to the right: it grows as the pointer goes up (window coordinates) or left.
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let moved = pointer(event) - start.pointer
        drag(start.extent + (isHorizontal ? moved : -moved))
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        end()
    }

    private func pointer(_ event: NSEvent) -> CGFloat { isHorizontal ? event.locationInWindow.y : event.locationInWindow.x }
}

// MARK: - Dock

/// The docked log: a header that says how it goes, and the log itself.
struct NetworkDock: View {
    let model: NetworkLogModel
    let edge: NetworkDockEdge
    let settings: NetworkPanelSettings

    var body: some View {
        if settings.isCollapsed {
            switch edge {
            case .bottom: NetworkDockHeader(model: model, edge: edge, settings: settings)
            case .right: NetworkDockRail(model: model, settings: settings)
            }
        } else {
            VStack(spacing: 0) {
                NetworkDockHeader(model: model, edge: edge, settings: settings)
                Divider()
                NetworkLogContent(model: model, host: .dock, detailsBelow: edge == .right)
            }
            .background(.background)
        }
    }
}

/// One line: what happened, the search, and where the log goes from here. Two lines in the narrow dock.
private struct NetworkDockHeader: View {
    let model: NetworkLogModel
    let edge: NetworkDockEdge
    let settings: NetworkPanelSettings

    var body: some View {
        let summary = model.shown(in: .dock).snapshot.summary
        Group {
            if edge == .bottom {
                HStack(spacing: 10) {
                    title
                    NetworkSummaryLine(summary: summary)
                    Spacer(minLength: 8)
                    if !settings.isCollapsed {
                        NetworkSearchField(model: model).frame(minWidth: 120, idealWidth: 220, maxWidth: 240)
                        NetworkLayoutPicker(model: model)
                        actions
                        Divider().frame(height: 16)
                    }
                    placement
                }
                .frame(height: NetworkDockGeometry.collapsedHeight)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        title
                        Spacer(minLength: 4)
                        actions
                        placement
                    }
                    NetworkSummaryLine(summary: summary, lineLimit: 2)
                    NetworkSearchField(model: model)
                }
                .padding(.vertical, 7)
            }
        }
        .padding(.horizontal, 10)
        .background(.bar)
    }

    private var title: some View {
        Label("Network", systemImage: "antenna.radiowaves.left.and.right")
            .font(.callout.weight(.semibold))
            .fixedSize()
    }

    private var actions: some View {
        HStack(spacing: 0) {
            if edge == .bottom, model.layout != .list {
                // The list notices when the user scrolls away from its end; the tree and the waterfall are told.
                NetworkIconButton(title: "Keep the newest request in view", systemImage: "arrow.down.to.line", isOn: model.followsLatest) {
                    model.followsLatest.toggle()
                }
            }
            Menu {
                NetworkFilterMenuItems(model: model)
            } label: {
                Image(systemName: NetworkFilterMenuItems.systemImage(model))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24)
            .help("Filter by category, mode and problems")
            NetworkIconButton(title: "Clear the log (⌘K)", systemImage: "trash") { model.clear() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(model.monitor.entries.isEmpty)
            NetworkIconButton(title: "Export every request of the session as HAR 1.2", systemImage: "square.and.arrow.up") { NetworkExport.har(of: model) }
                .disabled(model.monitor.entries.isEmpty)
        }
    }

    private var placement: some View {
        HStack(spacing: 0) {
            NetworkSurfaceButton(settings: settings)
            NetworkIconButton(title: settings.isCollapsed ? "Expand the Network log" : "Collapse the Network log", systemImage: collapseImage) {
                settings.isCollapsed.toggle()
            }
            NetworkIconButton(title: "Hide the Network log (⌃⌘N)", systemImage: "xmark") { settings.choose(.off) }
        }
    }

    private var collapseImage: String {
        switch edge {
        case .bottom: settings.isCollapsed ? "chevron.up" : "chevron.down"
        case .right: settings.isCollapsed ? "chevron.left" : "chevron.right"
        }
    }
}

/// The collapsed dock at the right.
private struct NetworkDockRail: View {
    let model: NetworkLogModel
    let settings: NetworkPanelSettings

    var body: some View {
        let summary = model.shown(in: .dock).snapshot.summary
        VStack(spacing: 8) {
            NetworkIconButton(title: "Expand the Network log", systemImage: "chevron.left") { settings.isCollapsed = false }
            Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.secondary)
            count(summary.total, color: .secondary, help: NetworkPresentation.summaryHelp(summary))
            if summary.problems > 0 {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.problem)
                count(summary.problems, color: Theme.problem, help: NetworkPresentation.summary(summary).map(\.text).joined(separator: " · "))
            }
            Spacer(minLength: 0)
            NetworkIconButton(title: "Hide the Network log (⌃⌘N)", systemImage: "xmark") { settings.choose(.off) }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bar)
    }

    private func count(_ count: Int, color: Color, help: String) -> some View {
        Text(count.formatted()).font(.caption.monospacedDigit()).foregroundStyle(color).help(help)
    }
}

// MARK: - Header parts

/// "23 sent · 2 failed · 1 unknown macro".
struct NetworkSummaryLine: View {
    let summary: NetworkSummary
    var lineLimit = 1

    var body: some View {
        text
            .font(.caption.monospacedDigit())
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: lineLimit > 1)
            .truncationMode(.tail)
            .help(NetworkPresentation.summaryHelp(summary))
            .accessibilityLabel(NetworkPresentation.summary(summary).map(\.text).joined(separator: ", "))
    }

    private var text: Text {
        NetworkPresentation.summary(summary).enumerated().reduce(Text(verbatim: "")) { line, part in
            let separator = Text(verbatim: part.offset == 0 ? "" : " · ").foregroundStyle(.secondary)
            let weight: Font.Weight = part.element.tone == .quiet ? .regular : .semibold
            // A line never breaks between a count and what it counts.
            let text = part.element.text.replacingOccurrences(of: " ", with: "\u{00A0}")
            return line + separator + Text(verbatim: text).foregroundStyle(part.element.tone.color).fontWeight(weight)
        }
    }
}

struct NetworkSearchField: View {
    @Bindable var model: NetworkLogModel

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").imageScale(.small).foregroundStyle(.secondary)
            TextField("Filter URL, trigger, source, status", text: $model.filter.text)
                .textFieldStyle(.plain)
                .font(.callout)
            if !model.filter.text.isEmpty {
                Button { model.filter.text = "" } label: {
                    Image(systemName: "xmark.circle.fill").imageScale(.small).foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct NetworkLayoutPicker: View {
    @Bindable var model: NetworkLogModel

    var body: some View {
        Picker("Layout", selection: $model.layout) {
            ForEach(NetworkLogModel.Layout.allCases) { layout in
                Image(systemName: layout.systemImage).help(layout.rawValue).accessibilityLabel(layout.rawValue).tag(layout)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help("List, relationship tree or waterfall timeline")
    }
}
