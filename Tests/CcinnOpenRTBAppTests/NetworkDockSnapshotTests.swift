import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// With `CCINN_DOCK_SNAPSHOTS=<dir>`: the Network log in the main window (bottom, right, collapsed) and in its own window,
/// in light and dark, written as PNGs to look at.
@MainActor
@Suite("Network dock snapshots", .serialized, .enabled(if: ProcessInfo.processInfo.environment["CCINN_DOCK_SNAPSHOTS"] != nil))
struct NetworkDockSnapshotTests {
    /// A window with its toolbar, off screen.
    @MainActor
    private final class ToolbarWindow {
        let window: NSWindow

        init(_ view: some View, size: CGSize, dark: Bool) {
            let controller = NSHostingController(rootView: view.frame(width: size.width, height: size.height))
            controller.sceneBridgingOptions = [.toolbars, .title]
            window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.setContentSize(size)
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            window.isReleasedWhenClosed = false
            window.orderFrontRegardless()
        }

        func png() throws -> Data {
            let view = try #require(window.contentView?.superview)
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }

        func close() {
            window.orderOut(nil)
            window.contentViewController = nil
        }
    }

    private struct MainWindow: View {
        let session: AdSession
        let client: ClientModel
        let sync: SyncModel
        let prebid: PrebidModel
        let log: NetworkLogModel
        let settings: NetworkPanelSettings

        var body: some View {
            let widths = MainPaneWidths.minimum(settings)
            HSplitView {
                SimulatorPane(session: session).frame(minWidth: widths.simulator, idealWidth: 880, maxWidth: .infinity, maxHeight: .infinity)
                InputPanel(session: session, client: client, sync: sync, prebid: prebid)
                    .frame(minWidth: widths.panel, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
            }
            .networkDock(log, settings: settings)
            .toolbar {
                MainToolbar(session: session)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private func write(_ name: String, _ window: ToolbarWindow) throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CCINN_DOCK_SNAPSHOTS"] ?? NSTemporaryDirectory(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try window.png().write(to: directory.appendingPathComponent(name + ".png"))
    }

    private func panel(_ surface: NetworkSurface) throws -> NetworkPanelSettings {
        let settings = NetworkPanelSettings(defaults: try #require(UserDefaults(suiteName: "ccinn-dock-\(UUID().uuidString)")))
        settings.override(surface)
        return settings
    }

    private func mainWindow(_ name: String, surface: NetworkSurface, size: CGSize = CGSize(width: 1500, height: 940), dark: Bool = false, busy: Bool = true,
                            configure: (NetworkLogFixture, NetworkPanelSettings) async -> Void = { _, _ in }) async throws {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html(
            "<body style='margin:0;background:linear-gradient(120deg,#0ea5e9,#6366f1);color:#fff;font:600 18px -apple-system;display:grid;place-items:center'>Spring sale</body>"))]))
        await harness.paste()
        harness.session.placement = .interstitial
        await harness.renderAndWait()
        let fixture = NetworkLogFixture()
        if busy { await fixture.populate() }
        let settings = try panel(surface)
        await configure(fixture, settings)
        NetworkPanelSettings.shared.override(surface)
        let sync = SyncModel(target: harness.session)
        let view = MainWindow(session: harness.session, client: ClientModel(target: harness.session), sync: sync, prebid: PrebidModel(target: harness.session),
                              log: fixture.log, settings: settings)
        let window = ToolbarWindow(view, size: size, dark: dark)
        defer { window.close() }
        try await Task.sleep(for: .seconds(2))
        try write(name, window)
    }

    @Test func dockedAtTheBottom() async throws {
        try await mainWindow("bottom-light", surface: .bottom)
        try await mainWindow("bottom-dark", surface: .bottom, dark: true)
        try await mainWindow("bottom-session", surface: .bottom) { fixture, _ in fixture.log.setThisRenderOnly(false, in: .dock) }
        try await mainWindow("bottom-detail", surface: .bottom) { fixture, settings in
            settings.setExtent(380, .bottom)
            fixture.log.selection = fixture.monitor.entries.last { $0.category == .error }?.id
        }
        try await mainWindow("bottom-empty", surface: .bottom, busy: false)
        try await mainWindow("bottom-collapsed", surface: .bottom) { _, settings in settings.isCollapsed = true }
        try await mainWindow("bottom-small", surface: .bottom, size: CGSize(width: 1100, height: 720))
        try await mainWindow("bottom-paused", surface: .bottom) { fixture, _ in
            fixture.log.followsLatest = false
            fixture.tracker(.event, "VAST mute", "https://track.example.com/mute")
            fixture.tracker(.event, "VAST unmute", "https://track.example.com/unmute")
        }
        try await mainWindow("bottom-unfolded", surface: .bottom) { fixture, _ in
            if let media = fixture.monitor.entries.last(where: \.isMedia) { fixture.log.setExpanded(true, media.id) }
            fixture.log.followsLatest = false
        }
        try await mainWindow("bottom-waterfall", surface: .bottom) { fixture, _ in fixture.log.layout = .waterfall }
        try await mainWindow("off", surface: .off)
    }

    @Test func dockedAtTheRight() async throws {
        try await mainWindow("right-light", surface: .right)
        try await mainWindow("right-dark", surface: .right, dark: true)
        try await mainWindow("right-detail", surface: .right) { fixture, _ in
            fixture.log.selection = fixture.monitor.entries.last { $0.category == .error }?.id
        }
        try await mainWindow("right-small", surface: .right, size: CGSize(width: 1100, height: 720))
        try await mainWindow("right-collapsed", surface: .right) { _, settings in settings.isCollapsed = true }
        try await mainWindow("right-empty", surface: .right, busy: false)
    }

    @Test func ownWindow() async throws {
        for (name, dark, width) in [("window-light", false, 1320.0), ("window-dark", true, 1320.0), ("window-narrow", false, 560.0)] {
            let fixture = NetworkLogFixture()
            await fixture.populate()
            let settings = try panel(.window)
            settings.setKeepsWindowOnTop(dark)
            if name == "window-light" { fixture.log.selection = fixture.monitor.entries.last { $0.category == .verification }?.id }
            let window = ToolbarWindow(NetworkMonitorView(model: fixture.log, settings: settings), size: CGSize(width: width, height: 680), dark: dark)
            defer { window.close() }
            try await Task.sleep(for: .seconds(2))
            try write(name, window)
        }
        let fixture = NetworkLogFixture()
        await fixture.populate()
        fixture.log.filter.failuresOnly = true
        let window = ToolbarWindow(NetworkMonitorView(model: fixture.log, settings: try panel(.window)), size: CGSize(width: 1320, height: 520), dark: false)
        defer { window.close() }
        try await Task.sleep(for: .seconds(2))
        try write("window-problems", window)
    }
}
