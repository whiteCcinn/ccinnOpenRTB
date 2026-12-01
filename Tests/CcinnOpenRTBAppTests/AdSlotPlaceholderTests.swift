import AppKit
import CcinnOpenRTBKit
@testable import CcinnOpenRTB
import Foundation
import RTBKit
import SwiftUI
import Testing

/// The ad slot without an ad: what it says, that it can be read, and what a click on it does.
@Suite("Ad slot: message")
struct AdSlotMessageTests {
    private static let size = CGSize(width: 320, height: 50)

    private func slot(_ context: AdSlotMessage.Context) -> AdSlotMessage { AdSlotMessage(context, size: Self.size) }

    @Test func anIdleSlotRendersWhenThereIsABid() {
        let ready = slot(.init(format: .video, input: .bidResponse(.v2("2.6")), hasBid: true))
        #expect(ready.action == .render && ready.fillsSlot)
        #expect(ready.fact == "320 × 50" && ready.message.title == "Ad slot" && ready.message.symbol == "play.rectangle")
        let parsing = slot(.init(isParsing: true, hasBid: true))
        #expect(parsing.action == nil && !parsing.fillsSlot, "the bid on its way out is not the one to render")
    }

    @Test(arguments: [(InputKind.empty, "Paste"), (.invalid("x"), "cannot be read"), (.bidResponse(.v2("2.6")), "no bid"), (.htmlMarkup, "nothing to render")])
    func anIdleSlotSaysWhyItCannotRender(input: InputKind, says: String) {
        let empty = slot(.init(input: input))
        #expect(empty.action == nil && !empty.fillsSlot)
        #expect(empty.message.detail?.contains(says) == true, "\(empty.message)")
    }

    @Test func everyPhaseSaysWhatHappened() {
        #expect(slot(.init(phase: .preparing("Resolving VAST…"))).message.isBusy)
        let noBid = slot(.init(phase: .noBid(reason: 2)))
        #expect(noBid.message.title == "No bid" && noBid.message.detail == "Invalid request (nbr 2)" && noBid.action == nil)
        let lost = slot(.init(phase: .lost(LossReason.reason(code: 1)), hasBid: true))
        #expect(lost.message.title == "Lost the auction" && lost.message.detail == "Internal error (loss reason 1)" && lost.message.tone == .attention)
        let failed = slot(.init(phase: .failed("the request timed out"), hasBid: true))
        #expect(failed.message.detail == "the request timed out" && failed.message.tone == .failure && failed.action == .renderAgain)
        #expect(slot(.init(phase: .failed("unreadable"))).action == nil, "nothing to try again with")
        // An ad that is not idle is not a button as a whole: only its own button renders again.
        for context in [AdSlotMessage.Context(phase: .lost(.lostToHigherBid), hasBid: true), .init(phase: .failed("x"), hasBid: true)] {
            #expect(!slot(context).fillsSlot)
        }
    }

    /// The win notice delivers the markup: in Simulated the slot asks for Real mode (a confirmation), in Real it renders.
    @Test func markupOfAWinNoticeNeedsRealMode() {
        let simulated = slot(.init(phase: .needsRealMode("…"), hasBid: true))
        #expect(simulated.action == .askForRealMode && !simulated.fillsSlot)
        #expect(slot(.init(phase: .needsRealMode("…"), hasBid: true, mode: .offline)).action == .askForRealMode)
        #expect(slot(.init(phase: .needsRealMode("…"), hasBid: true, mode: .real)).action == .renderAgain)
    }

    @Test func aButtonThatSendsTrackersSaysSo() {
        for action in [AdSlotMessage.Action.render, .renderAgain] {
            #expect(action.title(in: .real, isShort: false).contains("sends trackers"))
            #expect(action.title(in: .real, isShort: true).contains("Real"))
            #expect(action.isReal(in: .real))
            for mode in [SessionMode.offline, .simulated] {
                #expect(!action.title(in: mode, isShort: false).contains("trackers") && !action.isReal(in: mode))
            }
        }
        #expect(!AdSlotMessage.Action.askForRealMode.isReal(in: .real))
    }

    /// A creative's or server's own text is no taller than the card.
    @Test func aLongReasonIsCut() throws {
        let reason = String(repeating: "word ", count: 2_000)
        for phase in [RenderPhase.failed(reason), .needsRealMode(reason)] {
            #expect(try #require(slot(.init(phase: phase)).message.detail).count <= AdSlotMessage.reasonLimit + 1)
        }
    }
}

