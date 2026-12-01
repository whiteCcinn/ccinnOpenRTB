import AppKit
import CcinnOpenRTBKit
import RTBKit
import SwiftUI
import UniformTypeIdentifiers

/// The log of one session: chips, then the list (or tree, or waterfall) with the details of the selected request. The
/// Network window and the dock show this same view.
struct NetworkLogContent: View {
    let model: NetworkLogModel
    let host: NetworkLogModel.Host
    /// Where the details go: beside the list, or under it where there is no room beside.
    var detailsBelow = false

    var body: some View {
        let shown = model.shown(in: host)
        VStack(spacing: 0) {
            NetworkFilterBar(model: model, snapshot: shown.snapshot, host: host)
            Divider()
            split(shown)
        }
        .environment(\.shownNetworkMonitor, model.monitor)
        .modifier(NetworkExportAlert(model: model))
    }

    @ViewBuilder
    private func split(_ shown: NetworkLogModel.Shown) -> some View {
        if detailsBelow {
            VSplitView {
                list(shown).frame(minHeight: 120, maxHeight: .infinity)
                details.frame(minHeight: 140, idealHeight: 320, maxHeight: .infinity)
            }
        } else {
            HSplitView {
                list(shown).frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                details.frame(minWidth: 300, idealWidth: 380, maxWidth: 440, maxHeight: .infinity)
            }
        }
    }

    private func list(_ shown: NetworkLogModel.Shown) -> some View {
        NetworkListArea(model: model, shown: shown, host: host)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var details: some View {
        if let entry = model.selectedEntry {
            NetworkDetailView(entry: entry, entries: model.monitor.entries, elapsed: model.timeline.elapsed(of: entry), monitor: model.monitor,
                              select: { model.reveal($0) }, close: { model.selection = nil })
        }
    }
}

/// The list, or why it is empty, and the way back to its end.
private struct NetworkListArea: View {
    let model: NetworkLogModel
    let shown: NetworkLogModel.Shown
    let host: NetworkLogModel.Host

    var body: some View {
        if let reason = NetworkEmptyReason(model: model, snapshot: shown.snapshot, host: host) {
            NetworkEmptyView(reason: reason) { reason.resolve(model, host) }
        } else {
            GeometryReader { geometry in
                let style = NetworkListStyle.fitting(geometry.size.width)
                VStack(spacing: 0) {
                    // Not laid out yet: no list is made only to be replaced.
                    if geometry.size.width > 0 { layout(style) }
                    if style == .compact || model.layout == .list, !model.followsLatest {
                        // Under the list, not over it: a control over a scroll view gets no clicks.
                        JumpToLatestBar(count: model.newCount(in: shown.snapshot)) { model.jumpToLatest() }
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: model.followsLatest)
            }
        }
    }

    /// Where there is no room for columns, the list in two lines a row stands in for the tree and the waterfall.
    @ViewBuilder
    private func layout(_ style: NetworkListStyle) -> some View {
        @Bindable var model = model
        switch style == .compact ? .list : model.layout {
        case .list:
            NetworkLogTable(shown: shown, style: style, model: model, selection: model.selection, followsLatest: model.followsLatest)
                .id(style)
        case .tree:
            NetworkTreeView(entries: shown.snapshot.visible, timeline: model.timeline, selection: $model.selection, followTail: model.followsLatest)
        case .waterfall:
            NetworkWaterfallView(entries: shown.snapshot.visible, selection: $model.selection, followTail: model.followsLatest)
        }
    }
}

/// "Jump to Latest · 12 new".
struct JumpToLatestBar: View {
    static let height: CGFloat = 26

    let count: Int
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down.to.line").imageScale(.small)
                Text("Jump to Latest").fontWeight(.medium)
                if count > 0 { Text("· \(count.formatted()) new").monospacedDigit() }
            }
            .font(.caption)
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .background(Theme.accent.opacity(isHovered ? 0.16 : 0.1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .overlay(alignment: .top) { Divider() }
        .help("Scroll to the newest request and keep it in view")
        .accessibilityLabel(count > 0 ? "Jump to latest, \(count) new" : "Jump to latest")
    }
}

// MARK: - Empty

/// Why the list shows nothing.
enum NetworkEmptyReason: Equatable {
    case noRequests
    case noneInThisRender(play: String?, others: Int)
    case noMatch(search: String)

