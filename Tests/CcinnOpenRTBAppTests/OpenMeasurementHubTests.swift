import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// Runs nothing: records what the hub asks for, and reports what a test tells it to.
@MainActor
final class FakeOMRunner: OMScriptRunning {
    var onReport: ((OMScriptReport) -> Void)?
    private(set) var started: [OMScript] = []
    /// What each started script got first (its session's past), in start order.
    private(set) var pasts: [String?] = []
    private(set) var published: [(json: String, key: Int)] = []
    private(set) var finished: [Int] = []
    private(set) var teardowns: [String] = []

    private(set) var isTornDown = false

    /// Like the real runner, nothing starts after a teardown.
    func start(_ script: OMScript, past: String?) {
        guard !isTornDown else { return }
        started.append(script)
        pasts.append(past)
    }
    func publish(_ json: String, key: Int) { published.append((json, key)) }
    func finish(key: Int) { finished.append(key) }
    func teardown(reason: String) {
        teardowns.append(reason)
        isTornDown = true
    }
    func report(_ report: OMScriptReport) { onReport?(report) }

    /// The event types published so far, in order (all keys).
    var types: [String] {
        published.flatMap { batch -> [String] in
            guard case let .array(events)? = try? JSONValue.parse(batch.json) else { return [] }
            return events.compactMap { if case let .object(members) = $0, case let .string(type)? = members["type"] { type } else { nil } }
        }
    }
}

@MainActor
final class FakeOMHost: OMHubHost {
    let monitor = NetworkMonitor(transport: OfflineTransport(), publishInterval: .zero)
    let device = RendererFixtures.phone
    private(set) var logs: [RendererLogEntry] = []
    private(set) var failures: [(adIndex: Int, verificationIndex: Int, reason: VASTVerificationFailure)] = []

    func rendererLog(_ entry: RendererLogEntry) { logs.append(entry) }
    func verificationScriptFailed(adIndex: Int, verificationIndex: Int, reason: VASTVerificationFailure) {
        failures.append((adIndex, verificationIndex, reason))
    }
    func networkSource(_ source: String) -> String { source + " · replay 1" }

    var messages: [String] { logs.map(\.message) }
}

extension NetworkEntry {
    /// The message of a failed entry.
    var failure: String? { if case let .failed(message) = state { message } else { nil } }
}

@MainActor
final class RecordingSink: OMEventSink {
    private(set) var batches: [String] = []
    func publishOpenMeasurement(_ json: String) { batches.append(json) }
}

@MainActor
@Suite("Open Measurement hub")
struct OpenMeasurementHubTests {
    private static let geometry = OMGeometry(viewportWidth: 402, viewportHeight: 874, ad: OMRect(x: 41, y: 700, width: 320, height: 50),
                                             onScreen: OMRect(x: 41, y: 700, width: 320, height: 50), percentageInView: 100)
    private static let half = OMGeometry(viewportWidth: 402, viewportHeight: 874, ad: OMRect(x: 41, y: 700, width: 320, height: 50),
                                         onScreen: OMRect(x: 41, y: 700, width: 320, height: 25), percentageInView: 50, reasons: [.clipped])

    private static func resource(_ ad: Int, _ index: Int, vendor: String = "v.example-omid") -> OMVerificationResource {
        OMVerificationResource(origin: .vast(adIndex: ad, verificationIndex: index), vendorKey: vendor, scriptURL: "https://v.example/omid-\(ad)-\(index).js",
                               parameters: "p=\(ad)", source: "bid 0.0 › VAST › InLine Ad[\(ad + 1)] › AdVerifications/Verification '\(vendor)'/JavaScriptResource",
                               parentID: nil)
    }

    private struct Rig {
        let hub: OpenMeasurementHub
        let host: FakeOMHost
        let runner: FakeOMRunner
    }

