import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// Every way back from what a click-through opened, clicked where it is drawn, in the simulator pane at Fit.
@MainActor
@Suite("Back from a jump (clicks in the simulator pane)", .serialized)
struct BackFromAJumpTests {
    private static let window = CGSize(width: 900, height: 820)

    enum Control: String, CaseIterable {
        /// The bar's own control: Android's ← or ✕, iOS's Done.
        case toolbar
        /// Android's bar at the bottom; iOS's "◀ App" in the status bar.
        case system
    }

    struct Case: CustomTestStringConvertible, Sendable {
        var device: String
        var url: String
        var control: Control
        var testDescription: String { "\(device) \(control.rawValue) \(url.prefix(24))" }
    }

    private nonisolated static let long = String(repeating: "abcdef%3D1%26", count: 40)
    nonisolated static let cases: [Case] = [
        Case(device: "Galaxy S24", url: "https://play.google.com/store/apps/details?id=com.a.shorts&referrer=" + long, control: .toolbar),
        Case(device: "Galaxy S24", url: "https://play.google.com/store/apps/details?id=com.a.shorts&referrer=" + long, control: .system),
        Case(device: "Galaxy S24", url: "https://landing.example/?x=" + long, control: .toolbar),
        Case(device: "Galaxy S24", url: "lazada://product/1?x=" + long, control: .system),
        Case(device: "Galaxy S24", url: "tel:+60123456789", control: .system),
        Case(device: "iPhone 18 Pro", url: "https://apps.apple.com/app/id785385147?x=" + long, control: .toolbar),
        Case(device: "iPhone 18 Pro", url: "https://landing.example/?x=" + long, control: .toolbar),
        Case(device: "iPhone 18 Pro", url: "lazada://product/1?x=" + long, control: .system),
    ]

    private func find<Found: NSView>(_ type: Found.Type, in view: NSView) -> Found? {
        if let found = view as? Found { return found }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }

    @Test(arguments: cases)
    func theWayBackWorks(_ jump: Case) async throws {
        let session = AdSession(services: Fixtures.services(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]), recorder: KitRecorder()),
                                monitor: NetworkMonitor(transport: CountingTransport(), publishInterval: .zero), parseDebounce: .zero,
                                makeOMRunner: { _ in FakeOMRunner() })
        session.device = try #require(DeviceCatalog.all.first { $0.name == jump.device })
        session.responseText = "response"
        await session.parseNow()
        session.placement = .interstitial
        session.render()
        try #require(await Wait.until(timeout: .seconds(60)) { session.phase == .ready })
        let window = ClickWindow(SimulatorPane(session: session), size: Self.window)
        defer { window.close() }
        let scroll = try #require(await Wait.until(timeout: .seconds(60)) { find(CanvasScrollView.self, in: window.window.contentView ?? NSView()) != nil }
            ? find(CanvasScrollView.self, in: window.window.contentView ?? NSView()) : nil)
        scroll.hosting.takesFirstClick = true
        session.navigate(to: jump.url, trigger: "mraid.open", source: "creative")
        try #require(session.foreground != nil)

        // Where the control is drawn, in device points.
        let layout = session.layout, safe = layout.safeArea
        let point: CGPoint = switch jump.control {
        case .toolbar: CGPoint(x: 16 + 8, y: CGFloat(safe.top) + 22)
        case .system where session.device.platform == .apple: CGPoint(x: StatusBar.earWidth(for: layout.canvasSize.width) / 2, y: SystemChrome.statusBarHeight(for: layout) / 2 + 2)
        case .system: CGPoint(x: layout.canvasSize.width / 2, y: layout.canvasSize.height - CGFloat(safe.bottom) - TouchTarget.android / 2)
        }
        let origin = DeviceFrameStyle(layout: layout).canvasOrigin
        let inset = ZoomableCanvasLayout.padding
        let scaled = NSPoint(x: (inset + origin.x + point.x) * scroll.appliedScale, y: (inset + origin.y + point.y) * scroll.appliedScale)
        let document = scroll.hosting
        let inWindow = document.convert(document.isFlipped ? scaled : NSPoint(x: scaled.x, y: document.bounds.height - scaled.y), to: nil)
        #expect(scroll.appliedScale < 1, "Fit")
        // The screen slides in (0.25 s, longer on a busy runner): until it is there, a click is not on the control.
        for _ in 0..<40 where session.foreground != nil {
            try await Task.sleep(for: .milliseconds(400))
            window.click(x: inWindow.x, y: Self.window.height - inWindow.y)
            _ = await Wait.until(timeout: .milliseconds(300)) { session.foreground == nil }
        }
        #expect(session.foreground == nil, "\(jump.testDescription) at \(scroll.appliedScale)")
    }
}
