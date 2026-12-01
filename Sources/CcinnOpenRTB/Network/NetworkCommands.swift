import SwiftUI

/// The Network menu: the log's place, and Keep on Top.
struct NetworkCommands: Commands {
    var settings = NetworkPanelSettings.shared

    var body: some Commands {
        CommandMenu("Network") {
            NetworkToggleItem(settings: settings)
            Divider()
            NetworkSurfaceItems(settings: settings, hasShortcuts: true)
        }
    }
}

private struct NetworkToggleItem: View {
    let settings: NetworkPanelSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(settings.surface == .off ? "Show Network Log" : "Hide Network Log") { openWindow.toggleNetworkLog(settings) }
            .keyboardShortcut("n", modifiers: [.command, .control])
    }
}

/// Where the log goes, and whether its window stays on top: the menu bar's, the toolbar button's and the dock's items.
struct NetworkSurfaceItems: View {
    let settings: NetworkPanelSettings
    /// The menu bar's items only: a shortcut belongs to one item.
    var hasShortcuts = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Picker("Show Network Log", selection: selection) {
            ForEach(NetworkSurface.shown) { surface in
                Label(surface.title, systemImage: surface.systemImage).tag(surface)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        Toggle("Keep Window on Top", isOn: keepsOnTop)
            .keyboardShortcut(hasShortcuts ? KeyboardShortcut("t", modifiers: [.command, .control]) : nil)
    }

    private var selection: Binding<NetworkSurface> {
        Binding(get: { settings.surface }, set: { openWindow.showNetworkLog($0, settings) })
    }

    private var keepsOnTop: Binding<Bool> {
        Binding(get: { settings.keepsWindowOnTop }, set: { openWindow.keepNetworkWindowOnTop($0, settings) })
    }
}

extension OpenWindowAction {
    @MainActor
    func showNetworkLog(_ surface: NetworkSurface, _ settings: NetworkPanelSettings) {
        settings.choose(surface)
        if surface == .window { openNetworkWindow() }
    }

    /// Shows the log where it was last, or hides it. A Network window behind another one comes forward instead.
    @MainActor
    func toggleNetworkLog(_ settings: NetworkPanelSettings) {
        if settings.surface == .window, settings.isWindowCovered {
            openNetworkWindow()
            return
        }
        settings.toggle()
        if settings.surface == .window { openNetworkWindow() }
    }

    @MainActor
    func keepNetworkWindowOnTop(_ keeps: Bool, _ settings: NetworkPanelSettings) {
        let wasShown = settings.surface == .window
        settings.setKeepsWindowOnTop(keeps)
        if keeps, !wasShown { openNetworkWindow() }
    }
}

/// The main toolbar's Network button: a click shows the log where it was last, or hides it; its menu moves it.
struct NetworkToolbarButton: View {
    var settings = NetworkPanelSettings.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Menu {
            NetworkSurfaceItems(settings: settings)
            if settings.surface != .off {
                Divider()
                Button("Hide Network Log") { settings.choose(.off) }
            }
        } label: {
            Label("Network", systemImage: "antenna.radiowaves.left.and.right")
                .foregroundStyle(settings.surface == .off ? Color.primary : Theme.accent)
        } primaryAction: {
            openWindow.toggleNetworkLog(settings)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .help(settings.surface == .off ? "Show the Network log: \(settings.preferred.title.lowercased()) (⌃⌘N)" : "Hide the Network log (⌃⌘N)")
        .accessibilityLabel("Network log")
        .accessibilityValue(settings.surface.title)
    }
}

/// Moves the log, from its own header.
struct NetworkSurfaceButton: View {
    let settings: NetworkPanelSettings

    var body: some View {
        Menu {
            NetworkSurfaceItems(settings: settings)
        } label: {
            Image(systemName: settings.surface.systemImage)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 24)
        .help("Move the Network log: bottom, right or a separate window")
        .accessibilityLabel("Move the Network log")
    }
}
