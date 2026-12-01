import AppKit
import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// Root of the Network window.
struct NetworkWindowView: View {
    var registry = NetworkRegistry.shared
    var settings = NetworkPanelSettings.shared
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            if let log = registry.activeLog {
                NetworkMonitorView(model: log, settings: settings)
                    .id(ObjectIdentifier(log))
            } else {
                ContentUnavailableView {
                    Label("No Simulator Window", systemImage: "antenna.radiowaves.left.and.right.slash")
                } description: {
                    Text("Open a CcinnOpenRTB window. The Network window shows the requests of the window you last used.")
                }
            }
        }
        .frame(minWidth: 480, minHeight: 300)
        .background(WindowPinView(isPinned: settings.keepsWindowOnTop, onWindow: { settings.window = $0 }, onClose: { settings.windowDidClose() }))
        .onAppear { settings.windowDidOpen() }
        .onChange(of: settings.surface) { _, surface in
            // The log moved to the main windows.
            if surface != .window { dismissWindow(id: NetworkWindowScene.windowID) }
        }
    }
}

/// The monitor's requests: list, tree or waterfall, with details beside them.
struct NetworkMonitorView: View {
    @Bindable var model: NetworkLogModel
    let settings: NetworkPanelSettings

    private var monitor: NetworkMonitor { model.monitor }

    var body: some View {
        let shown = model.shown(in: .window).snapshot
        VStack(spacing: 0) {
            NetworkLogContent(model: model, host: .window)
            Divider()
            NetworkStatusBar(monitor: monitor, summary: shown.summary, visible: shown.visible.count)
        }
        .searchable(text: $model.filter.text, placement: .toolbar, prompt: "Filter URL, trigger, source, status")
        .toolbar { toolbar }
        .navigationTitle("Network")
        .navigationSubtitle(NetworkPresentation.session(mode: monitor.mode, offline: monitor.offline).subtitle)
        .onAppear {
            if let layout = NetworkDemo.requestedLayout { model.layout = layout }
        }
        .onChange(of: monitor.entries.count) {
            // `--network-select <sequence>` (snapshots): select that request once it exists.
            if model.selection == nil, let sequence = NetworkDemo.requestedSelection,
               let entry = monitor.entries.first(where: { $0.sequence == sequence }) {
                model.selection = entry.id
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Picker("Layout", selection: $model.layout) {
                ForEach(NetworkLogModel.Layout.allCases) { layout in
                    Label(layout.rawValue, systemImage: layout.systemImage).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .help("List, relationship tree or waterfall timeline")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            NetworkWindowPlacementItems(settings: settings)
            NetworkWindowLogItems(model: model)
        }
    }
}

/// Where the window is: on top, or docked in the main window instead.
private struct NetworkWindowPlacementItems: View {
    let settings: NetworkPanelSettings

    var body: some View {
        Toggle(isOn: Binding(get: { settings.keepsWindowOnTop }, set: { settings.setKeepsWindowOnTop($0) })) {
            Label("Keep on Top", systemImage: settings.keepsWindowOnTop ? "pin.fill" : "pin")
        }
        .toggleStyle(.button)
        .help(settings.keepsWindowOnTop ? "The window stays above the others. Click to let it go behind (⌃⌘T)" : "Keep this window above the others (⌃⌘T)")

        Menu {
            ForEach([NetworkSurface.bottom, .right]) { surface in
                Button { settings.choose(surface) } label: { Label(surface.title, systemImage: surface.systemImage) }
            }
        } label: {
            Label("Dock", systemImage: "rectangle.bottomthird.inset.filled")
        }
        .help("Show the log in the main window, under or beside the simulator")
    }
}

private struct NetworkWindowLogItems: View {
    @Bindable var model: NetworkLogModel

    var body: some View {
        Menu {
            NetworkFilterMenuItems(model: model)
        } label: {
            Label("Filter", systemImage: NetworkFilterMenuItems.systemImage(model))
        }
        .help("Filter by category, mode and problems")

        Toggle(isOn: $model.followsLatest) {
            Label("Follow", systemImage: "arrow.down.to.line")
        }
        .help("Keep the newest request in view")

        Button { model.clear() } label: { Label("Clear", systemImage: "trash") }
            .keyboardShortcut("k", modifiers: .command)
            .help("Clear the log (⌘K)")
            .disabled(model.monitor.entries.isEmpty)

        Button { NetworkExport.har(of: model) } label: { Label("Export HAR", systemImage: "square.and.arrow.up") }
            .help("Export every request of the session as HAR 1.2")
            .disabled(model.monitor.entries.isEmpty)
    }
}

/// Counts and the session mode under the list.
private struct NetworkStatusBar: View {
    let monitor: NetworkMonitor
    let summary: NetworkSummary
    let visible: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(visible == summary.total ? "\(summary.total.formatted()) requests" : "\(visible.formatted()) of \(summary.total.formatted()) requests")
                .fixedSize()
            NetworkSummaryLine(summary: summary)
            Spacer(minLength: 4)
            if monitor.entries.count >= NetworkMonitor.defaultCapacity {
                Text("Oldest requests dropped (limit \(NetworkMonitor.defaultCapacity.formatted()))").foregroundStyle(.orange)
            }
            let session = NetworkPresentation.session(mode: monitor.mode, offline: monitor.offline)
            Badge(text: session.title, color: Theme.color(for: session.delivery), systemImage: session.systemImage)
                .help(session.subtitle)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }
}
