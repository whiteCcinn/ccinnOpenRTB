import SwiftUI

/// The Inspector's outline: open where it matters, with what the play on the device has fired marked on its trackers.
/// Arrow keys move and open, Return or a double click toggles, ⌘C copies a row's value.
struct InspectorOutlineView: View {
    let nodes: [InspectorNode]
    /// Asked here, not by the pane: what fired changes with every request, the outline itself does not.
    let currentFirings: () -> InspectorFirings?

    init(nodes: [InspectorNode], firings: @escaping @autoclosure () -> InspectorFirings?) {
        self.nodes = nodes
        currentFirings = firings
    }

    /// What the user opened and closed, for the next bid, tab and window (outside a scene it keeps nothing).
    @SceneStorage("inspector.expansion") private var storedExpansion = InspectorExpansion()
    @State private var expansion = InspectorExpansion()
    @State private var selection: String?

    var body: some View {
        let firings = currentFirings()
        let rows = InspectorOutline.rows(nodes, expansion: expansion, firings: firings)
        VStack(spacing: 0) {
            InspectorSummaryBar(tally: rows.filter { $0.depth == 0 }.map(\.tally).reduce(InspectorOutline.Tally(), +), firings: firings, canReset: expansion != InspectorExpansion(), open: { setAll(open: $0) },
                                reset: { expansion.reset() })
            Divider()
            List(rows, selection: $selection) { row in
                InspectorOutlineRow(row: row, showsFirings: firings != nil) { expansion.toggle(row.node) }
                    .listRowSeparator(.hidden)
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: String.self) { ids in
                menu(for: rows.first { ids.contains($0.id) })
            } primaryAction: { ids in
                if let row = rows.first(where: { ids.contains($0.id) }) { toggle(row) }
            }
            .onKeyPress(.rightArrow) { arrow(open: true, rows) }
            .onKeyPress(.leftArrow) { arrow(open: false, rows) }
            .onKeyPress(.return) {
                guard let row = rows.first(where: { $0.id == selection }) else { return .ignored }
                toggle(row)
                return .handled
            }
            .onCopyCommand { copied(rows) }
        }
        .onAppear { expansion = storedExpansion }
        .onChange(of: expansion) { _, expansion in storedExpansion = expansion }
    }

    private func toggle(_ row: InspectorOutline.Row) {
        if row.isOpen != nil { expansion.toggle(row.node) }
    }

    private func setAll(open isOpen: Bool) {
        expansion.setAll(nodes, open: isOpen)
    }

    /// → opens, ← closes, or goes up to the parent.
    private func arrow(open isOpen: Bool, _ rows: [InspectorOutline.Row]) -> KeyPress.Result {
        guard let row = rows.first(where: { $0.id == selection }) else { return .ignored }
        if let wasOpen = row.isOpen, wasOpen != isOpen {
            expansion.set(row.node, open: isOpen)
        } else if !isOpen, let parent = InspectorOutline.parent(of: row.id, in: rows) {
            selection = parent.id
        }
        return .handled
    }

    private func copied(_ rows: [InspectorOutline.Row]) -> [NSItemProvider] {
        guard let node = rows.first(where: { $0.id == selection })?.node else { return [] }
        return [NSItemProvider(object: (node.tracker?.template ?? node.detail ?? node.title) as NSString)]
    }

    @ViewBuilder private func menu(for row: InspectorOutline.Row?) -> some View {
        if let node = row?.node {
            if let tracker = node.tracker {
                Button("Copy URL") { Pasteboard.copy(tracker.template) }
            } else if let detail = node.detail {
                Button("Copy Value") { Pasteboard.copy(detail) }
            }
            Button("Copy Title") { Pasteboard.copy(node.title) }
            if node.children != nil {
                Divider()
                Button("Open Everything in It") { expansion.setAll([node], open: true) }
                Button("Close Everything in It") { expansion.setAll([node], open: false) }
            }
        }
    }
}

/// How many of the bid's trackers have fired, and opening or closing everything.
private struct InspectorSummaryBar: View {
    let tally: InspectorOutline.Tally
    let firings: InspectorFirings?
    let canReset: Bool
    let open: (Bool) -> Void
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(InspectorSummary.text(tally, firings: firings))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            button("Open everything", "rectangle.expand.vertical") { open(true) }
            button("Close everything", "rectangle.compress.vertical") { open(false) }
            button("Open what matters", "arrow.uturn.backward", action: reset).disabled(!canReset)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private func button(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .help(label)
            .accessibilityLabel(label)
    }
}

/// The summary's words (pure).
enum InspectorSummary {
    static func text(_ tally: InspectorOutline.Tally, firings: InspectorFirings?) -> String {
        guard tally.total > 0 else { return "No trackers" }
        let trackers = tally.total == 1 ? "1 tracker" : "\(tally.total) trackers"
        guard let firings else { return trackers + " · render the bid to see which fire" }
        return "\(firings.play): \(tally.fired) of \(trackers) fired"
    }

    /// `recorded`, `sent ×2`.
    static func badge(_ tally: InspectorOutline.Tally) -> String? {
        guard let worst = tally.worst, tally.fired > 0 else { return nil }
        return worst.word + (tally.requests > 1 ? " ×\(tally.requests)" : "")
    }
}

private struct InspectorOutlineRow: View {
    let row: InspectorOutline.Row
    let showsFirings: Bool
    let toggle: () -> Void

    private static let indent: CGFloat = 14

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            disclosure
            Image(systemName: row.node.symbol)
                .font(.caption)
                .foregroundStyle(Theme.accent)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(row.node.title)
                .fontWeight(row.isOpen == nil ? .regular : .semibold)
                .lineLimit(1)
                .layoutPriority(1)
            if let detail = row.node.detail, !detail.isEmpty {
                Text(detail)
                    .font(Theme.monospacedSmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if showsFirings { InspectorFiredMark(row: row) }
        }
        .padding(.leading, CGFloat(row.depth) * Self.indent)
        .help(row.node.detail ?? row.node.title)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: row.isOpen == true ? "Close" : "Open") { if row.isOpen != nil { toggle() } }
    }

    @ViewBuilder private var disclosure: some View {
        if let isOpen = row.isOpen {
            Button(action: toggle) {
                DisclosureMark(isOpen: isOpen).frame(width: 16, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Close" : "Open")
        } else {
            Color.clear.frame(width: 16, height: 1)
        }
    }
}

/// A tracker's outcome, or how many of a closed row's trackers have fired.
private struct InspectorFiredMark: View {
    let row: InspectorOutline.Row

    var body: some View {
        if row.node.tracker != nil, row.isOpen == nil {
            if let badge = InspectorSummary.badge(row.tally), let worst = row.tally.worst {
                Badge(text: badge, color: TimelineStyle.color(for: worst), systemImage: TimelineStyle.symbol(for: worst))
            } else {
                Text("not fired").font(.caption2).foregroundStyle(.tertiary).fixedSize()
            }
        } else if row.isOpen == false, row.tally.total > 0 {
            Text("\(row.tally.fired) of \(row.tally.total) fired")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(row.tally.worst.map { TimelineStyle.color(for: $0) } ?? Color.secondary)
                .fixedSize()
        }
    }
}
