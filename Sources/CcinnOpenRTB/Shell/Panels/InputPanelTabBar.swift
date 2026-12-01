import SwiftUI

/// The panel's tabs, each as wide as its name (a segmented control's are all as wide as the widest, which does not fit the
/// panel's usual width): smaller in a narrow panel, symbols where not even that fits. Never a pop-up, which hides where
/// else there is to go. ⌘1… in the View menu (`PanelCommands`).
struct InputPanelTabBar: View {
    @Binding var tab: InputPanel.Tab

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(InputPanelTabMetrics.all, id: \.self) { InputPanelTabRow(tab: $tab, metrics: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Panel")
        .focusedSceneValue(\.inputPanelTab, $tab)
    }
}

/// How large the tabs are drawn, from the most comfortable on.
struct InputPanelTabMetrics: Hashable {
    var pointSize: CGFloat
    var padding: CGFloat
    var showsSymbols = false

    static let all = [InputPanelTabMetrics(pointSize: 13, padding: 10), InputPanelTabMetrics(pointSize: 12, padding: 7),
                      InputPanelTabMetrics(pointSize: 11, padding: 4.5), InputPanelTabMetrics(pointSize: 13, padding: 6, showsSymbols: true),
                      InputPanelTabMetrics(pointSize: 11, padding: 2, showsSymbols: true)]
}

struct InputPanelTabRow: View {
    @Binding var tab: InputPanel.Tab
    let metrics: InputPanelTabMetrics

    var body: some View {
        HStack(spacing: 1) {
            ForEach(InputPanel.Tab.allCases) { item in
                InputPanelTabButton(item: item, isSelected: item == tab, metrics: metrics) { tab = item }
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct InputPanelTabButton: View {
    let item: InputPanel.Tab
    let isSelected: Bool
    let metrics: InputPanelTabMetrics
    let select: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: select) {
            label
                .font(.system(size: metrics.pointSize, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, metrics.padding)
                .frame(height: 22)
                .background(shape.fill(ground))
                .shadow(color: .black.opacity(isSelected && scheme == .light ? 0.14 : 0), radius: 1, y: 0.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(item.hint)
        .accessibilityLabel(item.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A name is as wide selected as not, so the tabs do not move under the pointer.
    @ViewBuilder private var label: some View {
        if metrics.showsSymbols {
            Image(systemName: item.systemImage).frame(width: metrics.pointSize * 1.7)
        } else {
            ZStack {
                Text(item.rawValue).fontWeight(.semibold).hidden()
                Text(item.rawValue)
            }
        }
    }

    private var ground: Color {
        if isSelected { return scheme == .dark ? Color.white.opacity(0.18) : Color.white }
        return Color.primary.opacity(isHovered ? 0.06 : 0)
    }
}

extension InputPanel.Tab {
    var systemImage: String {
        switch self {
        case .client: "paperplane"
        case .sync: "link"
        case .prebid: "hammer"
        case .response: "tray.and.arrow.down"
        case .request: "tray.and.arrow.up"
        case .inspector: "doc.text.magnifyingglass"
        case .macros: "curlybraces"
        case .log: "list.bullet.rectangle"
        }
    }

    /// Its place among the tabs is its key: ⌘1 the first, ⌘9 the last there is a key for.
    var shortcut: KeyboardShortcut? {
        guard let index = Self.allCases.firstIndex(of: self), index < 9, let key = "\(index + 1)".first else { return nil }
        return KeyboardShortcut(KeyEquivalent(key), modifiers: .command)
    }

    /// "Response (⌘4)".
    var hint: String {
        rawValue + (shortcut.map { " (⌘\($0.key.character))" } ?? "")
    }
}

extension FocusedValues {
    /// The tab the focused main window's panel shows (menu commands).
    @Entry var inputPanelTab: Binding<InputPanel.Tab>?
}
