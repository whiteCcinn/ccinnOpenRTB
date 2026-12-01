import CcinnOpenRTBKit
import Foundation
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
}
