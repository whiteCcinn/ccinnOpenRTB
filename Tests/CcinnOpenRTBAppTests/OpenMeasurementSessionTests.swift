import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// Open Measurement in the session: the hub of each render, the plan's `verificationNotExecuted`, the macros, the
/// setting, Real mode, geometry, and the partner from the request. The tracking plan is the real one; scripts run in a
/// fake runner.
@MainActor
@Suite("Open Measurement (session)")
struct OpenMeasurementSessionTests {
    private static let vne = VASTTracking(event: .other("verificationNotExecuted"), url: "https://v.example/vne?r=[REASON]")

    private static func vast(apiFramework: String? = "omid", impression: String = "https://imp.vast.example/i") -> ResolvedVAST {
        let verification = VASTVerification(vendor: "v.example-omid", javaScriptResource: "https://v.example/omid.js", parameters: "p=1",
                                            trackingEvents: [vne], apiFramework: apiFramework)
        let inline = VASTInline(adSystem: "Acme", impressions: [impression], creatives: [VASTCreative(linear: VASTLinear(duration: 10))])
        return ResolvedVAST(ads: [ResolvedVASTAd(inline: inline, impressions: [impression], verifications: [verification])])
    }

    private func harness(_ markup: AdMarkup = .vast(.xml("<VAST/>")), format: AdFormat = .video, vast: ResolvedVAST = Self.vast(),
                         request: BidRequestSummary? = nil, runner: FakeOMRunner = FakeOMRunner(), real: Bool = false,
                         openMeasurement: Bool = true) async -> SessionHarness {
        var input = Fixtures.input([Fixtures.candidate(markup, format: format)])
        input.request = request
        let harness = SessionHarness(input, resolved: vast, configure: { services in
            services.trackingRequests = AdKitServices.live.trackingRequests
        }, makeOMRunner: { _ in runner })
        harness.session.openMeasurement = openMeasurement
        await harness.paste()
        if real { harness.enterRealMode() }
        await harness.renderAndWait()
        return harness
    }

    private func entries(_ harness: SessionHarness, _ category: TrackerCategory) -> [NetworkEntry] {
        harness.monitor.liveEntries.filter { $0.category == category }
    }

    private func omLines(_ harness: SessionHarness) -> [String] {
        harness.session.console.filter { $0.entry.origin == "OM" }.map(\.entry.message)
    }

    // MARK: VAST

    @Test func aVASTAdsSessionRecordsItsScriptAndShowsItsEvents() async throws {
        let runner = FakeOMRunner()
        let harness = await harness(runner: runner)
        #expect(harness.session.openMeasurementHub != nil)
        harness.session.report(.video(.loaded, adIndex: 0))
        harness.session.report(.video(.creativeView, adIndex: 0))
        let script = try #require(entries(harness, .verification).first { $0.trigger == "OM verification script" })
        #expect(script.url == "https://v.example/omid.js" && script.state == .simulated && script.isScript)
        #expect(runner.started.isEmpty)
        #expect(harness.session.openMeasurementHub?.eventTypes(of: 0) == ["sessionStart", "geometryChange", "loaded", "impression"])
        #expect(omLines(harness).contains { $0.hasPrefix("Session started (native · video, partner CcinnOpenRTB 1.0): v.example-omid") })
        #expect(omLines(harness).contains("Session → impression"))
    }

    @Test func theFirstFrameReportsOnlyWhatTheOMPlayerCannotRun() async throws {
        let runs = await harness()
        runs.session.report(.video(.creativeView, adIndex: 0))
        #expect(entries(runs, .verification).allSatisfy { $0.trigger == "OM verification script" })

        let moat = await harness(vast: Self.vast(apiFramework: "moat"))
        moat.session.report(.video(.creativeView, adIndex: 0))
        #expect(entries(moat, .verification).map(\.url) == ["https://v.example/vne?r=2"])

        let off = await harness(openMeasurement: false)
        #expect(off.session.openMeasurementHub == nil)
        off.session.report(.video(.creativeView, adIndex: 0))
        #expect(entries(off, .verification).map(\.url) == ["https://v.example/vne?r=2"])
    }

    @Test func aScriptThatFailsToLoadFiresItsVerificationNotExecutedOnce() async throws {
        let runner = FakeOMRunner()
        let harness = await harness(runner: runner, real: true)
        harness.session.report(.video(.loaded, adIndex: 0))
        let script = try #require(runner.started.first)
        runner.report(.failed(script, "The verification script failed to load (an HTTP error or a network error)"))
        runner.report(.failed(script, "again"))
        await harness.monitor.waitUntilIdle()
        let fired = entries(harness, .verification).filter { $0.trigger == "VAST verificationNotExecuted" }
        #expect(fired.map(\.url) == ["https://v.example/vne?r=3"])
        #expect(harness.session.lifecycleLog.contains { $0.origin == "OM" && $0.label == "VAST verificationNotExecuted · verification 1 (reason 3) · ad 1" })
        #expect(harness.session.hasFired(.verificationNotExecuted(adIndex: 0, verificationIndex: 0, reason: .loadFailed)))
    }

