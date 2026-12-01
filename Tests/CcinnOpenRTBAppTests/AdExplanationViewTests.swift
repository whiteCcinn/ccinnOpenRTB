import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The chip, its popover and the hint; with `CCINN_EXPLAIN_SNAPSHOTS=<dir>` they are written as PNGs (and every sample's
/// explanation as text), for looking at them.
@MainActor
@Suite("Ad explanation: chip, popover and hint", .serialized)
struct AdExplanationViewTests {
    private func session(_ sampleID: String, device: String? = nil, placement: Placement? = nil) async throws -> AdSession {
        let session = AdSession(monitor: NetworkMonitor(transport: CountingTransport(), publishInterval: .zero), clock: ManualSessionClock(),
                                browser: RecordingBrowser(), opensClickThroughs: { false }, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() })
        if let device { session.device = try #require(DeviceCatalog.device(id: device)) }
        await session.load(try #require(SampleLibrary.sample(id: sampleID)), render: false)
        if let placement { session.placement = placement }
        session.render()
        try #require(await settled(session))
        return session
    }

    /// The test's own store: the app's is shared with the panes other suites have on screen.
    private static func store(_ name: String) throws -> UserDefaults {
        let suite = "ad-explanation-tests-" + name
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func settled(_ session: AdSession) async -> Bool {
        await Wait.until(timeout: .seconds(60)) {
            if case .preparing = session.phase { false } else { true }
        }
    }

    private func refreshed(_ model: AdExplanationModel, _ session: AdSession) async -> AdExplanation {
        await model.refresh(session)
        return model.explanation
    }

    // MARK: The model follows the session

    @Test func itIsUpdatedWithEachRenderAndEveryOutcome() async throws {
        let session = try await self.session("ortb26-vast30-skippable")
        let model = AdExplanationModel()
        #expect(await refreshed(model, session).title == "Interstitial video")
        session.placement = .rewarded
        try #require(await settled(session))
        #expect(await refreshed(model, session).title == "Rewarded video")
        session.lose(.lostToHigherBid)
        #expect(await refreshed(model, session).title == "Lost bid")
        session.reset()
        #expect(await refreshed(model, session).title == "No ad yet")
        await session.load(try #require(SampleLibrary.sample(id: "ortb26-no-bid")))
        #expect(await refreshed(model, session).evidence.first?.code == "nbr = 2")
    }

    /// What was rendered stays explained while the response is edited: its quotes are the rendered text's.
    @Test func anEditAfterTheRenderChangesNothing() async throws {
        let session = try await self.session("ortb26-vast30-skippable")
        let model = AdExplanationModel()
        let before = await refreshed(model, session)
        let generation = session.generation
        session.responseText = session.responseText.replacingOccurrences(of: #""price": 8.5"#, with: #""price": 99"#)
        session.requestText = ""
        await session.parseNow()
        #expect(session.generation == generation && session.parsed.request == nil && session.parsed.candidates.first?.price == 99)
        #expect(before.evidence.contains { $0.origin == .request } && before.money.first?.effect.hasPrefix("8.5 USD") == true)
        #expect(await refreshed(model, session) == before)
    }

    /// An ad the player found it cannot play is not explained as playing.
    @Test func whatThePlayerReportsIsTold() async throws {
        let session = try await self.session("ortb26-vast30-skippable")
        let model = AdExplanationModel()
        let before = AdExplanationKey(session)
        session.report(.error(.fileNotFound, adIndex: 0))
        #expect(AdExplanationKey(session) != before)
        #expect(await refreshed(model, session).title == "Video ad not shown (VAST error 401)")
    }

    /// An ad that broke off has made its impression: it is not called "not shown".
    @Test func anAdThatBrokeOffWasShown() async throws {
        let session = try await self.session("ortb26-vast30-skippable")
        let model = AdExplanationModel()
        session.report(.video(.creativeView, adIndex: 0))
        session.report(.error(.mediaDisplayProblem, adIndex: 0))
        #expect(await refreshed(model, session).title == "Interstitial video")
    }

    /// The media's real length replaces the declared one; the player's running status does not make it anew.
    @Test func thePlayersLengthIsTold() async throws {
        let session = try await self.session("ortb26-vast30-skippable", placement: .rewarded)
        let model = AdExplanationModel()
        func play(at playhead: Double) {
            session.playbackChanged(PlaybackStatus(adIndex: 0, playhead: playhead, duration: 10.5, isPlaying: true, isMuted: false))
        }
        play(at: 1)
        let key = AdExplanationKey(session)
        play(at: 2)
        #expect(AdExplanationKey(session) == key)
        let explanation = await refreshed(model, session)
        #expect(explanation.steps.contains("Watched to the end (after 10.5 s), the reward is granted."))
        #expect(explanation.assumptions.contains { $0.contains("declares 15 s, but the media file lasts 10.5 s") })
    }

    @Test func everyKindHasItsOwnSymbol() {
        for kind in AdExplanation.Kind.allCases {
            #expect(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil) != nil, "\(kind)")
        }
        #expect(Set(AdExplanation.Kind.allCases.map(\.symbol)).count == AdExplanation.Kind.allCases.count)
    }

    @Test func codeInProseIsCode() {
        let text = ProseText.attributed("Called `nurl` by the exchange")
        #expect(String(text.characters) == "Called nurl by the exchange")
        #expect(text.runs.filter { $0.inlinePresentationIntent == .code }.map { String(text[$0.range].characters) } == ["nurl"])
    }

    // MARK: Hint

    @Test func theHintComesWithTheFirstAdAndNeverAfterItWasDismissed() {
        #expect(AdExplanationHint.isShown(phase: .ready, isDismissed: false))
        #expect(!AdExplanationHint.isShown(phase: .ready, isDismissed: true))
        #expect(!AdExplanationHint.isShown(phase: .idle, isDismissed: false))
        #expect(!AdExplanationHint.isShown(phase: .failed("x"), isDismissed: false))
        #expect(AdExplanationHint.dismissedKey == "adExplanation.hintDismissed")
    }

    // MARK: Chip

    private func width(_ explanation: AdExplanation, in room: CGFloat) -> CGFloat {
        let hosting = NSHostingView(rootView: AdExplanationChipLabel(explanation: explanation).frame(width: room, alignment: .leading)
            .background(GeometryReader { _ in Color.clear }))
        hosting.frame = NSRect(x: 0, y: 0, width: room, height: 40)
        hosting.layoutSubtreeIfNeeded()
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return 0 }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / room
        // The last column that is drawn on.
        for x in stride(from: bitmap.pixelsWide - 1, through: 0, by: -1) {
            for y in 0..<bitmap.pixelsHigh where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 { return CGFloat(x + 1) / scale }
        }
        return 0
    }

    /// The whole title, the short one, then only the icon: never cut.
    @Test func theChipShrinksToItsIcon() {
        let explanation = AdExplanation(kind: .richMedia, title: "Interstitial, HTML rich media (MRAID 3)", shortTitle: "Interstitial", summary: "")
        let full = width(explanation, in: 400), short = width(explanation, in: 200), icon = width(explanation, in: 80)
        #expect(full > 250 && full <= 400, "\(full)")
        #expect(short > 90 && short < 150, "\(short)")
        #expect(icon > 20 && icon < 60, "\(icon)")
    }

    /// Clicked, the chip opens its popover, and the hint is gone for good.
    @Test func aClickOnTheChipExplainsTheAd() async throws {
        let defaults = try Self.store("chip")
        let session = try await self.session("ortb26-vast30-skippable")
        let window = ClickWindow(AdExplanationChip(session: session).defaultAppStorage(defaults), size: CGSize(width: 400, height: 80))
        defer { window.close() }
        func popoverIsOpen() -> Bool { NSApp.windows.contains { $0.isVisible && $0.className.contains("Popover") } }
        #expect(!popoverIsOpen())
        for _ in 0..<40 where !popoverIsOpen() {
            window.click(x: 200, y: 40)
            _ = await Wait.until(timeout: .milliseconds(500)) { popoverIsOpen() }
        }
        #expect(popoverIsOpen())
        #expect(defaults.bool(forKey: AdExplanationHint.dismissedKey))
        // It is as tall as what it says, up to a screenful.
        // Other suites' popovers may be open too.
        func contents() -> [NSView] {
            NSApp.windows.filter { $0.isVisible && $0.className.contains("Popover") }.compactMap { $0.contentViewController?.view }
        }
        func content() -> NSView? {
            contents().first { view in
                let size = view.frame.size
                return abs(size.width - AdExplanationView.width) < 1 && size.height > 300 && size.height <= AdExplanationView.maxHeight + 120
            }
        }
        let fits = await Wait.until(timeout: .seconds(60)) { content() != nil }
        #expect(fits, "\(contents().map(\.frame.size))")
        if let path = ProcessInfo.processInfo.environment["CCINN_EXPLAIN_SNAPSHOTS"], let view = content(),
           let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("popover-attached.png"))
        }
    }

    // MARK: Popover

    @Test func pinnedItIsClosedOnlyByItsOwnControl() {
        typealias Popover = PinnablePopover<EmptyView>
        #expect(Popover.behavior(isPinned: false) == .transient)
        #expect(Popover.behavior(isPinned: true) == .applicationDefined)
        let coordinator = Popover.Coordinator()
        #expect(!coordinator.popoverShouldDetach(NSPopover()))
        coordinator.isPinned = true
        #expect(coordinator.popoverShouldDetach(NSPopover()))
    }

    private final class Presented {
        var value = true
    }

    /// Shown from the chip's place, updated in place, closed when asked, and it tells when AppKit closed it.
    @Test func itIsShownUpdatedAndClosed() async throws {
        let window = ClickWindow(Color.clear, size: CGSize(width: 300, height: 200))
        defer { window.close() }
        let anchor = NSView(frame: NSRect(x: 100, y: 100, width: 80, height: 24))
        try #require(window.window.contentView).addSubview(anchor)
        let presented = Presented()
        let coordinator = PinnablePopover<EmptyView>.Coordinator()
        coordinator.isPresented = Binding(get: { presented.value }, set: { presented.value = $0 })
        coordinator.show(AnyView(Text("one")), from: anchor)
        let popover = try #require(coordinator.popover)
        #expect(await Wait.until(timeout: .seconds(60)) { popover.isShown })
        coordinator.show(AnyView(Text("two")), from: anchor)
        #expect(coordinator.popover === popover, "the same popover follows the next render")
        coordinator.isPinned = true
        #expect(popover.behavior == .applicationDefined)
        popover.close()
        #expect(await Wait.until(timeout: .seconds(60)) { !presented.value && coordinator.popover == nil })
        coordinator.show(AnyView(Text("three")), from: anchor)
        let again = try #require(coordinator.popover)
        presented.value = true
        coordinator.close()
        #expect(coordinator.popover == nil && presented.value, "closing on request reports nothing back")
        #expect(await Wait.until(timeout: .seconds(60)) { !again.isShown })
    }

    /// Light or dark as the window it belongs to, whatever the system's appearance.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func itLooksAsItsWindowDoes(_ name: NSAppearance.Name) async throws {
        let window = ClickWindow(Color.clear, size: CGSize(width: 300, height: 200))
        defer { window.close() }
        window.window.appearance = NSAppearance(named: name)
        let anchor = NSView(frame: NSRect(x: 100, y: 100, width: 80, height: 24))
        try #require(window.window.contentView).addSubview(anchor)
        let coordinator = PinnablePopover<EmptyView>.Coordinator()
        coordinator.show(AnyView(Text("one")), from: anchor)
        defer { coordinator.close() }
        let view = try #require(coordinator.popover?.contentViewController?.view)
        #expect(await Wait.until(timeout: .seconds(60)) { view.window != nil })
        #expect(view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == name)
    }

    // MARK: Pictures

    private func picture(_ view: some View, size: CGSize, dark: Bool, defaults: UserDefaults, to url: URL? = nil,
                         settle: Duration = .milliseconds(700)) async throws -> Data {
        let harness = WindowHarness(view.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor)), size: size)
        defer { harness.close() }
        harness.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        try await Task.sleep(for: settle)
        harness.hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(harness.hosting.bitmapImageRepForCachingDisplay(in: harness.hosting.bounds))
        harness.hosting.cacheDisplay(in: harness.hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        if let url { try data.write(to: url) }
        return data
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CCINN_EXPLAIN_SNAPSHOTS"] != nil))
    func snapshots() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CCINN_EXPLAIN_SNAPSHOTS"] ?? NSTemporaryDirectory(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = try Self.store("pictures")
        var texts = ""
        for id in SampleLibrary.all.map(\.id) {
            let model = AdExplanationModel()
            texts += Self.text(id, await refreshed(model, try await self.session(id)))
        }
        try texts.write(to: directory.appendingPathComponent("samples.txt"), atomically: true, encoding: .utf8)

        let cases: [(String, String, String?, Placement?)] = [
            ("rewarded-video", "ortb26-vast30-skippable", nil, .rewarded), ("mraid-interstitial", "ortb26-mraid-interstitial", nil, nil),
            ("native", "ortb26-native12-eventtrackers", nil, nil), ("ctv-pod", "ortb26-vast41-ctv-pod", "apple-tv-4k", nil),
            ("no-bid", "ortb26-no-bid", nil, nil), ("not-shown", "ortb26-vast30-vpaid-only", nil, nil),
        ]
        for (name, sample, device, placement) in cases {
            let session = try await self.session(sample, device: device, placement: placement)
            let model = AdExplanationModel()
            let explanation = await refreshed(model, session)
            for open in [false, true] {
                for section in AdExplanationSection.allCases { defaults.set(open || section.startsOpen, forKey: section.storageKey) }
                for dark in [false, true] {
                    _ = try await picture(AdExplanationView(explanation: explanation, isPinned: .constant(open)).frame(maxHeight: .infinity, alignment: .top),
                                          size: CGSize(width: AdExplanationView.width, height: 660), dark: dark, defaults: defaults,
                                          to: directory.appendingPathComponent("popover-\(name)\(open ? "-all" : "")-\(dark ? "dark" : "light").png"))
                }
            }
        }
        defaults.set(false, forKey: AdExplanationHint.dismissedKey)
        let shown = try await self.session("ortb26-mraid-interstitial")
        for (name, width) in [("wide", 1180.0), ("normal", 880), ("narrow", 640), ("narrowest", 520)] {
            for dark in [false, true] {
                _ = try await picture(SimulatorPane(session: shown), size: CGSize(width: width, height: 620), dark: dark, defaults: defaults,
                                      to: directory.appendingPathComponent("pane-\(name)-\(dark ? "dark" : "light").png"), settle: .seconds(2))
            }
        }
        defaults.set(true, forKey: AdExplanationHint.dismissedKey)
        let foldable = try await self.session("ortb26-vast30-skippable", device: DeviceCatalog.all.first { $0.family == .foldable }?.id, placement: .rewarded)
        _ = try await picture(SimulatorPane(session: foldable), size: CGSize(width: 720, height: 620), dark: false, defaults: defaults,
                              to: directory.appendingPathComponent("pane-foldable-light.png"), settle: .seconds(2))
        for (name, width) in [("idle", 880.0), ("idle-narrow", 520)] {
            let idle = AdSession(monitor: NetworkMonitor(transport: CountingTransport(), publishInterval: .zero), parseDebounce: .zero)
            _ = try await picture(SimulatorPane(session: idle), size: CGSize(width: width, height: 620), dark: false, defaults: defaults,
                                  to: directory.appendingPathComponent("pane-\(name)-light.png"), settle: .seconds(1))
        }
    }

    private static func text(_ name: String, _ explanation: AdExplanation) -> String {
        var lines = ["== \(name): \(explanation.title) [\(explanation.shortTitle)]", explanation.summary]
        lines += explanation.missing.map { "  missing: \($0)" }
        lines += explanation.evidence.map { "  \($0.origin.rawValue): \($0.quotes.map(\.code).joined(separator: " | ")) — \($0.meaning)" }
        lines += explanation.assumptions.map { "  assumed: \($0)" }
        lines += explanation.steps.enumerated().map { "  \($0.offset + 1). \($0.element)" }
        lines += explanation.money.map { "  $ \($0.moment): \($0.effect)" }
        lines += explanation.warnings.map { "  ! \($0)" }
        lines += explanation.terms.map { "  * \($0.name): \($0.text)" + ($0.reference.map { " [\($0)]" } ?? "") }
        return lines.joined(separator: "\n") + "\n\n"
    }
}
