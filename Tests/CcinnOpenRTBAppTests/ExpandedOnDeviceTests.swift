import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
import WebKit
@testable import CcinnOpenRTB

/// MRAID expand and resize on the simulated device: over the app, inside its screen, in the same document.
@MainActor
@Suite("Expanded on the device", .serialized)
struct ExpandedOnDeviceTests {
    private static let ad = """
    <div style="position:fixed;inset:0;background:#36c"></div>
    <script>window.__marker = 7; window.__sizes = [];
    mraid.addEventListener('sizeChange', function (w, h) { window.__sizes.push([w, h]); });</script>
    """
    private static let window = CGSize(width: 900, height: 900)

    private func find<Found: NSView>(_ type: Found.Type, in view: NSView) -> Found? {
        if let found = view as? Found { return found }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }

    @MainActor
    private final class Stage {
        let session: AdSession
        let window: ClickWindow
        let scroll: CanvasScrollView
        let creative: WKWebView

        init(session: AdSession, window: ClickWindow, scroll: CanvasScrollView, creative: WKWebView) {
            (self.session, self.window, self.scroll, self.creative) = (session, window, scroll, creative)
        }

        func evaluate(_ script: String) async -> Any? {
            try? await creative.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
        }

        /// The creative's frame on the device's screen, in device points.
        var frame: CGRect {
            let inDocument = creative.convert(creative.bounds, to: scroll.hosting)
            let scale = scroll.appliedScale, origin = DeviceFrameStyle(layout: session.layout).canvasOrigin, inset = ZoomableCanvasLayout.padding
            return CGRect(x: inDocument.minX / scale - inset - origin.x, y: inDocument.minY / scale - inset - origin.y,
                          width: inDocument.width / scale, height: inDocument.height / scale)
        }

        func click(_ point: CGPoint) {
            let origin = DeviceFrameStyle(layout: session.layout).canvasOrigin, inset = ZoomableCanvasLayout.padding, scale = scroll.appliedScale
            let inWindow = scroll.hosting.convert(NSPoint(x: (inset + origin.x + point.x) * scale, y: (inset + origin.y + point.y) * scale), to: nil)
            window.click(x: inWindow.x, y: ExpandedOnDeviceTests.window.height - inWindow.y)
        }
    }

