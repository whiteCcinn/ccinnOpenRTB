import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// What the timeline's rows say, which of them a filter shows, and the text it copies.
@MainActor
@Suite("Timeline presentation")
struct TimelinePresentationTests {
    private func request(_ category: TrackerCategory = .event, _ state: NetworkEntryState = .simulated, delivery: NetworkDelivery = .simulated,
                         mode: TrackingMode = .simulated, note: String? = nil, unknown: [String] = [], url: String = "https://t.example/e") -> NetworkEntry {
        NetworkEntry(sequence: 1, category: category, trigger: "t", source: "bid 0.0 › VAST", template: url, url: url, state: state, unknownMacros: unknown,
                     delivery: delivery, sessionMode: mode, note: note)
    }

    private func row(_ outcome: LifecycleLogEntry.Outcome, event: AdLifecycleEvent? = nil, label: String = "label", origin: String = "renderer",
                     why: String? = nil, mode: SessionMode = .simulated, offset: Double? = 0.18, requests: [NetworkEntry] = []) -> LifecycleLogEntry {
        LifecycleLogEntry(id: 1, playID: 1, time: Date(timeIntervalSince1970: 0), offset: offset, label: event?.label ?? label, origin: origin, event: event,
                          why: why, mode: mode, outcome: outcome, requests: requests)
    }

    // MARK: Requests

    @Test func aRequestNeverSentIsNeverCalledSent() {
        #expect(RequestOutcome(request()).text == "recorded, not sent")
        #expect(RequestOutcome(request(delivery: .offline)).text == "recorded, not sent (Offline)")
        #expect(RequestOutcome(request(.content, .blocked, delivery: .offline)).text == "recorded, not sent (Offline)")
        #expect(RequestOutcome(request(.navigation, note: "Opens Google Play")).text == "not requested: Opens Google Play")
        #expect(RequestOutcome(request(.navigation, delivery: .browser)).text == "opened in the Mac's browser")
        #expect(RequestOutcome(request(mode: .real, note: "Not sent: a new render started")).text == "not sent: a new render started")
        #expect(RequestOutcome(request(mode: .real, note: "Not sent")).text == "not sent")
        #expect(RequestOutcome(request(.creative, .blocked, delivery: .blocked)).text == "blocked")
        for entry in [request(), request(delivery: .offline), request(.navigation), request(.creative, .blocked, delivery: .blocked), request(mode: .real)] {
            #expect(RequestOutcome(entry).kind != .sent)
        }
    }

    @Test func aRequestThatWasSentSaysHowItWent() {
        #expect(RequestOutcome(request(.event, .completed(status: 204), delivery: .network, mode: .real)) .kind == .sent)
        #expect(RequestOutcome(request(.event, .completed(status: 302), delivery: .network, mode: .real)).text.hasPrefix("HTTP 302"))
        #expect(RequestOutcome(request(.event, .completed(status: 404), delivery: .network, mode: .real)).kind == .failed)
        #expect(RequestOutcome(request(.event, .failed("timed out"), delivery: .network, mode: .real)).text == "failed: timed out")
        #expect(RequestOutcome(request(.event, .pending, delivery: .network, mode: .real)).kind == .pending)
        #expect(RequestOutcome(request(.content, .completed(status: 200), delivery: .local)).text == "loaded on this Mac")
        #expect(RequestOutcome(request(.content, .completed(status: 200), delivery: .network)).kind == .loaded, "content is no tracker")
    }

    @Test func aTallyCountsEveryOutcomeAndTheMostPressingLeads() {
        let tally = RequestTally([request(), request(.event, .completed(status: 200), delivery: .network), request(.event, .completed(status: 500), delivery: .network),
                                  request(unknown: ["[X]"])])
        #expect(tally.total == 4 && tally.text == "2 recorded · 1 sent · 1 failed")
        #expect(tally.worst == .failed && tally.unknownMacros == 1 && tally.hasProblem)
        #expect(!RequestTally([request()]).hasProblem && RequestTally().text.isEmpty)
        #expect(RequestTally([request(unknown: ["[X]"])]).hasProblem)
    }

    // MARK: Formats