    private func rig(_ kind: OMRenderSessions.Kind = .vast(creativeType: .video, ads: Array(repeating: OMVideoProperties(skippable: false, skipOffset: nil, autoPlay: true, position: .standalone), count: 2)),
                     resources: @escaping OpenMeasurementHub.Resources = { [Self.resource($0, 0)] }, real: Bool = false,
                     geometryInterval: Duration = .zero, grace: Duration = .seconds(3)) -> Rig {
        let host = FakeOMHost()
        if real { host.monitor.mode = .real }
        let runner = FakeOMRunner()
        let environment = OMEnvironment(partner: .simulator, appID: "com.example.app", device: host.device, contentURL: nil)
        let hub = OpenMeasurementHub(host: host, sessions: OMRenderSessions(kind: kind, environment: environment, geometry: Self.geometry),
                                     resources: resources, makeRunner: { runner }, geometryInterval: geometryInterval, registrationGrace: grace,
                                     now: { Date(timeIntervalSince1970: 1_700_000_000) })
        return Rig(hub: hub, host: host, runner: runner)
    }

    // MARK: Scripts

    @Test func inSimulatedModeAScriptIsRecordedNotLoaded() throws {
        let rig = rig()
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        #expect(rig.runner.started.isEmpty)
        let entry = try #require(rig.host.monitor.liveEntries.first { $0.category == .verification })
        #expect(entry.trigger == "OM verification script (ad 1 of 2)")
        #expect(entry.url == "https://v.example/omid-0-0.js")
        #expect(entry.isScript)
        #expect(entry.state == .simulated)
        #expect(entry.source.hasSuffix("JavaScriptResource · replay 1"))
        #expect(rig.host.messages.contains { $0.hasPrefix("Session · ad 1 of 2 started (native · video, partner CcinnOpenRTB 1.0): v.example-omid") })
        #expect(rig.host.messages.contains { $0.contains("recorded, not loaded") })
        #expect(rig.host.logs.allSatisfy { $0.origin == "OM" })
        // The events are still computed and shown.
        #expect(rig.hub.eventTypes(of: 0) == ["sessionStart", "geometryChange", "loaded"])
        #expect(rig.runner.published.isEmpty, "no runner without a script to run")
        #expect(rig.host.messages.contains("Session · ad 1 of 2 → loaded (not skippable, autoplay, standalone)"))
    }

    @Test func inRealModeTheScriptLoadsAndItsOutcomeFinishesItsEntry() throws {
        let rig = rig(real: true)
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        let script = try #require(rig.runner.started.first)
        #expect(script.key == 0 && script.resource == Self.resource(0, 0) && !script.injectionID.isEmpty)
        let entry = try #require(rig.host.monitor.liveEntries.first { $0.id == script.entryID })
        #expect(entry.delivery == .renderer && entry.state == .pending)
        rig.runner.report(.loaded(script))
        #expect(rig.host.monitor.liveEntries.first { $0.id == script.entryID }?.status == 200)
        #expect(rig.host.messages.contains("v.example-omid's verification script loaded"))
        rig.runner.report(.service(script, .observer(vendorKey: "v.example-omid", injectionID: script.injectionID)))
        rig.runner.report(.service(script, .listeners(types: ["impression", "geometryChange"], injectionID: script.injectionID)))
        rig.runner.report(.service(script, .note("attest() is not supported by the simulator")))
        #expect(rig.host.messages.contains("v.example-omid registered a session observer"))
        #expect(rig.host.messages.contains("v.example-omid listens to impression, geometryChange"))
        #expect(rig.host.logs.contains { $0.level == .warning && $0.message == "v.example-omid: attest() is not supported by the simulator" })
    }

