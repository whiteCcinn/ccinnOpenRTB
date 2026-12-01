import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// Cells shared by the list, the tree and the waterfall.
enum NetworkCells {
    static func sequence(_ entry: NetworkEntry) -> some View {
        Text("\(entry.sequence)").monospacedDigit().foregroundStyle(.secondary)
    }

    static func time(_ elapsed: NetworkElapsed) -> some View {
        Text(NetworkPresentation.elapsed(elapsed))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .help(NetworkPresentation.exactElapsed(elapsed))
    }

    static func url(_ entry: NetworkEntry) -> some View {
        HStack(spacing: 4) {
            if entry.isRedirectHop {
                Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary).imageScale(.small)
            }
            if entry.isScript {
                Image(systemName: "curlybraces").foregroundStyle(.secondary).imageScale(.small).help("Script tracker")
            }
            if !entry.unknownMacros.isEmpty {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warning).imageScale(.small)
                    .help("Unknown macros: \(entry.unknownMacros.joined(separator: ", "))")
            }
            Text(URLText.hostAndPath(entry.url))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(entry.url)
        }
    }

    /// The Mode cell already says "Blocked", so the narrow Status column shows a dash for it.
    static func statusText(_ row: NetworkRequestRow) -> (text: String, color: NSColor) {
        let state = NetworkPresentation.state(of: row)
        let isFile = row.media != nil && !row.isExpanded
        if row.entry.isPlayerCancelled, !isFile { return (Theme.statusText(for: row.entry), .secondaryLabelColor) }
        if state == .blocked { return ("—", .secondaryLabelColor) }
        if row.findings.contains(.notSent) { return ("not sent", NSColor(Theme.problem)) }
        return (Theme.statusText(for: state), NSColor(Theme.color(for: state)))
    }

    static func status(_ row: NetworkRequestRow) -> some View {
        let status = statusText(row)
        return Text(status.text).monospacedDigit().fontWeight(row.findings.isAboutOutcome ? .semibold : .regular).foregroundStyle(Color(nsColor: status.color))
    }

    static func status(_ entry: NetworkEntry) -> some View {
        Text(entry.state == .blocked ? "—" : Theme.statusText(for: entry))
            .monospacedDigit()
            .foregroundStyle(entry.isPlayerCancelled ? Color.secondary : Theme.color(for: entry.state))
            .help(failureMessage(entry) ?? entry.note ?? "")
    }

    static func duration(_ entry: NetworkEntry) -> some View {
        Text(entry.state == .pending ? "…" : Format.duration(seconds: entry.duration))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }

    static func failureMessage(_ entry: NetworkEntry) -> String? {
        if case let .failed(message) = entry.state { return message }
        return nil
    }

    /// A compact row's tooltip: what its columns would show, and what is wrong.
    static func help(_ row: NetworkRequestRow) -> String {
        [NetworkPresentation.findings(row), row.entry.url, "#\(row.entry.sequence) · \(row.entry.delivery.label) · \(row.entry.source)",
         NetworkPresentation.exactElapsed(row.elapsed)].compactMap { $0 }.joined(separator: "\n")
    }
}

/// What can be copied of the chosen requests. No text: it cannot be copied (the request's body was not kept).
struct NetworkCopyAction: Identifiable {
    let title: String
    let text: String?

    var id: String { title }

    static func actions(for entries: [NetworkEntry], body: (UUID) -> Data?) -> [NetworkCopyAction] {
        guard !entries.isEmpty else { return [NetworkCopyAction(title: "Copy URL", text: nil)] }
        let commands = entries.map { NetworkPresentation.curl(for: $0, body: body($0.id)) }
        var actions = [NetworkCopyAction(title: entries.count > 1 ? "Copy URLs" : "Copy URL", text: entries.map(\.url).joined(separator: "\n")),
                       NetworkCopyAction(title: "Copy as curl",
                                         text: commands.contains(nil) ? nil : commands.compactMap { $0 }.joined(separator: "\n"))]
        if entries.count == 1, let entry = entries.first, entry.template != entry.url {
            actions.append(NetworkCopyAction(title: "Copy Template", text: entry.template))
        }
        return actions
    }
}

/// Copy URL / Copy as curl for the selected rows of the tree and the waterfall.
@MainActor
struct NetworkContextMenu: View {
    let ids: Set<UUID>
    let entries: [NetworkEntry]
    @Environment(\.shownNetworkMonitor) private var monitor

    var body: some View {
        ForEach(NetworkCopyAction.actions(for: entries.filter { ids.contains($0.id) }, body: { monitor?.requestBody(for: $0) })) { action in
            Button(action.title) { action.text.map(Pasteboard.copy) }
                .disabled(action.text == nil)
        }
    }
}

extension EnvironmentValues {
    /// The monitor whose entries the Network log shows (its request bodies, for Copy as curl).
    @Entry var shownNetworkMonitor: NetworkMonitor?
}