@MainActor
@Suite("Ad slot: placeholder", .serialized)
struct AdSlotPlaceholderTests {
    private static let contexts: [AdSlotMessage.Context] = [
        .init(), .init(format: .video, input: .bidResponse(.v2("2.6")), hasBid: true), .init(phase: .preparing("Fetching markup…"), hasBid: true),
        .init(phase: .noBid(reason: 2)), .init(phase: .lost(LossReason.reason(code: 1)), hasBid: true),
        .init(phase: .failed("The markup could not be fetched: the request timed out."), hasBid: true),
        .init(phase: .needsRealMode("The markup is delivered by the win notice — switch to Real to fetch it."), hasBid: true),
        .init(format: .banner, hasBid: true, mode: .real),
    ]

    private func placeholder(_ context: AdSlotMessage.Context, size: CGSize, over ground: Color) -> some View {
        AdSlotPlaceholder(slot: AdSlotMessage(context, size: size), mode: context.mode, size: size, perform: { _ in })
            .background(ground)
    }

    /// The middle of the slot at `area`: in its card, or all of a small slot but its outline (pixels).
    private func cardRect(in area: CGRect, size: CGSize) -> CGRect {
        let scale = area.width / size.width
        let isFloating = size.width >= AdSlotPlaceholder.floatingCardSize.width && size.height >= AdSlotPlaceholder.floatingCardSize.height
        let text = AdSlotPlaceholder.textScale(for: size)
        let card = isFloating ? CGSize(width: 240 * text, height: 100 * text) : CGSize(width: size.width - 8, height: size.height - 8)
        return CGRect(x: area.midX - card.width / 2 * scale, y: area.midY - card.height / 2 * scale, width: card.width * scale, height: card.height * scale)
    }

    private func drawn(_ contexts: [AdSlotMessage.Context], size: CGSize, over ground: Color, dark: Bool) async throws -> (picture: Readability, areas: [CGRect]) {
        try await ViewPicture.readable(contexts.map { AnyView(placeholder($0, size: size, over: ground)) }, sizes: contexts.map { _ in size }, dark: dark)
    }

    /// Every phase, at the sizes slots have: nothing behind shows through the card, and each line on it reads.
    @Test(arguments: [false, true])
    func readsInEveryPhase(dark: Bool) async throws {
        // A TV's slot is drawn large, and costs as much: two phases of it.
        let places = [(CGSize(width: 320, height: 50), Self.contexts), (CGSize(width: 300, height: 180), Self.contexts),
                      (CGSize(width: 320, height: 330), Self.contexts), (CGSize(width: 720, height: 405), [Self.contexts[1], Self.contexts[4]])]
        for (size, contexts) in places {
            let (picture, areas) = try await drawn(contexts, size: size, over: .white, dark: dark)
            for (context, area) in zip(contexts, areas) {
                let lines = picture.lines(in: cardRect(in: area, size: size))
                #expect(!lines.isEmpty, "\(size) \(context.phase): nothing is drawn")
                #expect(lines.allSatisfy { $0 >= 4.5 }, "\(size), \(context.phase), dark \(dark): \(lines)")
            }
            // The ground is every phase's: one is enough (and a spinner turns between two pictures).
            let still = [Self.contexts[1]]
            let (white, whiteAreas) = try await drawn(still, size: size, over: .white, dark: dark)
            let (red, _) = try await drawn(still, size: size, over: .red, dark: dark)
            #expect(white.matches(red, in: cardRect(in: whiteAreas[0], size: size)), "\(size): what is behind shows through")
        }
    }

