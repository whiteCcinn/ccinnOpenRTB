import AppKit
import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// Scenes. Owner: app-shell (main window), kit-network (Network window, updates).
struct CcinnOpenRTBApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("CcinnOpenRTB", id: "main") {
            MainWindowContent()
        }
        .defaultSize(width: 1500, height: 940)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            AppCommands()
            NetworkCommands()
            InputCommands()
            UpdateCommands()
        }

        AgentWindowScene()
        NetworkWindowScene()
        SettingsScene()
        SoftwareUpdateScene()
    }
}

/// The main windows that are opened for coding agents, one for each request: not with ⌘N, which opens the user's own.
struct AgentWindowScene: Scene {
    /// With the main windows' beginning: it is one.
    nonisolated static let windowID = "main-agent"

    var body: some Scene {
        WindowGroup("CcinnOpenRTB", id: Self.windowID, for: UUID.self) { request in
            MainWindowContent()
                .environment(\.agentWindowRequest, request.wrappedValue)
        }
        .defaultSize(width: 1500, height: 940)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commandsRemoved()
    }
}

/// The main window's content (its own view: one large scene expression is slow to type-check with Swift 6.2).
private struct MainWindowContent: View {
    private static let minimumWidth: CGFloat = 1100
    private static let minimumHeight: CGFloat = 720

    var body: some View {
        // Every argument given: `frame(minWidth:…)` with defaults is slow to resolve.
        MainView()
            .frame(minWidth: Self.minimumWidth, idealWidth: nil, maxWidth: nil, minHeight: Self.minimumHeight, idealHeight: nil, maxHeight: nil,
                   alignment: .center)
            .appAppearance()
            .presentsSoftwareUpdates()
            .networkLaunchSupport()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// What still runs when the app quits.
    var commands = CLIRunningCommands.shared

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSWindow.allowsAutomaticWindowTabbing = false
        UpdateController.shared.scheduleAutomaticCheck()
    }

    /// At once: a command that is asked to end would outlive the app, which is not there to end it after a while.
    func applicationWillTerminate(_ notification: Notification) { commands.endAll() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
