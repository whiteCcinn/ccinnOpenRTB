import AppKit
import CcinnOpenRTBKit
@testable import CcinnOpenRTB
import Foundation
import RTBKit
import SwiftUI
import Testing

/// The Log tab drawn in a window: it fits 320 pt, its rows and groups open, and with `CCINN_LOG_SNAPSHOTS=<dir>` what it
/// draws is written as PNGs, for looking at it.
@MainActor
@Suite("Timeline views", .serialized)
struct TimelineViewsTests {
    /// A session whose video is playing: its first quarter played, the rest to come.
    private func playingSession() async throws -> (AcceptanceSession, VASTPlayerModel, FakeEngine) {
        let harness = AcceptanceSession(transport: CountingTransport())
        try await harness.render(#require(SampleLibrary.sample(id: "ortb26-vast30-skippable")))
        let request = try #require(harness.session.renderRequest)
        let vast = try #require(request.vast)
        let engine = FakeEngine()
        let player = VASTPlayerModel(vast: vast, configuration: VASTPlayerConfiguration(request: request, role: .ad(audioOnly: false), playerSize: request.adSize),
                                     host: harness.session.rendererHost, engine: engine, chooseMedia: VASTMediaSelector.choose)
        player.start()
        #expect(await Wait.until(timeout: .seconds(60)) { !engine.loaded.isEmpty })
        engine.send(.ready(duration: 15))
        for step in 0...17 {
            harness.clock.set(0.18 + Double(step) * 0.25)
            engine.send(.tick(Double(step) * 0.25))
        }
        #expect(await Wait.until(timeout: .seconds(60)) { harness.session.timeline.currentPlay?.catalogue != nil })
        return (harness, player, engine)
    }

    /// Several plays: a skipped video, a win notice that needs Real mode, a lost bid, Offline, and a banner in Real mode.
    private func longSession() async throws -> AcceptanceSession {
        let (harness, player, engine) = try await playingSession()
        harness.clock.set(6.5)
        engine.send(.tick(5.5))
        player.skip()
        player.teardown()
        harness.session.useOfflineMode()
        harness.session.useSimulatedMode()
        harness.clock.set(9)
        try await harness.render(#require(SampleLibrary.sample(id: "ortb25-nurl-markup")))
        harness.session.lose(.lostToHigherBid)
        harness.clock.set(20)
        try await harness.render(#require(SampleLibrary.sample(id: "ortb25-banner-html")))
        try harness.confirmRealMode()
        harness.session.render()
        await harness.waitUntilSettled()
        harness.clock.set(20.4)
        harness.session.report(.rendered)
        harness.session.report(.rendered)
        harness.clock.set(21.6)
        harness.session.settleViewability()
        harness.session.report(.click(assetID: nil))
        harness.session.navigate(to: "https://advertiser.example/landing?src=banner", trigger: "mraid.open", source: "bid 0.0 › adm")
        await harness.monitor.waitUntilIdle()
        #expect(await Wait.until(timeout: .seconds(60)) { harness.session.timeline.currentPlay?.catalogue != nil })
        return harness
    }

    private func bitmap(of session: AdSession, model: TimelineViewModel, width: CGFloat, height: CGFloat, dark: Bool) async throws -> NSBitmapImageRep {
        let view = LogPane(session: session, model: model).background(Color(nsColor: .windowBackgroundColor)).tint(Theme.accent)
        let harness = WindowHarness(view, size: CGSize(width: width, height: height))
        defer { harness.close() }
        harness.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        harness.hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        harness.hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(harness.hosting.bitmapImageRepForCachingDisplay(in: harness.hosting.bounds))
        harness.hosting.cacheDisplay(in: harness.hosting.bounds, to: bitmap)
        return bitmap
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CCINN_LOG_SNAPSHOTS"] != nil))
    func snapshots() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CCINN_LOG_SNAPSHOTS"] ?? NSTemporaryDirectory(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let (playing, player, _) = try await playingSession()
        defer { player.teardown() }
        let long = try await longSession()
        let empty = AcceptanceSession(transport: CountingTransport())
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            func write(_ name: String, _ session: AdSession, _ model: TimelineViewModel, _ width: CGFloat, _ height: CGFloat) async throws {
                let bitmap = try await bitmap(of: session, model: model, width: width, height: height, dark: dark)
                try #require(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("\(name)-\(mode).png"))
            }
            for width in [320.0, 480.0] {
                try await write("playing-\(Int(width))", playing.session, TimelineViewModel(), width, 900)
                let open = TimelineViewModel()
                if let rendered = playing.session.lifecycleLog.first(where: { $0.event == .rendered }) { open.toggle(row: rendered.id) }
                if let first = playing.session.lifecycleLog.first(where: { $0.event == .video(.creativeView, adIndex: 0) }) { open.toggle(row: first.id) }
                open.toggle(.onlyIf, in: 1)
                open.toggle(.notApplicable, in: 1)
                open.toggle(.lifecycle(.video(.midpoint, adIndex: 0)), in: 1)
                try await write("open-\(Int(width))", playing.session, open, width, 1_700)
                let all = TimelineViewModel()
                for play in long.session.timeline.plays.dropLast() { all.toggle(play: play.id, isNewest: false) }
                try await write("plays-\(Int(width))", long.session, all, width, 2_000)
                try await write("collapsed-\(Int(width))", long.session, TimelineViewModel(), width, 700)
                let problems = TimelineViewModel()
                problems.filter.kind = .problems
                try await write("problems-\(Int(width))", long.session, problems, width, 700)
                try await write("empty-\(Int(width))", empty.session, TimelineViewModel(), width, 400)
            }
        }
        try TimelineText.timeline(long.session.timelineSections(), droppedRows: 0, current: long.session.current)
            .write(to: directory.appendingPathComponent("timeline.txt"), atomically: true, encoding: .utf8)
    }
}
