import AppKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB
@testable import CcinnOpenRTBKit

/// Where the Network log shows: one place at a time, remembered for the app.
@MainActor
@Suite("Network surface")
struct NetworkSurfaceTests {
    private func defaults() throws -> UserDefaults { try #require(UserDefaults(suiteName: "ccinn-surface-\(UUID().uuidString)")) }

    @Test func theButtonTogglesTheLastPlaceChosen() throws {
        let defaults = try defaults()
        let settings = NetworkPanelSettings(defaults: defaults)
        #expect(settings.surface == .off && settings.preferred == .bottom, "before any choice: docked under the ad")
        settings.toggle()
        #expect(settings.surface == .bottom)
        settings.choose(.right)
        settings.toggle()
        #expect(settings.surface == .off && settings.preferred == .right)
        settings.toggle()
        #expect(settings.surface == .right)
        settings.choose(.window)
        settings.toggle()
        settings.toggle()
        #expect(settings.surface == .window)
    }

    @Test func thePlaceIsRemembered() throws {
        let defaults = try defaults()
        let settings = NetworkPanelSettings(defaults: defaults)
        settings.choose(.right)
        settings.isCollapsed = true
        settings.setExtent(512, .right)
        settings.commitExtent(.right)
        settings.setExtent(999, .bottom)
        let again = NetworkPanelSettings(defaults: defaults)
        #expect(again.surface == .right && again.isCollapsed)
        #expect(again.extent(.right) == 512)
        #expect(again.extent(.bottom) == nil, "a size still being dragged is not kept")
        settings.choose(.off)
        #expect(NetworkPanelSettings(defaults: defaults).preferred == .right)
        again.resetExtent(.right)
        #expect(NetworkPanelSettings(defaults: defaults).extent(.right) == nil)
    }

    @Test func unreadableSettingsFallBack() throws {
        let defaults = try defaults()
        defaults.set("somewhere", forKey: NetworkPanelSettings.Key.surface)
        defaults.set("off", forKey: NetworkPanelSettings.Key.preferred)
        defaults.set(Double.infinity, forKey: NetworkPanelSettings.Key.extent(.bottom))
        defaults.set(-4.0, forKey: NetworkPanelSettings.Key.extent(.right))
        let settings = NetworkPanelSettings(defaults: defaults)
        #expect(settings.surface == .off && settings.preferred == .bottom)
        for edge in NetworkDockEdge.allCases { #expect(settings.extent(edge) == nil) }
        settings.setExtent(.nan, .bottom)
        #expect(settings.extent(.bottom) == nil)
    }

    /// The window opens and closes by itself too (⌥⌘N, its close button): the setting follows. A dock that takes its place
    /// closes it, and stays.
    @Test func theWindowsOwnOpeningAndClosingAreFollowed() throws {
        let settings = NetworkPanelSettings(defaults: try defaults())
        settings.choose(.bottom)
        settings.windowDidOpen()
        #expect(settings.surface == .window && settings.preferred == .window)
        settings.choose(.right)
        settings.windowDidClose()
        #expect(settings.surface == .right)
        settings.windowDidOpen()
        settings.windowDidClose()
        #expect(settings.surface == .off && settings.preferred == .window)
    }

    /// Quitting closes the window: the next launch opens it again. The user closing it is remembered.
    @Test func quittingIsNotClosingTheWindow() async throws {
        let defaults = try defaults()
        let quitting = NetworkPanelSettings(defaults: defaults, closeSettles: .seconds(3_600))
        quitting.choose(.window)
        quitting.windowDidClose()
        #expect(quitting.surface == .off)
        #expect(NetworkPanelSettings(defaults: defaults).reopensWindow())
        let staying = NetworkPanelSettings(defaults: defaults, closeSettles: .milliseconds(1))
        staying.windowDidClose()
        #expect(await Wait.until(timeout: .seconds(60)) { NetworkPanelSettings(defaults: defaults).surface == .off })
        // Closed, and shown elsewhere before that was remembered: that is what counts.
        staying.choose(.window)
        staying.windowDidClose()
        staying.choose(.right)
        try await Task.sleep(for: .milliseconds(50))
        #expect(NetworkPanelSettings(defaults: defaults).surface == .right)
    }

    @Test func theLastLaunchsWindowOpensAgainOnce() throws {
        let defaults = try defaults()
        NetworkPanelSettings(defaults: defaults).choose(.window)
        let settings = NetworkPanelSettings(defaults: defaults)
        #expect(settings.reopensWindow())
        #expect(!settings.reopensWindow(), "a second main window does not")
        NetworkPanelSettings(defaults: defaults).choose(.bottom)
        #expect(!NetworkPanelSettings(defaults: defaults).reopensWindow())
    }

    @Test func keepOnTopIsRememberedAndMovesTheLogToItsWindow() throws {
        let defaults = try defaults()
        let settings = NetworkPanelSettings(defaults: defaults)
        settings.choose(.bottom)
        settings.setKeepsWindowOnTop(true)
        #expect(settings.surface == .window && settings.keepsWindowOnTop)
        settings.choose(.bottom)
        #expect(settings.keepsWindowOnTop, "docked meanwhile: the window floats when it is back")
        #expect(NetworkPanelSettings(defaults: defaults).keepsWindowOnTop)
        settings.setKeepsWindowOnTop(false)
        #expect(settings.surface == .bottom, "letting go moves nothing")
        #expect(!NetworkPanelSettings(defaults: defaults).keepsWindowOnTop)
    }

    @Test func launchArgumentsAreForOneRun() throws {
        let defaults = try defaults()
        let settings = NetworkPanelSettings(defaults: defaults)
        settings.override(.right)
        #expect(settings.surface == .right)
        #expect(NetworkPanelSettings(defaults: defaults).surface == .off)
    }

    @Test func choosingADockUnfoldsIt() throws {
        let settings = NetworkPanelSettings(defaults: try defaults())
        settings.isCollapsed = true
        settings.choose(.bottom)
        #expect(!settings.isCollapsed)
    }
}

/// The dock's size: what the content needs comes first, and the main window's minimum is enough for both.
@Suite("Network dock geometry")
struct NetworkDockGeometryTests {
    private typealias Geometry = NetworkDockGeometry
    private static let smallestWindow = CGSize(width: 1_100, height: 720)

    @Test(arguments: NetworkDockEdge.allCases, [-1, 0, 100, 300, 420, 5_000, CGFloat.infinity, .nan] as [CGFloat])
    func theContentAndTheDockFillTheWindow(edge: NetworkDockEdge, extent: CGFloat) {
        for size in [Self.smallestWindow, CGSize(width: 1_500, height: 940), CGSize(width: 3_000, height: 2_000)] {
            for collapsed in [false, true] {
                let geometry = Geometry(size: size, edge: edge, extent: extent, isCollapsed: collapsed)
                let union = geometry.content.union(geometry.divider).union(geometry.dock)
                #expect(union == CGRect(origin: .zero, size: size))
                #expect(!geometry.content.intersects(geometry.dock) && !geometry.content.insetBy(dx: 0.01, dy: 0.01).intersects(geometry.divider))
                let content = edge == .bottom ? geometry.content.height : geometry.content.width
                let dock = edge == .bottom ? geometry.dock.height : geometry.dock.width
                #expect(content >= Geometry.minimumContent(edge), "the ad stays usable")
                #expect(dock >= (collapsed ? Geometry.collapsedHeight : Geometry.minimumExtent(edge)))
            }
        }
    }

    @Test func theSmallestWindowHoldsBothPanesAndTheDock() {
        #expect(Geometry.narrowSimulatorWidth + Geometry.narrowPanelWidth + 10 <= Geometry.minimumContent(.right))
        #expect(Geometry.minimumContent(.right) + Geometry.minimumExtent(.right) + Geometry.dividerThickness <= Self.smallestWindow.width)
        #expect(Geometry.minimumContent(.bottom) + Geometry.minimumExtent(.bottom) + Geometry.dividerThickness <= Self.smallestWindow.height)
    }

    /// Nothing chosen: about a third, within the limits.
    @Test func theDefaultLeavesTheDeviceMostOfTheWindow() {
        for edge in NetworkDockEdge.allCases {
            for length in [720, 940, 1_100, 1_500, 2_400] as [CGFloat] where edge == .bottom || length >= 1_100 {
                let extent = Geometry.clamped(nil, edge: edge, available: length)
                #expect(extent >= Geometry.minimumExtent(edge) && extent <= length * 0.36, "\(edge) \(length): \(extent)")
            }
        }
    }

    /// Smaller than any window can be: still no negative size, and both keep something.
    @Test func tinySizesAreSafe() {
        for edge in NetworkDockEdge.allCases {
            for length in [0, 1, 40, 200] as [CGFloat] {
                let geometry = Geometry(size: CGSize(width: length, height: length), edge: edge, extent: 300, isCollapsed: false)
                #expect(geometry.content.width >= 0 && geometry.content.height >= 0 && geometry.dock.width >= 0 && geometry.dock.height >= 0)
            }
        }
        #expect(Geometry.clamped(300, edge: .bottom, available: .nan) == 0)
    }
}

/// The Network window floats above the app's other windows, never over their sheets, and is let go as it was.
@MainActor
@Suite("Keep on top", .serialized)
struct WindowPinTests {
    /// A window whose sheet, and whose being full screen, the test decides.
    private final class FakeWindow: NSWindow {
        var shownSheet: NSWindow?
        var isFullScreen = false
        override var attachedSheet: NSWindow? { shownSheet }
        /// Off screen, where the test puts it.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override var styleMask: NSWindow.StyleMask {
            get { isFullScreen ? super.styleMask.union(.fullScreen) : super.styleMask }
            set { super.styleMask = newValue }
        }
    }

    private func window() -> FakeWindow {
        let window = FakeWindow(contentRect: NSRect(x: -9_000, y: -9_000, width: 200, height: 100), styleMask: [.titled, .resizable], backing: .buffered,
                                defer: false)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        return window
    }

    private func post(_ name: Notification.Name, _ window: NSWindow) { NotificationCenter.default.post(name: name, object: window) }

    @Test func itFloatsEverywhereAndIsLetGoAsItWas() {
        let window = window()
        let pin = WindowPin { [window] }
        pin.attach(to: window)
        #expect(window.level == .normal)
        pin.setPinned(true)
        #expect(window.level == .floating)
        #expect(window.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]), "over full-screen windows too")
        #expect(!window.collectionBehavior.contains(.fullScreenPrimary), "AppKit takes one of the two")
        pin.setPinned(true)
        pin.setPinned(false)
        #expect(window.level == .normal && window.collectionBehavior == [.fullScreenPrimary])
    }

    /// The Real-mode confirmation and alerts are sheets of the main window: a floating window would hide them.
    @Test func sheetsOfOtherWindowsAreNeverBehindIt() {
        let network = window(), main = window(), other = window()
        let pin = WindowPin { [network, main, other] }
        pin.attach(to: network)
        pin.setPinned(true)
        defer { pin.detach() }
        post(NSWindow.willBeginSheetNotification, main)
        #expect(network.level == .normal)
        main.shownSheet = window()
        // Asked again meanwhile (a toggle, another sheet): still down.
        pin.setPinned(false)
        pin.setPinned(true)
        #expect(network.level == .normal)
        post(NSWindow.willBeginSheetNotification, other)
        other.shownSheet = window()
        other.shownSheet = nil
        post(NSWindow.didEndSheetNotification, other)
        #expect(network.level == .normal, "the main window's is still up")
        main.shownSheet = nil
        post(NSWindow.didEndSheetNotification, main)
        #expect(network.level == .floating)
        // Its own sheet (Could not export) is above it anyway.
        post(NSWindow.willBeginSheetNotification, network)
        #expect(network.level == .floating)
    }

    @Test func notPinnedNothingMoves() {
        let network = window(), main = window()
        let pin = WindowPin { [network, main] }
        pin.attach(to: network)
        defer { pin.detach() }
        post(NSWindow.willBeginSheetNotification, main)
        post(NSWindow.didEndSheetNotification, main)
        #expect(network.level == .normal && network.collectionBehavior == [.fullScreenPrimary])
    }

    /// AppKit owns a full-screen window: pinning waits until it leaves.
    @Test func fullScreenDefersIt() {
        let window = window()
        window.isFullScreen = true
        let pin = WindowPin { [window] }
        pin.attach(to: window)
        defer { pin.detach() }
        pin.setPinned(true)
        #expect(window.level == .normal && pin.isDeferred)
        window.isFullScreen = false
        post(NSWindow.didExitFullScreenNotification, window)
        #expect(window.level == .floating && !pin.isDeferred)
    }

    @Test func closingIsReportedAndDetachingLetsGo() {
        let network = window(), main = window()
        let pin = WindowPin { [network, main] }
        var closed = 0
        pin.onClose = { closed += 1 }
        pin.attach(to: network)
        pin.setPinned(true)
        post(NSWindow.willCloseNotification, main)
        #expect(closed == 0)
        post(NSWindow.willCloseNotification, network)
        #expect(closed == 1)
        pin.detach()
        #expect(network.level == .normal && network.collectionBehavior == [.fullScreenPrimary])
        post(NSWindow.willCloseNotification, network)
        #expect(closed == 1)
    }

    /// The Network button brings a window that is behind another one forward, instead of hiding what cannot be seen.
    @Test func aCoveredWindowIsToldApart() throws {
        let settings = NetworkPanelSettings(defaults: try #require(UserDefaults(suiteName: "ccinn-covered-\(UUID().uuidString)")))
        #expect(!settings.isWindowCovered)
        let network = window(), main = window()
        defer {
            network.orderOut(nil)
            main.orderOut(nil)
        }
        settings.window = network
        #expect(settings.isWindowCovered, "closed or minimised")
        network.setFrame(NSRect(x: -15_000, y: -15_000, width: 200, height: 100), display: false)
        main.setFrame(NSRect(x: -15_050, y: -15_020, width: 200, height: 100), display: false)
        main.orderFrontRegardless()
        network.orderFrontRegardless()
        #expect(!NetworkPanelSettings.isCovered(network, by: [network, main]), "in front")
        #expect(NetworkPanelSettings.isCovered(network, by: [main, network]))
        #expect(!NetworkPanelSettings.isCovered(network, by: []))
        main.setFrame(NSRect(x: -12_000, y: -15_000, width: 200, height: 100), display: false)
        #expect(!NetworkPanelSettings.isCovered(network, by: [main, network]), "beside it")
        main.setFrame(network.frame, display: false)
        main.orderOut(nil)
        #expect(!NetworkPanelSettings.isCovered(network, by: [main, network]), "hidden")
    }

    /// The pin follows its view into the window that shows it.
    @Test func theViewPinsItsWindow() async throws {
        let settings = NetworkPanelSettings(defaults: try #require(UserDefaults(suiteName: "ccinn-pin-\(UUID().uuidString)")))
        settings.override(.window)
        let harness = WindowHarness(PinProbe(settings: settings), size: CGSize(width: 120, height: 80))
        defer { harness.close() }
        #expect(await Wait.until(timeout: .seconds(60)) { harness.window.level == .normal })
        settings.setKeepsWindowOnTop(true)
        #expect(await Wait.until(timeout: .seconds(60)) { harness.window.level == .floating })
        settings.setKeepsWindowOnTop(false)
        #expect(await Wait.until(timeout: .seconds(60)) { harness.window.level == .normal })
    }

    private struct PinProbe: View {
        let settings: NetworkPanelSettings

        var body: some View {
            Color.clear.background(WindowPinView(isPinned: settings.keepsWindowOnTop, onClose: { settings.windowDidClose() }))
        }
    }
}

/// Every badge reads at 4.5:1 (WCAG AA, small text) on each kind of row, in light and dark.
@MainActor
@Suite("Badge contrast")
struct BadgeContrastTests {
    private struct RGB {
        var red: Double, green: Double, blue: Double

        init(_ color: NSColor, _ appearance: NSAppearance) {
            var resolved = color
            appearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) ?? color }
            (red, green, blue) = (Double(resolved.redComponent), Double(resolved.greenComponent), Double(resolved.blueComponent))
        }

        func over(_ base: RGB, _ opacity: Double) -> RGB {
            var mixed = self
            mixed.red = red * opacity + base.red * (1 - opacity)
            mixed.green = green * opacity + base.green * (1 - opacity)
            mixed.blue = blue * opacity + base.blue * (1 - opacity)
            return mixed
        }

        var luminance: Double {
            func linear(_ value: Double) -> Double { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        func contrast(with other: RGB) -> Double {
            let pair = [luminance, other.luminance].sorted()
            return (pair[1] + 0.05) / (pair[0] + 0.05)
        }
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func badgesReadOnEveryRow(name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        let background = RGB(.textBackgroundColor, appearance)
        let rows = [background, RGB(NSColor(Theme.problem), appearance).over(background, NetworkLogRowView.toneOpacity),
                    RGB(NSColor(Theme.warning), appearance).over(background, NetworkLogRowView.toneOpacity),
                    RGB(.appAccent, appearance).over(background, NetworkLogRowView.selectionOpacity)]
        let colors = TrackerCategory.allCases.map { ("\($0)", Theme.color(for: $0)) } + NetworkDelivery.allCases.map { ("\($0)", Theme.color(for: $0)) }
            + [("problem", Theme.problem), ("warning", Theme.warning), ("success", Theme.success), ("pending", Theme.pending)]
        for (label, color) in colors {
            let text = RGB(NSColor(color), appearance)
            for (index, row) in rows.enumerated() {
                #expect(text.contrast(with: text.over(row, Badge.fillOpacity)) >= 4.5, "\(label) on row \(index), \(name.rawValue)")
            }
        }
    }
}
