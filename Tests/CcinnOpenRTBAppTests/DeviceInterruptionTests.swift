import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
import WebKit
@testable import CcinnOpenRTB

/// Home, the lock screen and a call: the app is in the background, and the ad with it, until the user is back.
@MainActor
@Suite("Device interruptions", .serialized)
struct DeviceInterruptionTests {
    private let display = Fixtures.candidate(.html("<div>ad</div>"))

    @Test(arguments: DeviceInterruption.allCases)
    func theAdIsOutOfViewUntilBack(_ interruption: DeviceInterruption) async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        await harness.renderAndWait()
        harness.session.report(.rendered)
        harness.session.interrupt(interruption)
        #expect(harness.session.exposedFraction == 0)
        #expect(harness.session.renderRequest?.covered == true && harness.session.renderRequest?.visibleFraction == 0)
        #expect(harness.session.openMeasurementGeometry.reasons == [.backgrounded])
        harness.clock.set(10)
        harness.session.settleViewability()
        #expect(harness.recorder.events == [.won, .rendered], "nothing is viewable in the background")
        harness.session.endInterruption()
        #expect(harness.session.renderRequest?.covered == false && harness.session.exposedFraction == 1)
        harness.clock.set(11)
        harness.session.settleViewability()
        #expect(harness.recorder.events == [.won, .rendered, .viewable(.mrc50), .viewable(.mrc100)], "the second starts again")
        let notes = harness.session.lifecycleLog.filter { $0.outcome == .note }.map(\.label)
        #expect(notes.contains(interruption.name + " covers the app") && notes.contains("back from " + interruption.name))
    }

    /// Loaded behind the lock screen: the impression waits.
    @Test func noImpressionBehindTheLockScreen() async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        await harness.renderAndWait()
        harness.session.interrupt(.lock)
        harness.session.report(.rendered)
        #expect(harness.recorder.events == [.won])
        harness.session.endInterruption()
        #expect(harness.recorder.events == [.won, .rendered])
    }

    @Test func whatAClickOpenedIsStillThereAfterwards() async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        await harness.renderAndWait()
        harness.session.navigate(to: "https://landing.example/", trigger: "mraid.open", source: "creative")
        let shown = harness.session.foreground
        harness.session.interrupt(.call)
        harness.session.endInterruption()
        #expect(harness.session.foreground == shown && shown != nil)
        #expect(harness.session.exposedFraction == 0, "the browser covers the ad")
    }

    @Test func aRenderResetAndATVEndIt() async throws {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        await harness.renderAndWait()
        harness.session.interrupt(.home)
        await harness.renderAndWait()
        #expect(harness.session.interruption == nil)
        harness.session.interrupt(.home)
        harness.session.reset()
        #expect(harness.session.interruption == nil)
        harness.session.interrupt(.home)
        harness.session.device = try #require(DeviceCatalog.all.first { $0.family == .ctv })
        #expect(harness.session.interruption == nil)
        harness.session.interrupt(.home)
        #expect(harness.session.interruption == nil, "a TV has none")
        harness.session.endInterruption()
    }

    // MARK: HTML creatives

    /// Covered, a creative's page is hidden and its media stand still, as a web view's on a phone.
    @Test func aCreativesPageIsHiddenWhileCovered() async throws {
        let host = RecordingHost()
        let model = HTMLAdModel(host: host)
        defer { model.teardown() }
        let adm = """
        <script>window.seen = [document.visibilityState];
        document.addEventListener('visibilitychange', function () { window.seen.push(document.visibilityState + (document.hidden ? '!' : '')); });</script>
        """
        var request = RendererFixtures.request(.html(adm), placement: .interstitial)
        model.load(markup: adm, request: request, blocksNetwork: true)
        try #require(await Wait.until(timeout: .seconds(60)) { model.status == .ready })
        func seen() async -> [String] {
            (try? await model.controller.webView.callAsyncJavaScript("return window.seen", arguments: [:], in: nil, contentWorld: .page)) as? [String] ?? []
        }
        request.covered = true
        model.follow(request)
        model.follow(request)
        let hidden = await Wait.until(timeout: .seconds(60)) { await seen() == ["visible", "hidden!"] }
        #expect(hidden)
        request.covered = false
        model.follow(request)
        let visible = await Wait.until(timeout: .seconds(60)) { await seen() == ["visible", "hidden!", "visible"] }
        #expect(visible)
    }

    /// Covered while it loads: the page starts hidden.
    @Test func aPageThatLoadsCoveredStartsHidden() async throws {
        let host = RecordingHost()
        let model = HTMLAdModel(host: host)
        defer { model.teardown() }
        var request = RendererFixtures.request(.html("<p>ad</p>"), placement: .interstitial)
        request.covered = true
        model.load(markup: "<p>ad</p>", request: request, blocksNetwork: true)
        model.follow(request)
        try #require(await Wait.until(timeout: .seconds(60)) { model.status == .ready })
        let hidden = await Wait.until(timeout: .seconds(60)) {
            (try? await model.controller.webView.callAsyncJavaScript("return document.hidden", arguments: [:], in: nil, contentWorld: .page)) as? Bool == true
        }
        #expect(hidden)
    }

    // MARK: On the device

    /// Each screen's way back, clicked where it is drawn.
    @Test(arguments: DeviceInterruption.allCases, ["iPhone 18 Pro", "Galaxy S24"])
    func theWayBack(_ interruption: DeviceInterruption, device: String) async throws {
        let session = AdSession(services: Fixtures.services(Fixtures.input([display]), recorder: KitRecorder()),
                                monitor: NetworkMonitor(transport: CountingTransport(), publishInterval: .zero), parseDebounce: .zero,
                                makeOMRunner: { _ in FakeOMRunner() })
        session.device = try #require(DeviceCatalog.all.first { $0.name == device })
        let layout = session.layout, safe = layout.safeArea
        let size = layout.canvasSize
        let view = InterruptionView(interruption: interruption, layout: layout, publisherApp: MockAppNames.news) { session.endInterruption() }
            .frame(width: size.width, height: size.height)
        session.interrupt(interruption)
        let window = ClickWindow(view, size: size)
        defer { window.close() }
        let point: CGPoint = switch interruption {
        case .home: CGPoint(x: 16 + (size.width - 32) / 8, y: CGFloat(safe.top) + 24 + 29)
        case .lock: CGPoint(x: size.width / 2, y: size.height / 2)
        case .call: CGPoint(x: 46 + 50, y: size.height - CGFloat(safe.bottom) - 34 - 70)
        }
        for _ in 0..<20 where session.interruption != nil {
            window.click(x: point.x, y: point.y)
            _ = await Wait.until(timeout: .seconds(2)) { session.interruption == nil }
        }
        #expect(session.interruption == nil)
    }
}
