import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The assistant drawn in a window: it fits 320 pt in every state, its question field is the keyboard's, and with
/// `CCINN_ASSISTANT_SNAPSHOTS=<dir>` what it draws is written as PNGs, for looking at it.
@MainActor
@Suite("Assistant views", .serialized)
struct AssistantViewsTests {
    static let answer = """
    **Short:** nothing was clicked or redirected by itself. One press opened the in-app browser.

    ## Shown
    - `+1.30 s` a press in the ad fired the click tracker (#7, `click.tracker.example`).
    - **0** entries have the trigger “auto-redirect blocked”.

    | Host | Role | Confidence |
    |---|---|---|
    | tracker.example | DSP: win and billing notices with `${AUCTION_PRICE}` | high |
    | advertiser.example | Advertiser, see [its page](https://advertiser.example/landing) | medium |

    > Inferred: the advertiser pays, medium confidence.

    ```json
    {"adomain": ["advertiser.example"], "cid": "a-very-long-campaign-identifier-that-does-not-fit-a-narrow-panel"}
    ```
    1. Not in the data: the agency.
    """

    private func conversation(_ harness: AssistantHarness) async throws {
        try await harness.render("ortb25-banner-html")
        harness.runner.answer([.model("claude-opus-5-5"), .text(Self.answer), .usage(AssistantUsage(inputTokens: 12_340, outputTokens: 512, costUSD: 0.0421)), .finished])
        await harness.ask("Was anything clicked or redirected automatically?")
        harness.runner.answer([.text("The creative"), .failed(.timedOut(seconds: 180))])
        await harness.ask("Which trackers fired and which did not, and why?")
    }

    private func bitmap(_ view: some View, width: CGFloat, height: CGFloat, dark: Bool) async throws -> NSBitmapImageRep {
        let harness = WindowHarness(view.background(Color(nsColor: .windowBackgroundColor)).tint(Theme.accent), size: CGSize(width: width, height: height))
        defer { harness.close() }
        harness.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        harness.hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        harness.hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(harness.hosting.bitmapImageRepForCachingDisplay(in: harness.hosting.bounds))
        harness.hosting.cacheDisplay(in: harness.hosting.bounds, to: bitmap)
        return bitmap
    }

