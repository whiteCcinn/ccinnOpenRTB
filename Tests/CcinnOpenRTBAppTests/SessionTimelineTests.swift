import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

private extension AdSession {
    /// The rows that say the render failed or waits.
    var renderProblems: [LifecycleLogEntry] {
        lifecycleLog.filter { entry in
            switch entry.outcome {
            case .notRendered, .waiting: true
            default: false
            }
        }
    }

    var expectedList: ExpectedList? {
        guard let play = timeline.currentPlay, let catalogue = play.catalogue else { return nil }
        return ExpectedList(catalogue, progress: timelineProgress(of: play))
    }
}

/// The session's timeline: plays, causes before effects, one row per way a render fails or waits, what has not fired yet.
@MainActor
@Suite("Session timeline")
struct SessionTimelineTests {
    private let display = Fixtures.candidate(.html("<div>ad</div>"))
    private let video = Fixtures.candidate(.vast(.xml("<VAST version=\"4.2\"/>")), format: .video)

    private func rendered(_ candidate: AdCandidate, resolved: ResolvedVAST = Fixtures.vast(ads: 1), native: NativeAd? = Fixtures.native,
                          configure: (inout AdKitServices) -> Void = { _ in }) async -> SessionHarness {
        let harness = SessionHarness(Fixtures.input([candidate]), native: native, resolved: resolved, configure: configure)
        await harness.paste()
        await harness.renderAndWait()
        return harness
    }

    private func knowsWhatToExpect(_ session: AdSession) async -> Bool {
        await Wait.until(timeout: .seconds(60)) { session.timeline.currentPlay?.catalogue != nil }
    }

    // MARK: Rows

    @Test func aCauseComesBeforeWhatItCauses() async throws {
        let harness = await rendered(display)
        harness.session.fireManually(.click(assetID: nil))
        let log = harness.session.lifecycleLog
        let click = try #require(log.firstIndex { $0.event == .click(assetID: nil) })
        let opened = try #require(log.firstIndex { $0.origin == "device" })
        #expect(click < opened, "\(log.map(\.label))")
        #expect(log[click].outcome == .fired(requests: 2))
        #expect(log[click].requests.map(\.category) == [.click, .navigation])
        #expect(log[click].why == "you (Fire)")
    }

    @Test func aRowsRequestsAreItsNetworkEntries() async {
        let harness = await rendered(display)
        harness.session.report(.rendered)
        let row = harness.session.lifecycleLog.first { $0.event == .rendered }
        #expect(row?.requests.map(\.id) == harness.monitor.liveEntries.filter { $0.category == .billing || $0.category == .impression }.map(\.id))
        #expect(row?.outcome == .fired(requests: 2))
        #expect(row?.why == "the creative's document loaded")
    }

    @Test func aNoteFiresNothingAndAnEventWithoutATrackerIsNoNote() async {
        let harness = await rendered(display) { services in
            services.trackingRequests = { _, _, _, _, _, _ in [] }
        }
        harness.session.report(.closed)
        #expect(harness.session.lifecycleLog.first { $0.event == .closed }?.outcome == .fired(requests: 0))
        #expect(harness.session.lifecycleLog.first { $0.label.hasPrefix("render bid") }?.outcome == .note)
    }

    @Test func aPageTheCreativeOpensIsARowWithItsNavigation() async throws {
        let harness = await rendered(display)
        harness.session.navigate(to: "https://landing.example/x", trigger: "mraid.open", source: "bid 0.0 › adm")
        let row = try #require(harness.session.lifecycleLog.first { $0.label == "mraid.open" })
        #expect(row.requests.map(\.url) == ["https://landing.example/x"])
        #expect(row.outcome == .fired(requests: 1))
    }

    @Test func offsetsCountFromThePlaysRender() async {
        let harness = SessionHarness(Fixtures.input([display]))
        harness.session.choose(.offline)
        #expect(harness.session.lifecycleLog.last?.offset == nil && harness.session.lifecycleLog.last?.playID == nil, "no play yet")
        harness.session.choose(.simulated)
        harness.clock.set(100)
        await harness.paste()
        await harness.renderAndWait()
        harness.clock.set(100.25)
        harness.session.report(.rendered)
        #expect(harness.session.lifecycleLog.first { $0.event == .rendered }?.offset == 0.25)
        harness.clock.set(130)
        await harness.renderAndWait()
        #expect(harness.session.lifecycleLog.last?.offset == 0)
    }