/// The relationship tree: wrapper chains, redirects, win-notice markup → creative loads, click → navigation.
struct NetworkTreeView: View {
    let entries: [NetworkEntry]
    let timeline: NetworkTimeline
    @Binding var selection: UUID?
    let followTail: Bool

    var body: some View {
        let nodes = NetworkTree.build(entries)
        ScrollViewReader { proxy in
            Table(nodes, children: \.children, selection: $selection) {
                TableColumn("Request") { node in
                    HStack(spacing: 6) {
                        NetworkCells.sequence(node.entry)
                        RequestCategoryBadge(entry: node.entry)
                        Text(node.entry.trigger).lineLimit(1)
                    }
                    .help(node.entry.source)
                }
                .width(min: 180, ideal: 250)
                TableColumn("Time") { NetworkCells.time(timeline.elapsed(of: $0.entry)) }.width(min: 52, ideal: 66, max: 110)
                TableColumn("URL") { NetworkCells.url($0.entry) }.width(min: 100, ideal: 170)
                TableColumn("Mode") { DeliveryBadge(delivery: $0.entry.delivery) }.width(min: 70, ideal: 88, max: 120)
                TableColumn("Status") { NetworkCells.status($0.entry) }.width(min: 40, ideal: 52, max: 90)
                TableColumn("Duration") { NetworkCells.duration($0.entry) }.width(min: 48, ideal: 62, max: 100)
            }
            .contextMenu(forSelectionType: UUID.self) { ids in
                NetworkContextMenu(ids: ids, entries: entries)
            }
            .onChange(of: nodes.last?.id) { _, last in
                guard followTail, let last else { return }
                proxy.scrollTo(last, anchor: .bottom)
            }
        }
    }
}

/// Bars on a shared time axis, one row per request in sequence order.
struct NetworkWaterfallView: View {
    let entries: [NetworkEntry]
    @Binding var selection: UUID?
    let followTail: Bool

    private static let labelWidth: CGFloat = 250
    private static let rowHeight: CGFloat = 22

    var body: some View {
        let hasPending = entries.contains { $0.state == .pending }
        TimelineView(.periodic(from: .now, by: hasPending ? 0.25 : 3_600)) { context in
            let layout = WaterfallLayout.compute(entries, now: context.date)
            VStack(spacing: 0) {
                header(layout)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(zip(entries, layout.bars)), id: \.0.id) { entry, bar in
                                row(entry, bar: bar, layout: layout)
                                    .id(entry.id)
                            }
                        }
                    }
                    .onChange(of: entries.last?.id) { _, last in
                        guard followTail, let last else { return }
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func header(_ layout: WaterfallLayout) -> some View {
        HStack(spacing: 0) {
            Text("Request").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .frame(width: Self.labelWidth, alignment: .leading)
                .padding(.leading, 8)
            GeometryReader { geometry in
                ForEach(layout.ticks(), id: \.self) { tick in
                    Text(tick == 0 ? "0" : Format.duration(seconds: tick))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: geometry.size.width * tick / layout.span + 2, y: 4)
                }
            }
        }
        .frame(height: 22)
    }

    private func row(_ entry: NetworkEntry, bar: WaterfallLayout.Bar, layout: WaterfallLayout) -> some View {
        let selected = selection == entry.id
        let color = Theme.color(for: entry.category)
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("\(entry.sequence)").monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                Image(systemName: Theme.icon(for: entry.category)).foregroundStyle(color).frame(width: 14)
                Text(entry.trigger).lineLimit(1)
                Text(URLText.host(entry.url) ?? "").lineLimit(1).foregroundStyle(.secondary)
            }
            .font(.caption)
            .frame(width: Self.labelWidth, alignment: .leading)
            .padding(.leading, 4)
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    ForEach(layout.ticks(), id: \.self) { tick in
                        Rectangle().fill(.separator.opacity(0.35)).frame(width: 0.5)
                            .offset(x: width * tick / layout.span)
                    }
                    let start = width * bar.start
                    let length = width * bar.length
                    if length < 3 {
                        Image(systemName: entry.state == .simulated || entry.state == .blocked ? "diamond" : "diamond.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(color)
                            .offset(x: max(0, start - 4))
                    } else {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(color.opacity(bar.isOpen ? 0.45 : 0.85))
                            .frame(width: length, height: 10)
                            .offset(x: start)
                    }
                    if entry.state == .pending || entry.duration != nil {
                        Text(entry.state == .pending ? "…" : Format.duration(seconds: entry.duration))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .offset(x: min(width - 50, start + max(length, 6) + 4))
                    }
                }
                .frame(height: Self.rowHeight)
            }
        }
        .frame(height: Self.rowHeight)
        .background(selected ? Theme.accent.opacity(0.18) : (entry.sequence.isMultiple(of: 2) ? Color.primary.opacity(0.025) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { selection = entry.id }
        .contextMenu { NetworkContextMenu(ids: [entry.id], entries: [entry]) }
        .help("\(entry.trigger) · \(entry.url)")
    }
}