    @Test func aVASTScriptThatFailsReportsToTheSessionAndANativeOneDoesNot() throws {
        let rig = rig(real: true)
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        let script = try #require(rig.runner.started.first)
        rig.runner.report(.failed(script, "The verification script failed to load (an HTTP error or a network error)"))
        #expect(rig.host.failures.map(\.adIndex) == [0] && rig.host.failures.map(\.verificationIndex) == [0])
        #expect(rig.host.failures.map(\.reason) == [.loadFailed])
        #expect(rig.host.monitor.liveEntries.first { $0.id == script.entryID }?.failure?.contains("failed to load") == true)
        #expect(rig.host.messages.contains { $0.contains("its verificationNotExecuted fires with reason 3") })

        let native = OMVerificationResource(origin: .native(trackerIndex: 1), vendorKey: nil, scriptURL: "https://n.example/omid.js", parameters: nil,
                                            source: "bid 0.0 › native › eventtrackers[1]", parentID: nil)
        let nativeRig = self.rig(.display(adSessionType: .native, creativeType: .nativeDisplay, video: nil), resources: { _ in [native] }, real: true)
        nativeRig.hub.handle(.rendered, playback: nil)
        let nativeScript = try #require(nativeRig.runner.started.first)
        nativeRig.runner.report(.failed(nativeScript, "timeout"))
        #expect(nativeRig.host.failures.isEmpty)
        #expect(nativeRig.host.messages.contains("n.example: timeout"))
    }

    @Test func aRemovedScriptEndsItsEntryWithTheReason() throws {
        let rig = rig(real: true)
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        let script = try #require(rig.runner.started.first)
        rig.runner.report(.removed(script, "Real mode ended before the verification script loaded"))
        #expect(rig.host.monitor.liveEntries.first { $0.id == script.entryID }?.failure == "Real mode ended before the verification script loaded")
        #expect(rig.host.failures.isEmpty)
    }

    @Test func atMostTwentyScriptsLoad() {
        let rig = rig(resources: { ad in (0..<25).map { Self.resource(ad, $0) } }, real: true)
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        #expect(rig.runner.started.count == OpenMeasurementHub.maxScripts)
        let refused = rig.host.monitor.liveEntries.filter { $0.category == .verification && $0.failure?.hasPrefix("Not loaded: more than") == true }
        #expect(refused.count == 5)
        // The player refused them: their verificationNotExecuted fires with reason 1.
        #expect(rig.host.failures.map(\.reason) == Array(repeating: .rejected, count: 5))
        #expect(rig.host.failures.map(\.verificationIndex) == Array(20..<25))
    }

    @Test func aScriptThatNeverRegistersIsCalledOut() async throws {
        let rig = rig(real: true, grace: .milliseconds(20))
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        let script = try #require(rig.runner.started.first)
        rig.runner.report(.loaded(script))
        #expect(await Wait.until(timeout: .seconds(30)) { rig.host.messages.contains { $0.contains("registered no session observer") } })
    }

    // MARK: Events

    @Test func eventsGoOutAsOneBatchPerSessionWithTheWireShape() throws {
        let rig = rig(real: true)
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        #expect(rig.runner.published.count == 1)
        let batch = try #require(rig.runner.published.first)
        #expect(batch.key == 0)
        guard case let .array(events) = try JSONValue.parse(batch.json) else { Issue.record("not an array"); return }
        let ids = Set(events.compactMap { if case let .object(m) = $0, case let .string(id)? = m["adSessionId"] { id } else { nil } })
        #expect(ids.count == 1)
        #expect(events.allSatisfy { if case let .object(m) = $0 { m["timestamp"] == .double(1_700_000_000_000) || m["timestamp"] == .int(1_700_000_000_000) } else { false } })
        rig.hub.handle(.video(.complete, adIndex: 0), playback: nil)
        let last = try #require(rig.runner.published.last)
        guard case let .array(finish) = try JSONValue.parse(last.json), case let .object(members)? = finish.last else { Issue.record("no finish"); return }
        #expect(members["type"] == .string("sessionFinish"))
        #expect(members["data"] == nil)
        #expect(rig.runner.finished == [0])
        // Ad 2 is a new session with a new id.
        rig.hub.handle(.video(.loaded, adIndex: 1), playback: nil)
        #expect(rig.runner.published.last?.key == 1)
        #expect(rig.runner.published.last?.json.contains(ids.first ?? "") == false)
    }