    private func clickableSession() async -> SessionHarness {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]))
        await harness.paste()
        return harness
    }

    /// A press the runner stalled on may be no click (`ClickWindow.certainTap`): sent again until something came of it.
    private func click(_ window: ClickWindow, x: CGFloat, y: CGFloat, until happened: () -> Bool) async {
        for _ in 0..<40 {
            let took = window.click(x: x, y: y)
            let isCertain = took < ClickWindow.certainTap
            if await Wait.until(timeout: isCertain ? .seconds(60) : .milliseconds(500), happened) || isCertain { return }
        }
    }

    @Test func anIdleSlotRendersWhereverItIsClicked() async {
        for point in [CGPoint(x: 8, y: 8), CGPoint(x: 160, y: 25), CGPoint(x: 310, y: 44)] {
            let harness = await clickableSession()
            let size = CGSize(width: 320, height: 50)
            let window = ClickWindow(AdSlotView(session: harness.session, size: size), size: size)
            await click(window, x: point.x, y: point.y) { harness.session.phase != .idle }
            window.close()
            #expect(harness.session.generation > 0, "a click at \(point) rendered nothing")
            await harness.waitUntilSettled()
            #expect(harness.session.phase == .ready)
            #expect(harness.transport.requests.isEmpty, "Simulated: nothing was sent")
        }
    }

    @Test func aSlotWithNothingToRenderIsNoButton() async {
        let harness = SessionHarness(Fixtures.input([]))
        let size = CGSize(width: 320, height: 50)
        let window = ClickWindow(AdSlotView(session: harness.session, size: size), size: size)
        defer { window.close() }
        window.click(x: 160, y: 25)
        #expect(harness.session.phase == .idle && harness.session.generation == 0)
    }

    /// Lost: a click beside the button is no Render.
    @Test func onlyTheButtonOfALostSlotRendersAgain() async {
        let harness = await clickableSession()
        harness.session.lose(.lostToHigherBid)
        let size = CGSize(width: 320, height: 50)
        let window = ClickWindow(AdSlotView(session: harness.session, size: size), size: size)
        defer { window.close() }
        let generation = harness.session.generation
        window.click(x: 60, y: 25)
        #expect(harness.session.generation == generation, "the text is no button")
        await click(window, x: 270, y: 25) { harness.session.generation > generation }
        #expect(harness.session.generation > generation, "the button renders again")
    }

    /// The button of a slot that waits for Real mode only asks: nothing is switched or sent until the confirmation.
    @Test func theNeedsRealButtonOnlyAsks() async {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.none)]))
        await harness.paste()
        await harness.renderAndWait()
        guard case .needsRealMode = harness.session.phase else {
            Issue.record("expected needsRealMode, got \(harness.session.phase)")
            return
        }
        let size = CGSize(width: 320, height: 50)
        let window = ClickWindow(AdSlotView(session: harness.session, size: size), size: size)
        defer { window.close() }
        await click(window, x: 290, y: 25) { harness.session.realModeConfirmation != nil }
        #expect(harness.session.realModeConfirmation != nil && harness.session.mode == .simulated)
        #expect(harness.transport.requests.isEmpty)
    }

    private func find<Found: NSView>(_ type: Found.Type, in view: NSView) -> Found? {
        if let found = view as? Found { return found }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }

    /// In the simulator's own pane, at the zoom that fits: the slot of a full-screen placement takes the click.
    @Test func aFullScreenSlotIsClickedThroughTheCanvas() async throws {
        let harness = await clickableSession()
        harness.session.placement = .interstitial
        let size = CGSize(width: 900, height: 820)
        let window = ClickWindow(SimulatorPane(session: harness.session), size: size)
        defer { window.close() }
        let content = try #require(window.window.contentView)
        #expect(await Wait.until(timeout: .seconds(60)) { find(CanvasScrollView.self, in: content)?.appliedScale ?? 1 < 1 })
        let scroll = try #require(find(CanvasScrollView.self, in: content))
        scroll.hosting.takesFirstClick = true
        // The middle of the slot, in the window.
        let layout = harness.session.layout
        let slot = AdSizing.slotFrame(placement: .interstitial, adSize: harness.session.adSize, layout: layout)
        let origin = DeviceFrameStyle(layout: layout).canvasOrigin
        let point = CGPoint(x: ZoomableCanvasLayout.padding + origin.x + layout.contentFrame.minX + slot.midX,
                            y: ZoomableCanvasLayout.padding + origin.y + layout.contentFrame.minY + slot.midY)
        for _ in 0..<40 where harness.session.generation == 0 {
            let document = scroll.hosting
            let scaled = NSPoint(x: point.x * scroll.appliedScale, y: point.y * scroll.appliedScale)
            let inWindow = document.convert(document.isFlipped ? scaled : NSPoint(x: scaled.x, y: document.bounds.height - scaled.y), to: nil)
            window.click(x: inWindow.x, y: size.height - inWindow.y)
            _ = await Wait.until(timeout: .milliseconds(500)) { harness.session.generation > 0 }
        }
        #expect(harness.session.generation > 0)
    }
}