    // MARK: Plays

    @Test func eachRenderIsAPlayWithItsReplayDevicePlacementAndMode() async throws {
        let harness = await rendered(display)
        harness.session.report(.rendered)
        harness.clock.set(4)
        await harness.renderAndWait()
        let plays = harness.session.timeline.plays
        #expect(plays.map(\.replay) == [0, 1])
        #expect(plays.map(\.title) == ["First play", "Replay 1"])
        #expect(plays.map(\.endedAfter) == [4, nil])
        #expect(plays.last?.subtitle == "bid 0.0 · \(harness.session.device.name) · Inline banner · Simulated")
        #expect(plays.first?.progress.fired[.rendered] == 1 && plays.last?.progress.fired[.rendered] == nil)
        let rows = Dictionary(grouping: harness.session.lifecycleLog, by: \.playID)
        #expect(rows[plays[1].id]?.contains { $0.event == .rendered } == false, "the rows of the first play stay in it")
    }

    @Test func resetEndsThePlayAndLaterRowsStayWithIt() async {
        let harness = await rendered(display)
        harness.clock.set(2)
        harness.session.reset()
        harness.session.report(.rendered)
        #expect(harness.session.timeline.currentPlay == nil)
        #expect(harness.session.timeline.plays.last?.endedAfter == 2)
        #expect(harness.session.lifecycleLog.suffix(2).allSatisfy { $0.playID == harness.session.timeline.plays.last?.id })
        #expect(harness.session.timeline.plays.last?.progress.fired[.rendered] == nil)
    }

    @Test func aLostBidIsAPlayOfItsOwn() async {
        let harness = await rendered(display)
        harness.session.lose(.lostToHigherBid)
        let play = harness.session.timeline.currentPlay
        #expect(play?.title == "Lost · replay 1" && play?.progress.stage == .lost)
        #expect(harness.session.lifecycleLog.last?.event == .loss(reason: 102))
        #expect(harness.session.lifecycleLog.last?.why == "you (Lose)")
        #expect(await knowsWhatToExpect(harness.session))
        #expect(harness.session.timeline.currentPlay?.catalogue?.events.contains { $0.event == .loss(reason: 0) } == true)
    }

