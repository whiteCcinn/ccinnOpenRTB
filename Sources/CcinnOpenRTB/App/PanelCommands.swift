import SwiftUI

/// The panel's tabs in the View menu (⌘1…), the one shown checked.
struct PanelCommands: Commands {
    @FocusedValue(\.inputPanelTab) private var tab

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            PanelTabItems(tab: tab)
            Divider()
        }
    }
}

private struct PanelTabItems: View {
    let tab: Binding<InputPanel.Tab>?

    var body: some View {
        ForEach(InputPanel.Tab.allCases) { item in
            Toggle(item.rawValue, isOn: Binding(get: { tab?.wrappedValue == item }, set: { _ in tab?.wrappedValue = item }))
                .keyboardShortcut(item.shortcut)
                .disabled(tab == nil)
        }
    }
}