    @Test func theMacrosFollowTheSetting() async throws {
        let template = "https://imp.vast.example/i?p=[OMIDPARTNER]&a=[APIFRAMEWORKS]"
        let on = await harness(vast: Self.vast(impression: template))
        on.session.report(.video(.creativeView, adIndex: 0))
        #expect(entries(on, .impression).first?.url == "https://imp.vast.example/i?p=CcinnOpenRTB%2F1.0&a=7")
        let off = await harness(vast: Self.vast(impression: template), openMeasurement: false)
        off.session.report(.video(.creativeView, adIndex: 0))
        #expect(entries(off, .impression).first?.url == "https://imp.vast.example/i?p=-1&a=")
    }

    @Test func thePartnerTheRequestDeclaresIsTheSessions() async throws {
        var request = BidRequestSummary(id: "req-1", impressions: [])
        request.omidPartner = OMPartner(name: "Acme", version: "7.1")
        request.appBundle = "com.acme.news"
        let runner = FakeOMRunner()
        let harness = await harness(request: request, runner: runner)
        harness.session.report(.video(.loaded, adIndex: 0))
        let start = try #require(harness.session.openMeasurementHub?.events(of: 0).first)
        #expect(start.contains(#""partnerName":"Acme""#) && start.contains(#""partnerVersion":"7.1""#))
        #expect(start.contains(#""appId":"com.acme.news""#))
    }

    // MARK: Setting and modes

    @Test func turningItOffRendersAgainWithoutASession() async throws {
        let runner = FakeOMRunner()
        let harness = await harness(runner: runner)
        let generation = harness.session.generation
        let previous = try #require(harness.session.openMeasurementHub)
        harness.session.openMeasurement = false
        await harness.waitUntilSettled()
        #expect(harness.session.generation > generation)
        #expect(harness.session.openMeasurementHub == nil)
        #expect(previous.isEnded)
        #expect(harness.session.lifecycleLog.contains { $0.label.hasPrefix("Open Measurement off") })
    }

    @Test func aNewRenderTakesTheScriptsDownAtOnce() async throws {
        let runner = FakeOMRunner()
        let harness = await harness(runner: runner, real: true)
        harness.session.report(.video(.loaded, adIndex: 0))
        #expect(runner.started.count == 1)
        harness.session.reset()
        #expect(runner.teardowns == [AdSession.renderEndedBeforeLoad])
        #expect(runner.types.last == "sessionFinish", "the scripts got the end of their session first")
    }

    @Test func leavingRealModeTakesTheScriptsDownAtOnce() async throws {
        let runner = FakeOMRunner()
        let harness = await harness(runner: runner, real: true)
        harness.session.report(.video(.loaded, adIndex: 0))
        #expect(runner.started.count == 1)
        harness.session.choose(.simulated)
        #expect(runner.teardowns.first == AdSession.realModeEndedBeforeLoad)
    }

    @Test func goingOfflineTakesTheScriptsDownAtOnce() async throws {
        let runner = FakeOMRunner()
        let harness = await harness(runner: runner, real: true)
        harness.session.report(.video(.loaded, adIndex: 0))
        #expect(runner.started.count == 1)
        harness.session.choose(.offline)
        #expect(runner.teardowns == [AdSession.realModeEndedBeforeLoad])
    }

    // MARK: Display

    @Test func anHTMLAdsGeometryFollowsTheSlider() async throws {
        let runner = FakeOMRunner()
        let harness = await harness(.html("<div>ad</div>"), format: .banner, runner: runner)
        harness.session.report(.rendered)
        let hub = try #require(harness.session.openMeasurementHub)
        #expect(hub.eventTypes(of: 0).prefix(4) == ["sessionStart", "geometryChange", "loaded", "impression"])
        harness.session.setVisibleFraction(0.5)
        let last = try #require(hub.events(of: 0).last)
        #expect(last.contains(#""percentageInView":50"#) && last.contains(#""reasons":["clipped"]"#))
        #expect(harness.session.rendererHost.openMeasurement === harness.session.openMeasurementHub)
        let proxy = harness.session.rendererHost
        harness.session.reset()
        #expect(proxy.openMeasurement == nil, "a render that is over has no OM side")
    }

    @Test func anImageBannerHasNoSession() async throws {
        let image = ImageBanner(imageURL: "ccinn-sample://image/main.png")
        let harness = await harness(.image(image), format: .banner)
        #expect(harness.session.phase == .ready)
        #expect(harness.session.openMeasurementHub == nil)
    }

    @Test func aJumpToAnotherAppBackgroundsTheAd() async throws {
        let runner = FakeOMRunner()
        let harness = await harness(.html("<div>ad</div>"), format: .banner, runner: runner)
        harness.session.report(.rendered)
        let geometry = harness.session.openMeasurementGeometry
        #expect(geometry.percentageInView == 100)
        let hub = try #require(harness.session.openMeasurementHub)
        harness.session.navigate(to: "lazada://product/1", trigger: "HTML navigation", source: "bid 0.0 › adm")
        #expect(harness.session.foreground?.jumpedToAnotherApp == true)
        hub.flushGeometry()
        #expect(hub.events(of: 0).last?.contains(#""reasons":["backgrounded"]"#) == true)
    }
}
