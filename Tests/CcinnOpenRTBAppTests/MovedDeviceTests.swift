import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
import WebKit
@testable import CcinnOpenRTB

/// An ad that turns the app (MRAID `forceOrientation`) and a user who shakes the device (`devicemotion`).
@MainActor
@Suite("Moved device", .serialized)
struct MovedDeviceTests {
    private let display = Fixtures.candidate(.html("<div>ad</div>"))

    private func load(_ adm: String, device: DeviceProfile = RendererFixtures.phone, placement: Placement = .interstitial)
        async throws -> (HTMLAdModel, RecordingHost) {
        let host = RecordingHost(device: device)
        let model = HTMLAdModel(host: host)
        model.load(markup: adm, request: RendererFixtures.request(.html(adm), device: device, placement: placement), blocksNetwork: true)
        try #require(await Wait.until(timeout: .seconds(60)) { model.status == .ready })
        return (model, host)
    }

    private func evaluate(_ model: HTMLAdModel, _ script: String) async -> Any? {
        try? await model.controller.webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
    }

    // MARK: Orientation

    @Test func anInterstitialTurnsTheApp() async throws {
        let (model, host) = try await load("<script>mraid.setOrientationProperties({ allowOrientationChange: false, forceOrientation: 'landscape' })</script>")
        defer { model.teardown() }
        let turned = await Wait.until(timeout: .seconds(60)) { host.forcedOrientations.last == .some(.landscape) }
        #expect(turned)
        #expect(await evaluate(model, "return mraid.getCurrentAppOrientation().locked") as? Bool == true)
        _ = await evaluate(model, "mraid.setOrientationProperties({ allowOrientationChange: true, forceOrientation: 'none' })")
        let released = await Wait.until(timeout: .seconds(60)) { host.forcedOrientations.last == .some(nil) }
        #expect(released)
        #expect(await evaluate(model, "return mraid.getCurrentAppOrientation().locked") as? Bool == false)
    }

    /// A banner has no say in how the device is held; expanded it has.
    @Test func aBannerTurnsTheAppOnlyExpanded() async throws {
        let (model, host) = try await load("<p>ad</p>", placement: .inlineBanner)
        defer { model.teardown() }
        _ = await evaluate(model, "mraid.setOrientationProperties({ allowOrientationChange: false, forceOrientation: 'landscape' })")
        _ = await Wait.until(timeout: .seconds(60)) { !host.forcedOrientations.isEmpty }
        #expect(host.forcedOrientations.allSatisfy { $0 == nil })
        #expect(await evaluate(model, "return mraid.getCurrentAppOrientation().locked") as? Bool == false)
        _ = await evaluate(model, "mraid.expand()")
        let turned = await Wait.until(timeout: .seconds(60)) { host.forcedOrientations.last == .some(.landscape) }
        #expect(turned)
        _ = await evaluate(model, "mraid.close()")
        let released = await Wait.until(timeout: .seconds(60)) { host.forcedOrientations.last == .some(nil) }
        #expect(released)
    }

    /// The app turns back with the ad: closed, reset, rendered again — and as the user held it, not as a second call found it.
    @Test func theAppTurnsBackWithTheAd() async {
        for end in ["close", "reset", "render", "release"] {
            let harness = SessionHarness(Fixtures.input([display]))
            await harness.paste()
            harness.session.placement = .interstitial
            await harness.renderAndWait()
            harness.session.rendererHost.forceOrientation(.landscape)
            harness.session.rendererHost.forceOrientation(.landscape)
            #expect(harness.session.landscape, "\(end)")
            #expect(harness.session.lifecycleLog.filter { $0.label == "the ad turned the app to landscape" }.count == 1)
            switch end {
            case "close": harness.session.report(.closed)
            case "reset": harness.session.reset()
            case "render": await harness.renderAndWait()
            default: harness.session.rendererHost.forceOrientation(nil)
            }
            #expect(!harness.session.landscape, "\(end)")
        }
    }

    @Test func aTVAndAnOldRenderTurnNothing() async throws {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        await harness.renderAndWait()
        let old = harness.session.rendererHost
        await harness.renderAndWait()
        old.forceOrientation(.landscape)
        #expect(!harness.session.landscape)
    }

    // MARK: Shake

    private static let detector = """
    <script>window.moves = 0; window.hardest = 0;
    window.addEventListener('devicemotion', function (e) { window.moves++; window.hardest = Math.max(window.hardest, Math.abs(e.acceleration.x)); });</script>
    """

    @Test func aShakeIsDeviceMotion() async throws {
        let (model, _) = try await load(Self.detector)
        defer { model.teardown() }
        #expect(await evaluate(model, "return window.moves") as? Int == 0)
        model.shake()
        let shaken = await Wait.until(timeout: .seconds(60)) { await evaluate(model, "return window.moves") as? Int == 14 }
        #expect(shaken)
        #expect((await evaluate(model, "return window.hardest") as? Double ?? 0) > 20)
    }

    /// iOS pages ask before they read the sensors; Android has nothing to ask.
    @Test func iOSGrantsMotionAndAndroidDoesNotAsk() async throws {
        let (iPhone, _) = try await load(Self.detector, device: try #require(DeviceCatalog.all.first { $0.name == "iPhone 18 Pro" }))
        defer { iPhone.teardown() }
        #expect(await evaluate(iPhone, "return await DeviceMotionEvent.requestPermission()") as? String == "granted")
        let (android, _) = try await load(Self.detector, device: try #require(DeviceCatalog.device(id: "pixel-8")))
        defer { android.teardown() }
        #expect(await evaluate(android, "return typeof DeviceMotionEvent.requestPermission") as? String == "undefined")
        #expect(await evaluate(android, "return typeof DeviceMotionEvent") as? String == "function")
    }

    /// The user's shake counts as their gesture: a shake-to-open ad opens its link.
    @Test func aShakeMayOpenTheAdsLink() async throws {
        let (model, host) = try await load("""
        <script>window.addEventListener('devicemotion', function (e) {
          if (Math.abs(e.acceleration.x) > 15 && !window.done) { window.done = true; mraid.open('https://adv.example/shake'); } });</script>
        """)
        defer { model.teardown() }
        model.shake()
        let opened = await Wait.until(timeout: .seconds(60)) { host.navigations == [.init(url: "https://adv.example/shake", trigger: "mraid.open")] }
        #expect(opened)
    }

    @Test func theSessionsShakeReachesTheAdInFrontOnly() async {
        let harness = SessionHarness(Fixtures.input([display]))
        harness.session.shake()
        #expect(harness.session.shakes == 0, "nothing on the device")
        await harness.paste()
        await harness.renderAndWait()
        harness.session.shake()
        #expect(harness.session.renderRequest?.shakes == 1)
        harness.session.interrupt(.home)
        harness.session.shake()
        #expect(harness.session.shakes == 1, "the app is in the background")
    }

    @Test func theVolumeIsToldWhenTheCreativeIsReady() async throws {
        let (model, _) = try await load("<script>window.volumes = []; mraid.addEventListener('audioVolumeChange', function (v) { window.volumes.push(v); });</script>")
        defer { model.teardown() }
        let told = await Wait.until(timeout: .seconds(60)) { await evaluate(model, "return window.volumes") as? [Int] == [100] }
        #expect(told)
    }
}