    @Test func anHTMLCreativeGetsItsSessionsEventsEvenWhenItAttachesLate() throws {
        let rig = rig(.display(adSessionType: .html, creativeType: .htmlDisplay, video: nil), resources: { _ in [] })
        let early = RecordingSink()
        rig.hub.attachCreative(early)
        rig.hub.handle(.rendered, playback: nil)
        #expect(early.batches.count == 1)
        #expect(rig.host.messages.contains { $0.contains("the creative's own verification scripts can register") })
        let late = RecordingSink()
        rig.hub.attachCreative(late)
        #expect(late.batches.count == 1)
        // sessionStart first, the latest geometry after the other events.
        #expect(late.batches.first == rig.hub.replayBatch(of: 0))
        #expect(late.batches.first.map { types(in: $0) } == ["sessionStart", "loaded", "impression", "geometryChange"])
        rig.hub.creativeReported(.observer(vendorKey: "creative.example-omid", injectionID: nil))
        rig.hub.creativeReported(.listeners(types: ["impression"], injectionID: nil))
        #expect(rig.host.messages.contains("A script in the creative registered a session observer (creative.example-omid)"))
        #expect(rig.host.messages.contains("A script in the creative listens to impression"))
    }

    private func types(in json: String) -> [String] {
        guard case let .array(events)? = try? JSONValue.parse(json) else { return [] }
        return events.compactMap { if case let .object(m) = $0, case let .string(type)? = m["type"] { type } else { nil } }
    }

    @Test func geometryIsCoalescedAndOnlyNewViewabilityIsLogged() {
        let rig = rig(.display(adSessionType: .html, creativeType: .htmlDisplay, video: nil), resources: { _ in [] }, geometryInterval: .seconds(3600))
        let sink = RecordingSink()
        rig.hub.attachCreative(sink)
        rig.hub.handle(.rendered, playback: nil)
        let before = rig.hub.eventTypes(of: 0).count
        rig.hub.geometryChanged(Self.half)          // the first one goes at once
        #expect(rig.hub.eventTypes(of: 0).count == before + 1)
        let moved = OMGeometry(viewportWidth: 402, viewportHeight: 874, ad: OMRect(x: 41, y: 650, width: 320, height: 50),
                               onScreen: OMRect(x: 41, y: 650, width: 320, height: 25), percentageInView: 50, reasons: [.clipped])
        rig.hub.geometryChanged(Self.geometry)      // held back …
        rig.hub.geometryChanged(moved)              // … and replaced
        #expect(rig.hub.eventTypes(of: 0).count == before + 1)
        rig.hub.flushGeometry()
        #expect(rig.hub.eventTypes(of: 0).count == before + 2)
        #expect(sink.batches.last?.contains(#""y":650"#) == true)
        let geometryLines = rig.host.messages.filter { $0.contains("geometryChange") }
        #expect(geometryLines == ["Session → geometryChange: 100% in view", "Session → geometryChange: 50% in view (clipped)"])
    }

    @Test func endFinishesEverySessionAndThenNothingHappens() {
        let rig = rig(real: true)
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        rig.hub.end()
        #expect(rig.runner.types.last == "sessionFinish")
        #expect(rig.runner.finished == [0])
        let count = rig.runner.published.count
        rig.hub.handle(.video(.start, adIndex: 0), playback: nil)
        rig.hub.geometryChanged(Self.half)
        #expect(rig.runner.published.count == count)
        #expect(rig.hub.isEnded)
        rig.hub.stopScripts(reason: "gone")
        #expect(rig.runner.teardowns == ["gone"])
    }

    @Test func resourcesAddedLaterStartWithTheirSession() throws {
        let extra = OMVerificationResource(origin: .vast(adIndex: 0, verificationIndex: 0), vendorKey: "video.example", scriptURL: "https://video.example/v.js",
                                           parameters: nil, source: "bid 0.0 › native › asset 3 › video › VAST › InLine Ad[1]", parentID: nil)
        let late = rig(.display(adSessionType: .native, creativeType: .video, video: OMVideoProperties(skippable: false, skipOffset: nil, autoPlay: true, position: .standalone)),
                       resources: { _ in [] }, real: true)
        late.hub.handle(.rendered, playback: nil)
        late.hub.addResources([extra], key: 0)
        #expect(late.runner.started.map(\.resource) == [extra])
        // It starts with what its session sent so far, sessionStart first.
        let past = try #require(late.runner.pasts.first ?? nil)
        guard case let .array(events) = try JSONValue.parse(past) else { Issue.record("not an array"); return }
        let types = events.compactMap { if case let .object(m) = $0, case let .string(type)? = m["type"] { type } else { nil } }
        #expect(types == ["sessionStart", "loaded", "impression", "geometryChange"])
        let early = rig(.display(adSessionType: .native, creativeType: .video, video: nil), resources: { _ in [] }, real: true)
        early.hub.addResources([extra], key: 0)
        #expect(early.runner.started.isEmpty)
        early.hub.handle(.rendered, playback: nil)
        #expect(early.runner.started.map(\.resource) == [extra])
    }