    @Test func offsets() {
        #expect(TimelineFormat.offset(0.184) == "+0.18 s")
        #expect(TimelineFormat.offset(12.4) == "+12.40 s")
        #expect(TimelineFormat.offset(59.999) == "+0:59.9", "never a minute early")
        #expect(TimelineFormat.offset(62.53) == "+1:02.5")
        #expect(TimelineFormat.offset(-1) == "+0.00 s")
        for value in [Double.nan, .infinity, 1e300] { #expect(!TimelineFormat.offset(value).isEmpty) }
    }

    @Test func produced() {
        #expect(TimelineFormat.produced([request(.impression), request(.impression), request(.event)], count: 3) == "impression ×2, event")
        #expect(TimelineFormat.produced([request(.billing)], count: 3) == "billing, 2 more")
        #expect(TimelineFormat.produced([], count: 0).isEmpty)
    }

    @Test func aSingleAdNeedsNoNumber() {
        #expect(AdLifecycleEvent.video(.midpoint, adIndex: 0).title(podSize: 1) == "VAST midpoint")
        #expect(AdLifecycleEvent.video(.midpoint, adIndex: 0).title(podSize: 2) == "VAST midpoint · ad 1")
        #expect(AdLifecycleEvent.video(.midpoint, adIndex: 11).title(podSize: 1) == "VAST midpoint · ad 12", "never another ad's number")
        #expect(AdLifecycleEvent.rendered.title(podSize: 1) == "rendered")
        let error = ExpectedEvent(subject: .lifecycle(.error(.undefinedError, adIndex: 1)), trigger: .conditional, moment: .onlyIf("x"))
        #expect(error.title(podSize: 2) == "VAST error · ad 2", "no code of its own")
    }

    // MARK: Causes

    @Test func causes() {
        func cause(_ event: AdLifecycleEvent, _ origin: String = "renderer", _ context: EventCause.Context = EventCause.Context()) -> String {
            EventCause.text(for: event, origin: origin, in: context)
        }
        #expect(cause(.won, "exchange") == "the bid won: the exchange sends it")
        #expect(cause(.rendered, "renderer", EventCause.Context(markup: .vast(.xml("")))) == "first frame of the ad")
        #expect(cause(.viewable(.mrc50), "viewability") == "50 % in view for 1 s")
        #expect(cause(.videoViewability(.viewable, adIndex: 0), "viewability") == "50 % in view for 2 s of playback")
        #expect(cause(.video(.midpoint, adIndex: 0), "renderer", EventCause.Context(duration: 15)) == "50 % of 15 s")
        #expect(cause(.video(.midpoint, adIndex: 0), "manual") == "you (Fire)")
        #expect(cause(.error(.fileNotFound, adIndex: 0), "manual") == "you (Error)")
        #expect(cause(.error(.fileNotFound, adIndex: 0)) == "Media file not found")
        #expect(cause(.video(.skip, adIndex: 0), "renderer", EventCause.Context(playhead: 5.5)) == "the user, at 5.5 s")
        #expect(cause(.video(.pause, adIndex: 0), "renderer", EventCause.Context(coveredBy: "Google Play")) == "Google Play covers the app")
        #expect(cause(.video(.pause, adIndex: 0), "renderer", EventCause.Context(fractionInView: 0.2, pausesOutOfView: true)) == "out of view")
        #expect(cause(.video(.pause, adIndex: 0), "renderer", EventCause.Context(fractionInView: 0.2)) == "the user", "a full-screen player does not pause for that")
        #expect(cause(.video(.resume, adIndex: 0), "renderer", EventCause.Context(playhead: 3, pausedWhy: "Google Play covers the app")) == "back in the app")
        #expect(cause(.video(.resume, adIndex: 0), "renderer", EventCause.Context(playhead: 3, pausedWhy: "out of view")) == "in view again")
        #expect(cause(.video(.resume, adIndex: 0), "renderer", EventCause.Context(playhead: 3, pausedWhy: "the user, at 2 s")) == "the user, at 3 s")
        #expect(cause(.click(assetID: nil), "renderer", EventCause.Context(markup: .html(""))) == "the creative opened a link")
        #expect(cause(.click(assetID: 2), "renderer", EventCause.Context(markup: .native(""))) == "the user")
        #expect(cause(.verificationNotExecuted(adIndex: 0, verificationIndex: 0, reason: .loadFailed), "OM") == "the verification script did not load")
    }

    // MARK: Filter

    @Test func trackersAreRowsThatProducedOne() {
        let filter = TimelineFilter(kind: .trackers)
        let tracker = row(.fired(requests: 1), event: .rendered, requests: [request(.billing)])
        #expect(filter.shows(tracker, requests: tracker.requests))
        let navigation = row(.fired(requests: 1), requests: [request(.navigation)])
        #expect(!filter.shows(navigation, requests: navigation.requests))
        #expect(!filter.shows(row(.note), requests: []) && !filter.shows(row(.fired(requests: 0), event: .closed), requests: []))
    }

    @Test func problemsAreWhatWentWrong() {
        let filter = TimelineFilter(kind: .problems)
        for outcome in [LifecycleLogEntry.Outcome.alreadyFired, .contradictsOutcome, .ignored("x"), .notRendered("x"), .waiting("x")] {
            #expect(filter.shows(row(outcome), requests: []), "\(outcome)")
        }
        #expect(filter.shows(row(.fired(requests: 1), event: .error(.fileNotFound, adIndex: 0)), requests: [request(.error)]))
        #expect(filter.shows(row(.fired(requests: 1)), requests: [request(.event, .completed(status: 404), delivery: .network)]))
        #expect(filter.shows(row(.fired(requests: 1)), requests: [request(unknown: ["[X]"])]))
        #expect(!filter.shows(row(.fired(requests: 1), event: .rendered), requests: [request()]), "recorded in Simulated mode is no problem")
        #expect(!filter.shows(row(.note), requests: []) && !filter.shows(row(.fired(requests: 0), event: .closed), requests: []))
        let expected = ExpectedEvent(subject: .lifecycle(.rendered), trigger: .automatic, moment: .firstFrame, requests: [], requestCount: 1)
        #expect(!filter.shows(expected, title: "rendered"), "what has not happened yet is no problem")
    }

    @Test func theSearchLooksInLabelsCausesAndURLs() {
        let entry = row(.fired(requests: 1), event: .rendered, why: "first frame", requests: [request(url: "https://tracker.example/Imp?cb=1")])
        for needle in ["RENDERED", "first frame", "tracker.example", "imp?cb", "vast", "  rendered "] {
            #expect(TimelineFilter(search: needle).shows(entry, requests: entry.requests), "\(needle)")
        }
        #expect(!TimelineFilter(search: "quartile").shows(entry, requests: entry.requests))
        #expect(TimelineFilter(search: "   ").isActive == false)
        #expect(TimelineFilter(search: "Real mode").shows(row(.notRendered("Real mode ended")), requests: []), "a reason too")
    }

    // MARK: Text

    @Test func aRowAsText() {
        let entry = row(.fired(requests: 1), event: .rendered, why: "first frame of the ad", requests: [request(.billing, unknown: ["[X]"])])
        #expect(TimelineText.row(entry, podSize: 1, requests: entry.requests) == """
        +0.18 s   rendered — first frame of the ad — billing: 1 recorded
                  billing · recorded, not sent · https://t.example/e [unknown: [X]]
        """)
        #expect(TimelineText.row(row(.notRendered("no markup"), label: "not rendered"), podSize: 0, requests: []) == "+0.18 s   not rendered — no markup")
        #expect(TimelineText.row(row(.note, label: "Real mode on", origin: "mode", mode: .real), podSize: 0, requests: []) == "+0.18 s   -- Real mode on --")
        #expect(TimelineText.row(row(.fired(requests: 0), event: .closed, why: "the user"), podSize: 0, requests: []) == "+0.18 s   close — the user — sends nothing")
        #expect(TimelineText.row(row(.alreadyFired, event: .rendered), podSize: 0, requests: []) == "+0.18 s   rendered — already fired in this play")
    }

    @Test func aRowAsOneSpokenSentence() {
        let entry = row(.fired(requests: 1), event: .rendered, why: "first frame of the ad", requests: [request(.billing)])
        #expect(TimelineRowHeading.spoken(entry, podSize: 1, requests: entry.requests)
            == "0.18 seconds in, rendered, first frame of the ad, billing: 1 recorded")
        #expect(TimelineRowHeading.tooltip(entry, podSize: 1, requests: entry.requests).contains("rendered — first frame of the ad"))
    }

    @Test func droppedRowsAreSaid() {
        #expect(TimelineText.timeline([], droppedRows: 12, current: { $0 }) == "The 12 oldest rows are gone: the log keeps 500.\n")
        #expect(TimelineText.dropped(1) == "The oldest row is gone: the log keeps 500.")
        #expect(TimelineText.droppedInPlay(3) == "The first 3 rows of this play are gone.")
    }

    @Test func aWholeSessionAsText() async throws {
        let harness = AcceptanceSession(transport: CountingTransport())
        harness.session.macros.deterministic = true
        try await harness.render(#require(SampleLibrary.sample(id: "ortb30-display-banner")))
        #expect(await Wait.until(timeout: .seconds(60)) { harness.session.timeline.currentPlay?.catalogue != nil })
        harness.clock.set(0.5)
        harness.session.report(.rendered)
        let sections = harness.session.timelineSections()
        let text = TimelineText.timeline(sections, droppedRows: 0, current: harness.session.current)
        for line in ["2 of 3 expected events fired · 1 not yet", "+0.50 s   rendered — the image is on screen — billing, event, impression: 3 recorded",
                     "Not yet (1)", "viewable mrc50 — after 1 s with 50 % in view — would send 1 request", "If the user acts, or it fails (1)",
                     "click — when the user taps the image — would send 2 requests", "Not applicable (2)"] {
            #expect(text.contains(line), "\(line)\nin\n\(text)")
        }
    }

    // MARK: Sections

    @Test func rowsFollowTheirRequestsInFlight() async throws {
        let transport = ScriptedTransport()
        transport.answer("https://bill.example/", ScriptedTransport.Answer(status: 503, delay: .milliseconds(20)))
        let monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
        var services = Fixtures.services(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]), recorder: KitRecorder())
        services.trackingRequests = { event, _, _, _, _, _ in
            event == .rendered ? [TrackerRequest(category: .billing, trigger: "billing", source: "burl", template: "https://bill.example/", url: "https://bill.example/")] : []
        }
        let session = AdSession(services: services, monitor: monitor, clock: ManualSessionClock(), browser: RecordingBrowser(),
                                opensClickThroughs: { false }, parseDebounce: .zero)
        session.responseText = "response"
        await session.parseNow()
        session.requestRealMode()
        session.confirmRealMode(try #require(session.realModeConfirmation))
        session.render()
        #expect(await Wait.until(timeout: .seconds(60)) { session.phase == .ready })
        session.report(.rendered)
        let recorded = try #require(session.lifecycleLog.first { $0.event == .rendered }).requests
        #expect(recorded.map(\.state) == [.pending], "as it was when it was dispatched")
        await monitor.waitUntilIdle()
        #expect(RequestTally(session.current(recorded)).text == "1 failed")
        #expect(session.timelineSections(TimelineFilter(kind: .problems)).flatMap(\.rows).map(\.event) == [.rendered])
        monitor.clear()
        #expect(session.current(recorded).map(\.url) == ["https://bill.example/"], "what it recorded once the monitor has forgotten it")
    }

    @Test func aFilterLeavesOutPlaysWithNothingToShow() async {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]))
        await harness.paste()
        await harness.renderAndWait()
        await harness.renderAndWait()
        harness.session.report(.rendered)
        harness.session.report(.rendered)
        #expect(harness.session.timelineSections().count == 2)
        let problems = harness.session.timelineSections(TimelineFilter(kind: .problems))
        #expect(problems.map { $0.play?.replay } == [1] && problems.first?.rows.map(\.outcome) == [.alreadyFired])
        #expect(problems.first.map { RequestTally($0.requests).total } == 3, "the header still counts the whole play")
        #expect(harness.session.timelineSections(TimelineFilter(search: "no such thing")).isEmpty)
    }

    @Test func whatIsOpen() {
        let model = TimelineViewModel()
        #expect(model.isOpen(play: 2, isNewest: true) && !model.isOpen(play: 1, isNewest: false))
        model.toggle(play: 1, isNewest: false)
        model.toggle(play: 2, isNewest: true)
        #expect(model.isOpen(play: 1, isNewest: false) && !model.isOpen(play: 2, isNewest: true))
        #expect(!model.isOpen(play: 3, isNewest: false))
        model.filter.kind = .problems
        #expect(model.isOpen(play: 3, isNewest: false), "a filtered timeline shows what it found")
        #expect(model.isOpen(.notYet, in: 1) && !model.isOpen(.onlyIf, in: 1) && !model.isOpen(.notApplicable, in: 1))
        model.toggle(.notYet, in: 1)
        #expect(!model.isOpen(.notYet, in: 1) && model.isOpen(.notYet, in: 2))
    }
}