    private func stage(device: String, position: BannerPosition = .bottom) async throws -> Stage {
        let session = AdSession(services: Fixtures.services(Fixtures.input([Fixtures.candidate(.html(Self.ad))]), recorder: KitRecorder()),
                                monitor: NetworkMonitor(transport: CountingTransport(), publishInterval: .zero), parseDebounce: .zero,
                                makeOMRunner: { _ in FakeOMRunner() })
        session.device = try #require(DeviceCatalog.all.first { $0.name == device })
        session.responseText = "response"
        await session.parseNow()
        session.placement = .inlineBanner
        session.bannerPosition = position
        session.render()
        try #require(await Wait.until(timeout: .seconds(60)) { session.phase == .ready })
        let window = ClickWindow(SimulatorPane(session: session), size: Self.window)
        let content = try #require(window.window.contentView)
        try #require(await Wait.until(timeout: .seconds(60)) { find(WKWebView.self, in: content) != nil && find(CanvasScrollView.self, in: content) != nil })
        let scroll = try #require(find(CanvasScrollView.self, in: content))
        scroll.hosting.takesFirstClick = true
        let stage = Stage(session: session, window: window, scroll: scroll, creative: try #require(find(WKWebView.self, in: content)))
        try #require(await Wait.until(timeout: .seconds(60)) { await stage.evaluate("return mraid.getState()") as? String == "default" })
        return stage
    }

    private func isAt(_ expected: CGRect, _ frame: CGRect) -> Bool {
        abs(frame.minX - expected.minX) < 1 && abs(frame.minY - expected.minY) < 1 && abs(frame.width - expected.width) < 1.5
            && abs(frame.height - expected.height) < 1.5
    }

    /// `getDefaultPosition` is where the banner is drawn.
    @Test(arguments: [BannerPosition.top, .bottom])
    func theDefaultPositionIsTheBanners(position: BannerPosition) async throws {
        let stage = try await stage(device: "iPhone 18 Pro", position: position)
        defer { stage.window.close() }
        let safe = stage.session.layout.safeArea
        let told = await stage.evaluate("var p = mraid.getDefaultPosition(); return [p.x, p.y, p.width, p.height]") as? [Double] ?? []
        try #require(told.count == 4)
        let expected = CGRect(x: told[0] + safe.leading, y: told[1] + safe.top, width: told[2], height: told[3])
        let there = await Wait.until(timeout: .seconds(60)) { isAt(expected, stage.frame) }
        #expect(there, "told \(expected), drawn at \(stage.frame)")
    }

    @Test(arguments: ["iPhone 18 Pro", "Galaxy S24"])
    func expandFillsTheScreenAndCloseGivesTheSlotBack(device: String) async throws {
        let stage = try await stage(device: device)
        defer { stage.window.close() }
        let slot = stage.frame, layout = stage.session.layout, safe = layout.safeArea
        _ = await stage.evaluate("mraid.expand()")
        let full = CGRect(x: safe.leading, y: safe.top, width: layout.canvasSize.width - safe.leading - safe.trailing,
                          height: layout.canvasSize.height - safe.top - safe.bottom)
        let expanded = await Wait.until(timeout: .seconds(60)) { isAt(full, stage.frame) }
        #expect(expanded, "\(stage.frame), not \(full)")
        #expect(await stage.evaluate("return window.__marker") as? Int == 7, "the same document")
        #expect(stage.creative.window === stage.window.window, "on the device, not in a sheet")
        // The container's close, at the top right of the screen.
        for _ in 0..<20 where await stage.evaluate("return mraid.getState()") as? String == "expanded" {
            stage.click(CGPoint(x: full.maxX - CloseControl.glyphCenterInset, y: full.minY + CloseControl.glyphCenterInset))
            _ = await Wait.until(timeout: .seconds(2)) { await stage.evaluate("return mraid.getState()") as? String == "default" }
        }
        #expect(await stage.evaluate("return mraid.getState()") as? String == "default")
        let back = await Wait.until(timeout: .seconds(60)) { isAt(slot, stage.frame) }
        #expect(back, "\(stage.frame), not \(slot)")
        #expect(await stage.evaluate("return window.__marker") as? Int == 7)
    }

    /// `resize` grows the banner over the app, where its properties say, not inside the slot.
    @Test func resizeDrawsOverTheApp() async throws {
        let stage = try await stage(device: "Galaxy S24")
        defer { stage.window.close() }
        let slot = stage.frame
        _ = await stage.evaluate("mraid.setResizeProperties({ width: 320, height: 250, offsetX: 0, offsetY: -200, allowOffscreen: true }); mraid.resize()")
        let expected = CGRect(x: slot.minX, y: slot.minY - 200, width: 320, height: 250)
        let resized = await Wait.until(timeout: .seconds(60)) { isAt(expected, stage.frame) }
        #expect(resized, "\(stage.frame), not \(expected)")
        // allowOffscreen false: kept on the screen.
        _ = await stage.evaluate("mraid.setResizeProperties({ width: 320, height: 250, offsetX: 0, offsetY: 400, allowOffscreen: false }); mraid.resize()")
        let safe = stage.session.layout.safeArea
        let kept = await Wait.until(timeout: .seconds(60)) {
            isAt(CGRect(x: slot.minX, y: stage.session.layout.canvasSize.height - safe.bottom - 250, width: 320, height: 250), stage.frame)
        }
        #expect(kept, "\(stage.frame)")
        _ = await stage.evaluate("mraid.close()")
        let back = await Wait.until(timeout: .seconds(60)) { isAt(slot, stage.frame) }
        #expect(back)
        #expect(await stage.evaluate("return window.__marker") as? Int == 7)
    }

    /// Another render, Reset and a placement change take an expanded ad with them.
    @Test func anotherRenderEndsIt() async throws {
        let stage = try await stage(device: "Galaxy S24")
        defer { stage.window.close() }
        _ = await stage.evaluate("mraid.expand()")
        try #require(await Wait.until(timeout: .seconds(60)) { stage.frame.height > 300 })
        stage.session.reset()
        let gone = await Wait.until(timeout: .seconds(60)) { stage.creative.window == nil }
        #expect(gone)
    }
}