    @Test func realModeCanComeBackWithinARenderAndGetsANewRunner() throws {
        let host = FakeOMHost()
        host.monitor.mode = .real
        var runners: [FakeOMRunner] = []
        let ads = Array(repeating: OMVideoProperties(skippable: false, skipOffset: nil, autoPlay: true, position: .standalone), count: 2)
        let environment = OMEnvironment(partner: .simulator, appID: "com.example.app", device: host.device, contentURL: nil)
        let hub = OpenMeasurementHub(host: host, sessions: OMRenderSessions(kind: .vast(creativeType: .video, ads: ads), environment: environment,
                                                                            geometry: Self.geometry),
                                     resources: { [Self.resource($0, 0)] }, makeRunner: {
                                         let made = FakeOMRunner()
                                         runners.append(made)
                                         return made
                                     }, geometryInterval: .zero)
        hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        hub.stopScripts(reason: "Real mode ended before the verification script loaded")
        #expect(runners.count == 1 && runners[0].isTornDown)
        hub.handle(.video(.loaded, adIndex: 1), playback: nil)
        #expect(runners.count == 2, "the next session's script loads with a new runner")
        let script = try #require(runners.last?.started.first)
        runners.last?.report(.loaded(script))
        #expect(host.monitor.liveEntries.first { $0.id == script.entryID }?.status == 200)
    }

    @Test func aScriptStartingWithItsSessionGetsNoPast() throws {
        let rig = rig(real: true)
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        #expect(rig.runner.pasts.count == 1 && rig.runner.pasts.first == .some(nil))
    }

    @Test func theReplayNeverDropsSessionStartAndKeepsOneGeometry() {
        var replay = OMReplay()
        replay.record("start", type: .sessionStart)
        for index in 0..<(OMReplay.capacity + 100) { replay.record("q\(index)", type: .firstQuartile) }
        for index in 0..<50 { replay.record("g\(index)", type: .geometryChange) }
        replay.record("finish", type: .sessionFinish)
        let events = replay.events
        #expect(events.first == "start")
        #expect(events.count == 1 + OMReplay.capacity + 1 + 1)
        #expect(events[1] == "q100")
        #expect(events.suffix(2) == ["g49", "finish"])
        #expect(OMReplay().events.isEmpty)
    }

    @Test func offlineLoadsNothingEvenInRealMode() {
        let rig = rig(real: true)
        rig.host.monitor.offline = true
        rig.hub.handle(.video(.loaded, adIndex: 0), playback: nil)
        #expect(rig.runner.started.isEmpty)
    }

    @Test func eventSummaries() {
        #expect(OMEventSummary.text(OMMediaEvent.start(duration: 15.25, volume: 0).event) == "start (15.25 s, volume 0)")
        #expect(OMEventSummary.text(OMMediaEvent.playerStateChange(.fullscreen).event) == "playerStateChange (fullscreen)")
        #expect(OMEventSummary.text(OMEvent(.geometryChange, data: Self.half.payload)) == "geometryChange: 50% in view (clipped)")
        #expect(OMEventSummary.text(OMEvent(.loaded, data: OMVideoProperties(skippable: true, skipOffset: 5, autoPlay: true, position: .preroll)
                .loadedPayload(creativeType: .video))) == "loaded (skippable after 5 s, autoplay, preroll)")
        #expect(OMEventSummary.text(OMEvent(.impression)) == "impression")
    }
}
