import CcinnOpenRTBKit
import SwiftUI

/// The Network window (Window ▸ Network, ⌥⌘N). It shows the focused main window's log (`NetworkRegistry`).
struct NetworkWindowScene: Scene {
    static let windowID = "network"

    var body: some Scene {
        Window("Network", id: Self.windowID) {
            NetworkWindowView()
                .appAppearance()
        }
        .defaultSize(width: 1320, height: 680)
        .keyboardShortcut("n", modifiers: [.command, .option])
    }
}

extension OpenWindowAction {
    /// Opens the Network window.
    @MainActor
    func openNetworkWindow() {
        callAsFunction(id: NetworkWindowScene.windowID)
    }
}