    @MainActor
    init?(model: NetworkLogModel, snapshot: NetworkLogSnapshot, host: NetworkLogModel.Host) {
        guard snapshot.visible.isEmpty else { return nil }
        if model.monitor.entries.isEmpty {
            self = .noRequests
        } else if snapshot.summary.total == 0, model.showsThisRenderOnly(in: host) {
            self = .noneInThisRender(play: snapshot.play?.label, others: model.monitor.entries.count)
        } else {
            self = .noMatch(search: model.filter.text)
        }
    }

    var title: String {
        switch self {
        case .noRequests: "No Requests Yet"
        case .noneInThisRender: "No Requests in This Render"
        case let .noMatch(search): search.isEmpty ? "No Matching Requests" : "No Requests Match “\(search.prefix(60))”"
        }
    }

    var systemImage: String {
        switch self {
        case .noRequests: "antenna.radiowaves.left.and.right"
        case .noneInThisRender: "play.circle"
        case .noMatch: "line.3.horizontal.decrease.circle"
        }
    }

    var description: String {
        switch self {
        case .noRequests:
            "Render a bid: win and billing notices, impressions, VAST events, clicks and content fetches appear here as they happen."
        case let .noneInThisRender(play, others):
            (play.map { "Since “\($0)”. " } ?? "") + "\(others.formatted()) other request\(others == 1 ? " is" : "s are") in the log."
        case .noMatch:
            "The filter hides every request."
        }
    }

    /// What its button does.
    var action: String? {
        switch self {
        case .noRequests: nil
        case .noneInThisRender: "Show the Whole Session"
        case .noMatch: "Clear the Filter"
        }
    }

    @MainActor
    func resolve(_ model: NetworkLogModel, _ host: NetworkLogModel.Host) {
        switch self {
        case .noRequests: break
        case .noneInThisRender: model.setThisRenderOnly(false, in: host)
        case .noMatch: model.filter = NetworkFilter()
        }
    }
}

struct NetworkEmptyView: View {
    let reason: NetworkEmptyReason
    let action: () -> Void

    var body: some View {
        // A low dock has room for a line or two.
        ViewThatFits(in: .vertical) {
            full
            compact
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var full: some View {
        VStack(spacing: 10) {
            Image(systemName: reason.systemImage).font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
            Text(reason.title).font(.title3.weight(.semibold))
            Text(reason.description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            if let title = reason.action { Button(title, action: action).controlSize(.small) }
        }
        .padding(16)
    }

    private var compact: some View {
        HStack(spacing: 10) {
            Image(systemName: reason.systemImage).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(reason.title).font(.callout.weight(.semibold))
                Text(reason.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if let title = reason.action { Button(title, action: action).controlSize(.small) }
        }
        .padding(8)
    }
}

// MARK: - Export

enum NetworkExport {
    /// Asks where, then writes every request of the session (whatever is filtered) as HAR 1.2.
    @MainActor
    static func har(of model: NetworkLogModel) {
        let snapshot = model.monitor.harSnapshot()
        let panel = NSSavePanel()
        panel.title = "Export HAR"
        panel.allowedContentTypes = [UTType(filenameExtension: "har") ?? .json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "CcinnOpenRTB-\(Date().formatted(.iso8601.year().month().day().dateSeparator(.dash)))-\(snapshot.entries.count).har"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                // Encoding thousands of entries happens off the main actor.
                try await Task.detached(priority: .userInitiated) {
                    let data = try HARExporter.data(entries: snapshot.entries, bodies: snapshot.bodies, requestBodies: snapshot.requestBodies)
                    try data.write(to: url, options: .atomic)
                }.value
            } catch {
                model.exportError = error.localizedDescription
            }
        }
    }
}

private struct NetworkExportAlert: ViewModifier {
    let model: NetworkLogModel

    func body(content: Content) -> some View {
        content.alert("Could not export HAR", isPresented: Binding(get: { model.exportError != nil }, set: { if !$0 { model.exportError = nil } })) {
            Button("OK") { model.exportError = nil }
        } message: {
            Text(model.exportError ?? "")
        }
    }
}