    @Test func modeDeviceAndOpenMeasurementChangesAreSeparators() async throws {
        let harness = await rendered(display)
        harness.session.choose(.offline)
        harness.session.choose(.simulated)
        harness.session.device = try #require(DeviceCatalog.device(id: "pixel-8"))
        harness.session.openMeasurement = false
        harness.enterRealMode()
        let separators = harness.session.lifecycleLog.filter(\.isSeparator)
        #expect(separators.map(\.label) == [
            "Offline: nothing is loaded or sent; only data: URLs and built-in samples",
            "Simulated mode: trackers are recorded, not sent; content loads from the markup's URLs",
            "Pixel 8 · Inline banner", "Open Measurement off: verificationNotExecuted (reason 2)", "Pixel 8 · Inline banner",
            "Real mode on: trackers are sent",
        ])
        #expect(separators.map(\.mode) == [.offline, .simulated, .simulated, .simulated, .simulated, .real])
        #expect(separators.allSatisfy { $0.outcome == .note })
    }

    // MARK: Renders that fail or wait

    private func expectNotRendered(_ session: AdSession, _ reason: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(session.renderProblems.map(\.outcome) == [.notRendered(reason)], sourceLocation: sourceLocation)
        #expect(session.renderProblems.first?.label == "not rendered", sourceLocation: sourceLocation)
        #expect(session.timeline.currentPlay?.progress.stage == .notRendered(reason), sourceLocation: sourceLocation)
    }

    @Test func noBid() async {
        let harness = SessionHarness(ParsedInput(kind: .bidResponse(.v2("2.x")), responseID: "a", noBidReason: 2))
        await harness.paste()
        await harness.renderAndWait()
        expectNotRendered(harness.session, "no bid (nbr 2, Invalid request)")
        #expect(harness.session.timeline.currentPlay?.title == "Nothing to render")
    }

    @Test func anInvalidResponse() async {
        let harness = SessionHarness(ParsedInput(kind: .invalid("not JSON")))
        await harness.paste()
        await harness.renderAndWait()
        expectNotRendered(harness.session, "not JSON")
    }

    @Test func anEmptyResponse() async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.renderAndWait()
        expectNotRendered(harness.session, "there is nothing to render")
    }

    @Test func noMarkupAtAll() async {
        let harness = await rendered(Fixtures.candidate(.none, winURL: nil))
        expectNotRendered(harness.session, "The bid has no markup, no display.curl and no win notice.")
    }

    @Test func markupByReferenceThatDoesNotLoad() async {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.none, markupURL: "https://cdn.example/creative.html")]))
        await harness.paste()
        harness.session.choose(.offline)
        await harness.renderAndWait()
        #expect(harness.session.renderProblems.count == 1)
        #expect(harness.session.renderProblems.first?.reason?.hasPrefix("The markup could not be fetched from display.curl") == true)
    }

    @Test func markupByReferenceThatLoadsIsANoteWithItsRequest() async {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.none, markupURL: "https://cdn.example/creative.html")]))
        harness.transport.respond("https://cdn.example/creative.html", body: "<div>curl</div>")
        await harness.paste()
        await harness.renderAndWait()
        let row = harness.session.lifecycleLog.first { $0.label == "markup delivered by display.curl" }
        #expect(row?.outcome == .note && row?.requests.map(\.url) == ["https://cdn.example/creative.html"])
        #expect(harness.session.renderProblems.isEmpty)
    }

    @Test func aWinNoticeThatDeliversTheMarkupWaitsForRealMode() async throws {
        let harness = await rendered(Fixtures.candidate(.none))
        let reason = "The markup is delivered by the win notice — switch to Real to fetch it."
        #expect(harness.session.renderProblems.map(\.outcome) == [.waiting(reason)])
        #expect(harness.session.timeline.currentPlay?.progress.stage == .waiting(reason))
        let win = try #require(harness.session.lifecycleLog.first { $0.event == .won })
        #expect(win.requests.map(\.url) == ["https://win.dsp.example/w?p=2.5"], "recorded, not sent: its row says so")
        #expect(await knowsWhatToExpect(harness.session))
        #expect(harness.session.expectedList?.notYet.map(\.state) == [.blocked(reason)], "what comes after it is held back")
    }

    @Test func aWinNoticeThatDeliversTheMarkupFiresOnceInRealMode() async throws {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.none)]))
        harness.transport.respond("https://win.dsp.example/w?p=2.5", body: "<div>won</div>")
        await harness.paste()
        harness.enterRealMode()
        await harness.renderAndWait()
        #expect(harness.session.phase == .ready)
        #expect(harness.session.lifecycleLog.filter { $0.event == .won }.map(\.requests.count) == [1])
        #expect(await knowsWhatToExpect(harness.session))
        #expect(harness.session.timeline.currentPlay?.progress.fired[.won] == 1)
        #expect(harness.session.timeline.currentPlay?.catalogue?.events.first?.requestCount == 1)
    }

    @Test func aWinNoticeThatFails() async {
        let transport = ScriptedTransport()
        transport.answer("https://win.dsp.example/w?p=2.5", ScriptedTransport.Answer(status: 500))
        let monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
        let session = AdSession(services: Fixtures.services(Fixtures.input([Fixtures.candidate(.none)]), recorder: KitRecorder()), monitor: monitor,
                                clock: ManualSessionClock(), browser: RecordingBrowser(), opensClickThroughs: { false }, parseDebounce: .zero)
        session.responseText = "response"
        await session.parseNow()
        session.requestRealMode()
        if let confirmation = session.realModeConfirmation { session.confirmRealMode(confirmation) }
        session.render()
        #expect(await Wait.until(timeout: .seconds(60)) { !session.renderProblems.isEmpty })
        #expect(session.renderProblems.count == 1)
        #expect(session.renderProblems.first?.reason?.hasPrefix("The win notice did not deliver markup") == true)
        #expect(session.lifecycleLog.first { $0.event == .won }?.requests.map(\.category) == [.win])
    }

    @Test func aNativeAdThatCannotBeRead() async {
        let harness = await rendered(Fixtures.candidate(.native("{}"), format: .native), native: nil)
        expectNotRendered(harness.session, "The Native markup could not be read; see the Inspector for its issues.")
    }

    @Test func aVASTChainThatFails() async {
        let harness = await rendered(video, resolved: Fixtures.vast(ads: 0, failure: .noAdsAfterWrapper))
        expectNotRendered(harness.session, "no ad of the VAST could play: error 303, No ads after wrapper")
        let log = harness.session.lifecycleLog
        #expect(log.map(\.label).suffix(3) == ["VAST resolved: 0 ads, error 303", "error 303", "not rendered"])
    }

    @Test func aVASTWithoutAds() async {
        let harness = await rendered(video, resolved: Fixtures.vast(ads: 0))
        expectNotRendered(harness.session, "the VAST has no ad")
    }

    @Test func aPodNoneOfWhoseAdsPlays() async {
        let harness = await rendered(video, resolved: Fixtures.vast(ads: 2))
        harness.session.report(.error(.noSupportedMedia, adIndex: 0))
        #expect(harness.session.renderProblems.isEmpty, "the other ad may play")
        harness.session.report(.error(.fileNotFound, adIndex: 1))
        expectNotRendered(harness.session, "no ad of the VAST could play: error 401, Media file not found")
    }

    @Test func anErrorFiredByHandOrAfterTheRenderIsNoFailureOfTheRender() async {
        let manual = await rendered(video)
        manual.session.fireManually(.error(.noSupportedMedia, adIndex: 0))
        #expect(manual.session.renderProblems.isEmpty)
        let late = await rendered(video)
        late.session.report(.rendered)
        late.session.report(.error(.mediaDisplayProblem, adIndex: 0))
        #expect(late.session.renderProblems.isEmpty)
    }

    @Test(arguments: [RendererLogOrigin.html, .native, .display]) func aRenderersOwnFailure(origin: RendererLogOrigin) async {
        let harness = await rendered(display)
        harness.session.rendererLog(RendererLogEntry(origin, .error, "it did not load"))
        expectNotRendered(harness.session, "it did not load")
    }

    @Test func whatACreativeLogsIsNoFailureOfTheRender() async {
        let harness = await rendered(display)
        harness.session.rendererLog(RendererLogEntry(.html, .error, "console.error: not loaded"))
        harness.session.rendererLog(RendererLogEntry(.html, .warning, "slow"))
        harness.session.rendererLog(RendererLogEntry(.vast, .error, "Media failed"))
        harness.session.rendererLog(RendererLogEntry(.openMeasurement, .error, "refused"))
        harness.session.report(.rendered)
        harness.session.rendererLog(RendererLogEntry(.html, .error, "The creative's web content process terminated"))
        #expect(harness.session.renderProblems.isEmpty)
        #expect(harness.session.timeline.currentPlay?.progress.stage == .onDevice)
    }

    @Test func aCreativeThatLoadsAfterAFailureIsOnTheDevice() async {
        let harness = await rendered(display)
        harness.session.rendererLog(RendererLogEntry(.html, .error, "The creative document failed to load"))
        harness.session.report(.rendered)
        #expect(harness.session.timeline.currentPlay?.progress.stage == .onDevice)
    }

    @Test func realModeThatEndsBeforeTheAdIsReady() async {
        let gate = ResolutionGate()
        let harness = SessionHarness(Fixtures.input([video]), gate: gate)
        await harness.paste()
        harness.enterRealMode()
        harness.session.render()
        #expect(await Wait.until(timeout: .seconds(60)) { gate.isWaiting })
        harness.session.useSimulatedMode()
        gate.open()
        #expect(harness.session.renderProblems.map(\.outcome) == [.notRendered("Real mode ended before the ad was ready: render again in this mode")])
    }

    // MARK: Expected events

    @Test func whatHasNotFiredYetIsListedWithWhen() async throws {
        let harness = await rendered(Fixtures.candidate(.image(ImageBanner(imageURL: "https://i.example/a.png")),))
        #expect(await knowsWhatToExpect(harness.session))
        let list = try #require(harness.session.expectedList)
        #expect(list.notYet.map(\.title) == ["rendered"])
        #expect(list.notYet.map(\.text) == ["when the image is on screen"])
        #expect(list.notApplicable.map(\.title) == ["viewable mrc50", "viewable mrc100", "click", "loss"])
        harness.session.report(.rendered)
        #expect(harness.session.expectedList?.notYet.isEmpty == true)
    }

    /// A player that drops a quartile: it is listed as not fired, and nothing else is.
    @Test func aDroppedQuartileIsMissing() async throws {
        let harness = AcceptanceSession(transport: CountingTransport())
        try await harness.render(#require(SampleLibrary.sample(id: "ortb26-vast30-skippable")))
        #expect(await knowsWhatToExpect(harness.session))
        for event: VASTEvent in [.loaded, .creativeView, .start, .firstQuartile, .progress(.percent(25)), .progress(.seconds(10)), .thirdQuartile, .complete] {
            if event == .creativeView { harness.session.report(.rendered) }
            harness.session.report(.video(event, adIndex: 0))
        }
        harness.session.report(.companionView(adIndex: 0, companionIndex: 0))
        let list = try #require(harness.session.expectedList)
        #expect(list.notYet.map(\.title) == ["VAST midpoint"])
        #expect(list.notYet.map(\.text) == ["the ad has ended"])
        #expect(list.notYet.first?.event.requests.map(\.template) == ["https://tracker.example/vast30/midpoint"])
    }

    @Test func aClickThroughThatCoversTheAdHoldsItsViewabilityBack() async throws {
        var candidate = Fixtures.candidate(.image(ImageBanner(imageURL: "https://i.example/a.png", link: AdLink(url: "https://landing.example/"))))
        candidate.adcomEvents = [AdcomEvent(type: 3, method: 1, url: "https://view.example/50")]
        let harness = await rendered(candidate)
        #expect(await knowsWhatToExpect(harness.session))
        harness.session.report(.rendered)
        #expect(harness.session.expectedList?.notYet.map(\.text) == ["after 1 s with 50 % in view"])
        harness.session.fireManually(.click(assetID: nil))
        #expect(harness.session.foreground != nil)
        #expect(harness.session.expectedList?.notYet.map(\.text) == ["the in-app browser covers the ad"])
        harness.session.returnToApp()
        harness.session.setVisibleFraction(0.3)
        #expect(harness.session.expectedList?.notYet.map(\.text) == ["30 % in view: it needs 50 %"])
    }

    @Test func anEndedPlayKeepsWhatItCameTo() async throws {
        let harness = await rendered(display)
        #expect(await knowsWhatToExpect(harness.session))
        await harness.renderAndWait()
        let first = try #require(harness.session.timeline.plays.first)
        #expect(first.endedSummary == ExpectedEvents.Summary(fired: 1, blocked: 1))
        let progress = harness.session.timelineProgress(of: first)
        let list = try ExpectedList(#require(first.catalogue), progress: progress)
        #expect(list.title(of: .notYet) == "Not reached")
        #expect(list.notYet.map(\.text) == ["the play ended first"])
    }

    @Test func theNewestCatalogueWinsWhateverOrderTheyArriveIn() async {
        let timeline = SessionTimeline(clock: ManualSessionClock())
        timeline.begin(.render, candidateID: "0.0", replay: 0, device: "Pixel 8", placement: .inFeed, mode: .simulated)
        let first = timeline.nextCatalogueRevision()
        let second = timeline.nextCatalogueRevision()
        timeline.expect(ExpectedEvents.Catalogue(adCount: 2), revision: second, in: 1)
        timeline.expect(ExpectedEvents.Catalogue(adCount: 1), revision: first, in: 1)
        #expect(timeline.currentPlay?.catalogue?.adCount == 2)
        timeline.expect(ExpectedEvents.Catalogue(adCount: 3), revision: timeline.nextCatalogueRevision(), in: 99)
        #expect(timeline.plays.count == 1, "a play the log has forgotten")
    }

    /// A Native video's VAST is known after the ad: its events join the others.
    @Test func aNativeVideosEventsJoinOnceItsVASTIsResolved() async {
        var native = Fixtures.native
        native.assets.append(NativeAsset(id: 2, content: .video(vastTag: "https://vast.example/tag")))
        let harness = await rendered(Fixtures.candidate(.native("{}"), format: .native), native: native)
        #expect(await knowsWhatToExpect(harness.session))
        #expect(harness.session.timeline.currentPlay?.catalogue?.adCount == 0)
        _ = await harness.session.resolveVAST(.url("https://vast.example/tag"))
        #expect(await Wait.until(timeout: .seconds(60)) { harness.session.timeline.currentPlay?.catalogue?.adCount == 1 })
    }

    // MARK: Bounds

    @Test func theLogKeepsItsNewestRowsAndCountsTheRest() async {
        let harness = await rendered(display)
        let before = harness.session.lifecycleLog.count
        for _ in 0..<600 { harness.session.report(.closed) }
        let timeline = harness.session.timeline
        #expect(timeline.entries.count == SessionTimeline.rowCapacity)
        #expect(timeline.droppedRows == before + 600 - SessionTimeline.rowCapacity)
        #expect(timeline.plays.first?.droppedRows == timeline.droppedRows)
        #expect(zip(timeline.entries, timeline.entries.dropFirst()).allSatisfy { $0.id + 1 == $1.id })
        // A row the log has dropped is settled without a trace.
        timeline.settle(1, requests: [], count: 3)
        #expect(timeline.entry(1) == nil)
    }

    @Test func theLogForgetsItsOldestPlays() {
        let timeline = SessionTimeline(clock: ManualSessionClock())
        for index in 0..<(SessionTimeline.playCapacity + 10) {
            timeline.endPlay(ExpectedEvents.Progress())
            timeline.begin(.render, candidateID: "0.0", replay: index, device: "Pixel 8", placement: .inFeed, mode: .simulated)
            timeline.append("render", origin: "simulator", outcome: .note, mode: .simulated)
        }
        #expect(timeline.plays.count == SessionTimeline.playCapacity)
        #expect(timeline.plays.first?.replay == 10)
        #expect(timeline.entries.count == SessionTimeline.playCapacity && timeline.droppedRows == 10)
        #expect(Set(timeline.entries.compactMap(\.playID)) == Set(timeline.plays.map(\.id)))
    }

    @Test func aRowKeepsABoundedNumberOfRequestsAndCountsThemAll() async {
        let harness = await rendered(display) { services in
            services.trackingRequests = { event, _, _, _, _, _ in
                event == .rendered ? (0..<350).map { TrackerRequest(category: .impression, trigger: "i", source: "s", template: "https://i.example/\($0)",
                                                                   url: "https://i.example/\($0)") } : []
            }
        }
        harness.session.report(.rendered)
        let row = harness.session.lifecycleLog.first { $0.event == .rendered }
        #expect(row?.outcome == .fired(requests: 350))
        #expect(row?.requests.count == LifecycleLogEntry.requestLimit)
        #expect(row.map { TimelineText.outcome($0, requests: $0.requests) } == "impression ×100, 250 more: 100 recorded")
    }

    @Test func clearingKeepsThePlayOnTheDevice() async {
        let harness = await rendered(display)
        harness.session.report(.rendered)
        await harness.renderAndWait()
        harness.session.report(.rendered)
        harness.session.clearLifecycleLog()
        #expect(harness.session.lifecycleLog.isEmpty)
        #expect(harness.session.timeline.plays.map(\.replay) == [1])
        #expect(harness.session.timeline.currentPlay?.progress.fired[.rendered] == 1, "what it fired is not forgotten")
        harness.session.report(.rendered)
        #expect(harness.session.lifecycleLog.map(\.outcome) == [.alreadyFired])
    }
}
