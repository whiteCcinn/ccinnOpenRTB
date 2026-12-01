import CcinnOpenRTBKit
import Foundation
import os
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// When the ad counts as shown, and what is on the device once it is closed.
@MainActor
@Suite("The ad on screen")
struct AdOnScreenTests {
    private let display = Fixtures.candidate(.html("<div>ad</div>"))

    private func interstitial() -> AdCandidate {
        var candidate = display
        candidate.size = AdSize(width: 320, height: 480)
        return candidate
    }

    // MARK: The impression

    /// No impression, no bill, for an ad nobody has seen: one pixel of it in view, as SDKs count a display impression.
    @Test func theImpressionWaitsForTheAdToBeInView() async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        harness.session.setVisibleFraction(0)
        await harness.renderAndWait()
        harness.session.report(.rendered)
        harness.clock.set(5)
        harness.session.settleViewability()
        #expect(harness.recorder.events == [.won], "loaded below the fold")
        harness.session.setVisibleFraction(0.01)
        #expect(harness.recorder.events == [.won, .rendered])
        harness.session.setVisibleFraction(0)
        harness.session.setVisibleFraction(1)
        #expect(harness.recorder.events == [.won, .rendered], "once")
        harness.clock.set(5.5)
        harness.session.settleViewability()
        #expect(harness.recorder.events == [.won, .rendered], "MRC's second starts when the ad is in view")
        harness.clock.set(6)
        harness.session.settleViewability()
        #expect(harness.recorder.events == [.won, .rendered, .viewable(.mrc50), .viewable(.mrc100)])
    }

    @Test func aHeldImpressionIsOfItsOwnRenderOnly() async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        harness.session.setVisibleFraction(0)
        await harness.renderAndWait()
        harness.session.report(.rendered)
        await harness.renderAndWait()
        harness.session.setVisibleFraction(1)
        #expect(harness.recorder.events == [.won, .won], "this render's creative has not loaded yet")
        harness.session.report(.rendered)
        #expect(harness.recorder.events == [.won, .won, .rendered])
    }

    /// An ad that is gone before anybody saw it makes no impression, whatever comes into view later.
    @Test func anAdThatClosedUnseenMakesNoImpression() async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        harness.session.setVisibleFraction(0)
        await harness.renderAndWait()
        harness.session.report(.rendered)
        harness.session.report(.closed)
        harness.session.setVisibleFraction(1)
        #expect(harness.recorder.events == [.won, .closed])
    }

    /// Reset, another render, Lose and a TV end the play: the held impression ends with it, it is not fired on the way out.
    @Test(arguments: ["reset", "render", "lose", "tv"])
    func anEndedPlayFiresNoHeldImpression(end: String) async throws {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        await harness.renderAndWait()
        harness.session.interrupt(.lock)
        harness.session.report(.rendered)
        #expect(harness.recorder.events == [.won])
        switch end {
        case "reset": harness.session.reset()
        case "render": await harness.renderAndWait()
        case "lose": harness.session.lose(.lostToHigherBid)
        default:
            harness.session.device = try #require(DeviceCatalog.all.first { $0.family == .ctv })
            await harness.waitUntilSettled()
        }
        #expect(!harness.recorder.events.contains(.rendered), "\(harness.recorder.events)")
    }

    /// The log says why the impression has not fired, and what fired it.
    @Test func theLogTellsOfAHeldImpression() async throws {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        harness.session.setVisibleFraction(0)
        await harness.renderAndWait()
        harness.session.report(.rendered)
        let play = try #require(harness.session.timeline.currentPlay)
        #expect(harness.session.timelineProgress(of: play).holdsImpression)
        harness.session.setVisibleFraction(0.5)
        let row = try #require(harness.session.lifecycleLog.last { $0.event == .rendered })
        #expect(row.why == "the loaded ad came into view")
        #expect(!harness.session.timelineProgress(of: play).holdsImpression)
    }

    /// The Fire menu fires what it says, seen or not.
    @Test func theFireMenuDoesNotWait() async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        harness.session.setVisibleFraction(0)
        await harness.renderAndWait()
        harness.session.fireManually(.rendered)
        #expect(harness.recorder.events == [.won, .rendered])
    }

    /// The player decides when a video's first frame was shown; an audio ad is not seen at all.
    @Test func aPlayersFirstFrameIsItsImpression() async {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.vast(.xml("<VAST/>")), format: .audio)]), resolved: Fixtures.vast(ads: 1))
        await harness.paste()
        harness.session.setVisibleFraction(0)
        await harness.renderAndWait()
        harness.session.report(.rendered)
        #expect(harness.recorder.events.contains(.rendered))
    }

    // MARK: Closed

    /// Closing a full-screen ad gives the publisher app back; nothing of the ad is left on the device.
    @Test func closingAFullScreenAdGivesTheAppBack() async {
        for close in ["renderer", "manual"] {
            let harness = SessionHarness(Fixtures.input([interstitial()]))
            await harness.paste()
            harness.session.placement = .interstitial
            await harness.renderAndWait()
            harness.session.report(.rendered)
            #expect(harness.session.renderRequest != nil && !harness.session.isDismissed)
            if close == "manual" { harness.session.fireManually(.closed) } else { harness.session.report(.closed) }
            #expect(harness.session.isDismissed, "\(close)")
            #expect(harness.session.renderRequest == nil, "\(close)")
            #expect(harness.session.exposedFraction == 0, "\(close)")
            harness.clock.set(10)
            harness.session.settleViewability()
            #expect(harness.recorder.events == [.won, .rendered, .closed], "no viewability behind the app: \(close)")
            await harness.renderAndWait()
            #expect(!harness.session.isDismissed && harness.session.renderRequest != nil, "shown again: \(close)")
        }
    }

    @Test func resetAndAnotherDeviceForgetThatItWasClosed() async throws {
        let harness = SessionHarness(Fixtures.input([interstitial()]))
        await harness.paste()
        harness.session.placement = .interstitial
        await harness.renderAndWait()
        harness.session.report(.closed)
        harness.session.reset()
        #expect(!harness.session.isDismissed)
        await harness.renderAndWait()
        harness.session.report(.closed)
        harness.session.device = try #require(DeviceCatalog.device(id: "pixel-8"))
        await harness.waitUntilSettled()
        #expect(!harness.session.isDismissed && harness.session.renderRequest != nil)
    }

    /// An inline ad that closes itself (MRAID `close`, `unload`) leaves its slot in the app; the app was never covered.
    @Test func anInlineAdThatClosesLeavesItsSlot() async {
        let harness = SessionHarness(Fixtures.input([display]))
        await harness.paste()
        harness.session.placement = .inlineBanner
        await harness.renderAndWait()
        harness.session.report(.rendered)
        harness.session.report(.closed)
        #expect(!harness.session.isDismissed)
        #expect(harness.session.renderRequest != nil)
    }

    // MARK: Another input

    /// Pasted while the first one's VAST is still resolving: never rendered by arriving in its place.
    @Test func anotherInputPastedWhilePreparingIsNotRendered() async throws {
        let gate = ResolutionGate()
        let video = Fixtures.input([Fixtures.candidate(.vast(.xml("<VAST/>")), format: .video)]), banner = Fixtures.input([display])
        let pasted = OSAllocatedUnfairLock(initialState: 0)
        let harness = SessionHarness(video, gate: gate) { services in
            services.parseInput = { _, _ in pasted.withLock { $0 } == 0 ? video : banner }
        }
        await harness.paste("first")
        harness.session.render()
        try #require(await Wait.until(timeout: .seconds(60)) { gate.isWaiting })
        pasted.withLock { $0 = 1 }
        await harness.paste("second")
        gate.open()
        await harness.waitUntilSettled()
        #expect(harness.session.phase == .idle, "\(harness.session.phase)")
        #expect(harness.session.prepared == nil)
    }
}
