import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
import WebKit
@testable import CcinnOpenRTB

/// Turning, folding and spanning the device in the simulator pane: the creative on it runs on, in the same web view.
@MainActor
@Suite("Turned device (the pane's creative)", .serialized)
struct TurnedDeviceTests {
    enum Turn: String, CaseIterable, CustomTestStringConvertible {
        case rotate, unfold, span
        var testDescription: String { rawValue }
        var device: String {
            switch self {
            case .rotate: "Galaxy S24"
            case .unfold: "Galaxy Z Fold5"
            case .span: "Surface Duo"
            }
        }
    }

    private static let ad = """
    <div style="position:fixed;inset:0;background:#36c"></div>
    <script>
      window.__marker = 0; window.__sizes = [];
      mraid.addEventListener('sizeChange', function (w, h) { window.__sizes.push([w, h, window.innerWidth, window.innerHeight]); });
    </script>
    """

    private func webView(in view: NSView) -> WKWebView? {
        if let found = view as? WKWebView { return found }
        for child in view.subviews { if let found = webView(in: child) { return found } }
        return nil
    }

    @Test(arguments: Turn.allCases, [Placement.interstitial, .inlineBanner, .inFeed])
    func theCreativeRunsOn(_ turn: Turn, placement: Placement) async throws {
        let session = AdSession(services: Fixtures.services(Fixtures.input([Fixtures.candidate(.html(Self.ad))]), recorder: KitRecorder()),
                                monitor: NetworkMonitor(transport: CountingTransport(), publishInterval: .zero), parseDebounce: .zero,
                                makeOMRunner: { _ in FakeOMRunner() })
        session.device = try #require(DeviceCatalog.all.first { $0.name == turn.device })
        if turn == .unfold { session.folded = true }
        session.responseText = "response"
        await session.parseNow()
        session.placement = placement
        session.render()
        try #require(await Wait.until(timeout: .seconds(60)) { session.phase == .ready })
        let window = ClickWindow(SimulatorPane(session: session), size: CGSize(width: 900, height: 820))
        defer { window.close() }
        let content = try #require(window.window.contentView)
        try #require(await Wait.until(timeout: .seconds(60)) { webView(in: content) != nil })
        let creative = try #require(webView(in: content))
        func evaluate(_ script: String) async -> Any? {
            try? await creative.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
        }
        try #require(await Wait.until(timeout: .seconds(60)) { await evaluate("return mraid.getState()") as? String == "default" })
        _ = await evaluate("window.__marker = 7")
        let generation = session.generation
        switch turn {
        case .rotate: session.landscape = true
        case .unfold: session.folded = false
        case .span: session.spanned = true
        }
        let size = session.adSize
        #expect(session.generation == generation)
        let told = await Wait.until(timeout: .seconds(60)) {
            let position = await evaluate("var p = mraid.getDefaultPosition(); return [p.width, p.height]") as? [Double]
            return position == [size.width, size.height].map { Double($0) }
        }
        #expect(told, "\(turn) \(placement): not \(size)")
        #expect(await evaluate("return window.__marker") as? Int == 7, "the same document")
        #expect(webView(in: content) === creative, "the same web view")
        #expect(session.phase == .ready)
        let viewport = await Wait.until(timeout: .seconds(60)) {
            await evaluate("return [window.innerWidth, window.innerHeight]") as? [Double] == [size.width, size.height].map { Double($0).rounded() }
        }
        let laidOut = await evaluate("return [window.innerWidth, window.innerHeight]")
        #expect(viewport, "\(String(describing: laidOut)), not \(size)")
        // A creative that lays itself out on sizeChange sees the size it was told.
        for told in await evaluate("return window.__sizes") as? [[Double]] ?? [] where told.count == 4 {
            #expect(abs(told[0] - told[2]) <= 1 && abs(told[1] - told[3]) <= 1, "told \(told[0])×\(told[1]), laid out in \(told[2])×\(told[3])")
        }
    }

    /// A creative's viewport is its ad's size at every zoom, also after turns: one point less and a `min-width: 360px` rule
    /// no longer holds.
    @Test func theViewportIsTheAdsSizeAtEveryZoom() async throws {
        let session = AdSession(services: Fixtures.services(Fixtures.input([Fixtures.candidate(.html(Self.ad))]), recorder: KitRecorder()),
                                monitor: NetworkMonitor(transport: CountingTransport(), publishInterval: .zero), parseDebounce: .zero,
                                makeOMRunner: { _ in FakeOMRunner() })
        session.device = try #require(DeviceCatalog.all.first { $0.name == "Galaxy S24" })
        session.responseText = "response"
        await session.parseNow()
        session.placement = .interstitial
        session.render()
        try #require(await Wait.until(timeout: .seconds(60)) { session.phase == .ready })
        let window = ClickWindow(SimulatorPane(session: session), size: CGSize(width: 900, height: 820))
        defer { window.close() }
        let content = try #require(window.window.contentView)
        try #require(await Wait.until(timeout: .seconds(60)) { webView(in: content) != nil })
        let creative = try #require(webView(in: content))
        for (index, side) in [840, 610, 455, 777, 360, 905, 533].enumerated() {
            window.window.setContentSize(NSSize(width: side, height: side))
            session.landscape = index.isMultiple(of: 2)
            let size = session.adSize
            let exact = await Wait.until(timeout: .seconds(60)) {
                let viewport = try? await creative.callAsyncJavaScript("return [window.innerWidth, window.innerHeight]", arguments: [:], in: nil,
                                                                       contentWorld: .page) as? [Double]
                return viewport == [Double(size.width), Double(size.height)]
            }
            #expect(exact, "in a \(side) pt window: \(creative.frame.size) for \(size)")
        }
    }
}