    @Test(arguments: [320.0, 380.0]) func everythingFitsANarrowPanel(width: Double) async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await conversation(harness)
        func fits(_ view: some View, _ name: String) {
            let size = NSHostingController(rootView: view.environment(\.openURL, OpenURLAction { _ in .handled })).sizeThatFits(in: CGSize(width: width, height: 800))
            #expect(size.width <= width, "\(name) is \(size.width) pt wide")
        }
        fits(AssistantPanel(model: harness.model, detach: {}), "the conversation")
        harness.model.showsHistory = true
        fits(AssistantPanel(model: harness.model, detach: {}), "the history")
        harness.model.showsHistory = false
        harness.model.includesIdentifiers = true
        try await harness.render("ortb26-vast30-skippable")
        fits(AssistantPanel(model: harness.model, detach: {}), "the banners")
        harness.model.newChat()
        fits(AssistantPanel(model: harness.model, detach: {}), "the empty state")
        harness.settings.provider = .codex
        fits(AssistantPanel(model: harness.model, detach: {}), "the empty state of Codex")
        harness.session.useOfflineMode()
        fits(AssistantPanel(model: harness.model, detach: {}), "offline")
        let turn = AssistantConversation.Turn(askedAt: Date(), question: String(repeating: "long", count: 60), answer: String(repeating: "`unbreakable`", count: 40), provider: "x", isFromAgent: true,
                                              references: [AssistantConversation.Reference(file: String(repeating: "folder/", count: 30) + "a.go", line: 12, note: "here")])
        fits(AssistantTurnView(turn: turn, model: harness.model, isLast: true), "a turn")
    }

    /// The field's own rules: Return sends, unless an input method still writes; Esc stops.
    @Test func returnSendsExceptWhileAnInputMethodWrites() throws {
        var sent = 0, cancelled = 0
        let field = AssistantQuestionField(text: .constant(""), height: .constant(34), isEnabled: true, placeholder: "", focusRequests: 0, send: { sent += 1 }, cancel: { cancelled += 1 })
        let coordinator = AssistantQuestionField.Coordinator(field)
        let textView = AssistantQuestionField.PlaceholderTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        coordinator.textView = textView
        textView.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(textView.hasMarkedText())
        #expect(!coordinator.textView(textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(sent == 0)
        textView.unmarkText()
        #expect(coordinator.textView(textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(sent == 1)
        #expect(coordinator.textView(textView, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(cancelled == 1)
        #expect(!coordinator.textView(textView, doCommandBy: #selector(NSResponder.deleteBackward(_:))))
    }

    /// A cell of a table is as tall as its wrapped text, where nothing limits its width either.
    @Test func aWideCellWraps() {
        func size(_ text: String) -> CGSize {
            NSHostingView(rootView: AtMostWide(width: 100) { Text(text).font(.system(size: 12)) }.fixedSize()).fittingSize
        }
        let short = size("seat"), long = size("a vendor key of some length, and what it stands for")
        #expect(short.width < 60 && long.width <= 101 && long.width > 60, "\(short) \(long)")
        #expect(long.height >= short.height * 2.5, "\(short) \(long)")
        #expect(NSHostingView(rootView: AtMostWide(width: 100) { EmptyView() }).fittingSize.width == 0)
    }

    @Test func thePanelsWidthStaysWithinItsBounds() {
        #expect(AssistantDock.clamped(.nan) == AssistantDock.minimumWidth)
        #expect(AssistantDock.clamped(-5) == AssistantDock.minimumWidth)
        #expect(AssistantDock.clamped(10_000) == AssistantDock.maximumWidth)
        #expect(AssistantDock.clamped(400) == 400)
    }

    /// Beside the content while that keeps its minimum: the panel gives way first, and is over the content only where a
    /// window has not room for both.
    @Test func aNarrowWindowKeepsItsContent() {
        let roomy = AssistantPlacement(wanted: 380, available: 1_500, content: 760)
        #expect(roomy.isBeside && roomy.width == 380 && roomy.taken == 387)
        let tight = AssistantPlacement(wanted: 380, available: 1_100, content: 760)
        #expect(tight.isBeside && tight.width == 333 && 1_100 - tight.taken == 760)
        let over = AssistantPlacement(wanted: 380, available: 1_100, content: 1_081)
        #expect(!over.isBeside && over.width == 380)
        #expect(AssistantPlacement(wanted: 640, available: 700, content: 760).width == 460, "something of the content stays in view")
        for (wanted, available) in [(Double.nan, 1_100.0), (.infinity, 0), (-1, 10), (400, -5)] as [(Double, CGFloat)] {
            let placement = AssistantPlacement(wanted: wanted, available: available, content: 760)
            #expect((AssistantDock.minimumWidth...AssistantDock.maximumWidth).contains(placement.width), "\(wanted) of \(available)")
        }
    }

    @Test func theDockBesideThemIsPartOfWhatThePanesNeed() throws {
        let defaults = try #require(UserDefaults(suiteName: "ccinn.assistant.widths.\(UUID().uuidString)"))
        let settings = NetworkPanelSettings(defaults: defaults)
        settings.choose(.off)
        #expect(MainPaneWidths.narrowTotal(settings) == 760)
        settings.choose(.bottom)
        #expect(MainPaneWidths.narrowTotal(settings) == 760)
        settings.choose(.right)
        #expect(MainPaneWidths.narrowTotal(settings) == CGFloat(1_081))
        let narrow = MainPaneWidths.minimum(settings), usual = MainPaneWidths.minimum(NetworkPanelSettings(defaults: defaults), sharesWindowWidth: true)
        #expect(narrow == usual && narrow.simulator + narrow.panel <= 760)
    }

    /// Beside the window's content: it opens and closes, the content stays the same view, and Offline reaches it.
    @Test func theDockOpensBesideTheContent() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render("ortb25-banner-html")
        var made = 0
        let window = WindowHarness(DockedContent { made += 1 }.modifier(AssistantDock(model: harness.model)), size: CGSize(width: 1_600, height: 600))
        defer { window.close() }
        func widths() -> [CGFloat] { markers(in: window.hosting).map(\.frame.width) }
        #expect(await Wait.until(timeout: .seconds(60)) { widths() == [1_600] })
        harness.model.isOpen = true
        #expect(await Wait.until(timeout: .seconds(60)) { (widths().first ?? 0) < 1_600 - AssistantDock.minimumWidth + 1 && self.questionField(in: window.hosting) != nil })
        harness.session.useOfflineMode()
        #expect(await Wait.until(timeout: .seconds(60)) { self.questionField(in: window.hosting)?.isEditable == false })
        harness.model.isOpen = false
        #expect(await Wait.until(timeout: .seconds(60)) { widths() == [1_600] && self.questionField(in: window.hosting) == nil })
        #expect(made == 1, "the content is not made anew")
    }

    private func questionField(in view: NSView) -> NSTextView? {
        (view as? AssistantQuestionField.PlaceholderTextView) ?? view.subviews.lazy.compactMap { self.questionField(in: $0) }.first
    }

    private func markers(in view: NSView) -> [NSView] {
        view is MarkerView ? [view] : view.subviews.flatMap { markers(in: $0) }
    }

    /// The preview sheet shows the exact prompt, and its switch is the model's.
    @Test func thePreviewShowsThePromptOfTheDraft() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render("ortb25-banner-html")
        harness.model.draft = "Who may be paying?"
        let window = WindowHarness(AssistantPreviewSheet(model: harness.model), size: CGSize(width: 700, height: 640))
        defer { window.close() }
        func shown() -> String { textViews(in: window.hosting).map(\.string).max { $0.count < $1.count } ?? "" }
        #expect(await Wait.until(timeout: .seconds(60)) { shown().hasSuffix("Who may be paying?\n") })
        let prepared = await harness.model.prepare("Who may be paying?")
        #expect(shown() == prepared.prompt.text)
    }

    private func textViews(in view: NSView) -> [NSTextView] {
        (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap { textViews(in: $0) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CCINN_ASSISTANT_SNAPSHOTS"] != nil))
    func snapshots() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CCINN_ASSISTANT_SNAPSHOTS"] ?? NSTemporaryDirectory(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func write(_ view: some View, _ name: String, width: CGFloat = 380, height: CGFloat = 820) async throws {
            for dark in [false, true] {
                let png = try #require(try await bitmap(view, width: width, height: height, dark: dark).representation(using: .png, properties: [:]))
                try png.write(to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        let harness = try AssistantHarness()
        defer { harness.end() }
        let panel = AssistantPanel(model: harness.model, detach: {})
        try await harness.render("ortb25-banner-html")
        await harness.model.prepareToAsk()
        try await write(panel, "empty")
        try await write(panel, "empty-320", width: 320, height: 720)
        try await conversation(harness)
        try await write(panel, "conversation", height: 1_120)
        try await write(panel, "conversation-320", width: 320, height: 900)
        try await harness.render("ortb26-vast30-skippable")
        harness.model.includesIdentifiers = true
        harness.runner.hold()
        harness.runner.answer([.status("Thinking…"), .text("Looking at the **timeline**, the first")])
        harness.model.draft = "And in this one?"
        harness.model.send()
        #expect(await Wait.until(timeout: .seconds(60)) { !harness.model.liveText.isEmpty })
        try await write(panel, "running", height: 700)
        harness.model.stop()
        await harness.idle()
        harness.model.setPinned(try #require(harness.model.conversation?.id), true)
        harness.model.newChat()
        harness.runner.hold(false)
        await harness.ask("Who may be paying for this ad?")
        harness.model.showsHistory = true
        try await write(panel, "history", height: 420)
        harness.model.showsHistory = false
        try await write(AssistantPreviewSheet(model: harness.model), "what-is-sent", width: 700, height: 640)
        harness.session.useOfflineMode()
        harness.model.newChat()
        try await write(panel, "offline", height: 620)
        let missing = try AssistantHarness(version: nil)
        defer { missing.end() }
        missing.settings.setManualPath("/nowhere/claude", for: .claude)
        await missing.engine.pathChanged(.claude)
        try await write(AssistantPanel(model: missing.model, detach: {}), "not-runnable", height: 720)
        let docked = try AssistantHarness()
        defer { docked.end() }
        try await conversation(docked)
        docked.model.isOpen = true
        try await write(SimulatorPane(session: docked.session).modifier(AssistantDock(model: docked.model)), "docked", width: 1_100, height: 820)
        try await write(AssistantSettingsView(settings: harness.settings, engine: harness.engine, library: harness.library), "settings", width: 560, height: 1_060)
    }
}

private final class MarkerView: NSView {}

/// Content whose view is counted.
private struct DockedContent: NSViewRepresentable {
    let made: () -> Void

    func makeNSView(context: Context) -> MarkerView {
        made()
        return MarkerView()
    }

    func updateNSView(_ view: MarkerView, context: Context) {}
}
