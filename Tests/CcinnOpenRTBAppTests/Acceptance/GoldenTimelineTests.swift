import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// Every built-in sample played through the real renderer models: its timeline, row by row, and that the rows account for
/// exactly what the Network log recorded.
///
/// `CCINN_GOLDEN_DUMP=<file>` writes the timelines as they are now.
@MainActor
@Suite("Golden timelines", .serialized)
struct GoldenTimelineTests {
    nonisolated static let sampleIDs = SampleLibrary.all.map(\.id)

    /// `label | why | what it produced`, without times.
    private static func lines(_ session: AdSession) -> [String] {
        session.lifecycleLog.map { entry in
            let podSize = session.timeline.currentPlay?.catalogue?.adCount ?? 0
            let outcome = TimelineText.outcome(entry, requests: entry.requests)
            // What a click opens on the device is the resolver's to say.
            let title = entry.origin == "device" ? "(device)" : entry.event?.title(podSize: podSize) ?? entry.label
            return [title, entry.why, outcome].compactMap { $0 }.joined(separator: " | ")
        }
    }

    @Test(arguments: sampleIDs) func theTimelineOfTheSample(sampleID: String) async throws {
        let sample = try #require(SampleLibrary.sample(id: sampleID))
        let harness = AcceptanceSession(transport: CountingTransport())
        // The sample alone: no render of the placement it finds the session on.
        harness.session.device = try #require(DeviceCatalog.device(id: AcceptanceSession.deviceID(for: sample)))
        await harness.session.load(sample, render: false)
        harness.session.reset()
        harness.session.clearLifecycleLog()
        harness.session.render()
        await harness.waitUntilSettled()
        let hasAd = harness.session.prepared != nil
        #expect(await Wait.until(timeout: .seconds(60)) { !hasAd || harness.session.timeline.currentPlay?.catalogue != nil })
        let driver = LifecycleDriver(harness)
        defer { driver.teardown() }
        _ = try await driver.run()

        let lines = Self.lines(harness.session)
        if let dump = ProcessInfo.processInfo.environment["CCINN_GOLDEN_DUMP"] {
            let text = "        \"\(sampleID)\": [\n" + lines.map { "            \(String(reflecting: $0)),\n" }.joined() + "        ],\n"
            if let handle = FileHandle(forWritingAtPath: dump) {
                handle.seekToEndOfFile()
                handle.write(Data(text.utf8))
                try handle.close()
            }
        } else {
            #expect(lines == GoldenTimelines.bySample[sampleID])
        }
        Self.expectRowsAccountForTheNetwork(harness)
        if harness.session.phase == .ready { Self.expectEverythingIsAccountedFor(harness.session) }
    }

    /// Each row's count is its Network entries; each tracker of the Network log is in exactly one row.
    private static func expectRowsAccountForTheNetwork(_ harness: AcceptanceSession) {
        var inRows: [UUID: Int] = [:]
        for entry in harness.session.lifecycleLog {
            if case let .fired(count) = entry.outcome { #expect(count == entry.requests.count, "\(entry.label)") }
            for request in entry.requests {
                inRows[request.id, default: 0] += 1
                #expect(harness.monitor.entry(id: request.id)?.url == request.url)
            }
        }
        for tracker in harness.monitor.liveEntries where tracker.category.isTracker && !tracker.isRedirectHop && tracker.category != .verification {
            #expect(inRows[tracker.id] == 1, "\(tracker.trigger) \(tracker.url) is in \(inRows[tracker.id] ?? 0) rows")
        }
    }

    /// A whole play leaves nothing unexplained: what fired is listed as fired, what did not says why.
    private static func expectEverythingIsAccountedFor(_ session: AdSession) {
        guard let play = session.timeline.currentPlay, let catalogue = play.catalogue else {
            Issue.record("the ad on the device has no expected events")
            return
        }
        let progress = session.timelineProgress(of: play)
        for entry in session.lifecycleLog {
            guard let event = entry.event, case let .fired(count) = entry.outcome, count > 0 else { continue }
            let alone = ExpectedEvents.Progress(stage: .onDevice, fired: [event: 1])
            let listed = catalogue.events.filter { if case .fired = ExpectedEvents.state(of: $0, in: alone) { true } else { false } }
            #expect(listed.count == 1, "\(event.label) fired: expected as \(listed.map { $0.title(podSize: 2) })")
            #expect(listed.first.map { $0.requestCount == count } ?? false, "\(event.label) was expected to send \(listed.first?.requestCount ?? 0), sent \(count)")
        }
        for event in catalogue.events {
            let state = ExpectedEvents.state(of: event, in: progress)
            if case let .notYet(when) = state { #expect(event.trigger != .automatic, "\(event.title(podSize: 1)) still comes \(when), after the whole ad") }
        }
    }
}
