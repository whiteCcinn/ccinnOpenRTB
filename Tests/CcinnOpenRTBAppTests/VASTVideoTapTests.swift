import AppKit
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// What a tap on the VAST player does, with real mouse events on the real view (the engine is the test's). Where nothing
/// may click, a tap on the picture is sent afterwards and must be the only one counted: the test proves its taps arrive.
@MainActor
@Suite("Taps on the VAST video (SwiftUI)", .serialized)
struct VASTVideoTapTests {
    private static let size = CGSize(width: 390, height: 763)
    private static let center = CGPoint(x: 195, y: 381)
    /// The bottom row of controls: above the 3-pt progress bar, 44 pt tall.
    private static let controlsY: CGFloat = size.height - 3 - 22
    private static let play = CGPoint(x: 30, y: controlsY)
    private static let mute = CGPoint(x: 84, y: controlsY)
    private static let learnMore = CGPoint(x: size.width - 50, y: controlsY)

    @MainActor
    private final class Stage {
        let host: RecordingHost
        let engine = FakeEngine()
        let window: ClickWindow

        init(_ ads: [ResolvedVASTAd], device: DeviceProfile = RendererFixtures.phone, placement: Placement = .interstitial,
             role: VASTPlayerRole = .ad(audioOnly: false), size: CGSize = VASTVideoTapTests.size, deliversToGestures: Bool = true) {
            host = RecordingHost(device: device)
            let request = RendererFixtures.request(.vast(.xml("<VAST/>")), format: .video, device: device, placement: placement, adSize: size)
            let engine = engine
            let view = VASTPlayerView(vast: ResolvedVAST(ads: ads), request: request, host: host, role: role, chooseMedia: { files, _, _, _ in
                files.first.map(VASTMediaSelector.Choice.play) ?? .unsupported(.noSupportedMedia)
            }, makeEngine: { engine })
            window = ClickWindow(view.environment(\.minimumTouchTarget, TouchTarget.minimumSide(for: device)), size: size,
                                 deliversToGestures: deliversToGestures)
        }

        func loaded() async throws { try #require(await Wait.until(timeout: .seconds(60)) { !self.engine.loaded.isEmpty }) }

        /// Ready and one second in.
        func play(duration: Double = 10) async throws {
            try await loaded()
            engine.send(.ready(duration: duration))
            engine.tick(from: 0, to: 1)
            await settle()
        }

        /// The tap area is drawn: the video layer is there, and the picture's point is SwiftUI's, not the layer's under it.
        func pictureTakesTaps() async -> Bool {
            await Wait.until(timeout: .seconds(60)) {
                guard let content = self.window.window.contentView, Self.drawsVideo(content) else { return false }
                return content.hitTest(NSPoint(x: self.window.size.width / 4, y: self.window.size.height / 2)) === content
            }
        }

        private static func drawsVideo(_ view: NSView) -> Bool { view is PlayerLayerNSView || view.subviews.contains(where: drawsVideo) }

        func eventually(_ condition: () -> Bool) async -> Bool { await Wait.until(timeout: .seconds(60), condition) }

        func end(at duration: Double = 10) async {
            engine.tick(from: 1, to: duration)
            engine.send(.ended)
            await settle()
        }

        /// SwiftUI draws what the model says (its views are hit-tested as drawn).
        func settle() async {
            window.window.contentView?.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(250))
        }

        func tap(_ point: CGPoint) async { await press { self.window.click(x: point.x, y: point.y) } }

        func drag(from start: CGPoint, to end: CGPoint, steps: Int = 8) async {
            await press { self.window.drag(from: start, to: end, steps: steps) }
        }

        /// A press the runner stalled on may be no tap (`ClickWindow.certainTap`): sent again when nothing came of it.
        private func press(_ send: () -> TimeInterval) async {
            for _ in 0..<5 {
                let before = host.events.count
                let took = send()
                await settle()
                guard took >= ClickWindow.certainTap else { return }
                if await Wait.until(timeout: .seconds(2), { self.host.events.count != before }) { return }
                print("VASTVideoTapTests: a press took \(took) s and did nothing; sent again")
            }
        }

        var clicks: Int { host.events.filter { $0 == .videoClick(adIndex: 0) }.count }
        func clicked(_ count: Int) async -> Bool { await eventually { self.clicks >= count } && clicks == count }
    }

    @Test(arguments: [RendererFixtures.phone, RendererFixtures.android])
    func aTapOnThePictureIsTheAdsClick(device: DeviceProfile) async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)], device: device)
        defer { stage.window.close() }
        try await stage.play()
        try #require(await stage.pictureTakesTaps())
        await stage.tap(Self.center)
        try #require(await stage.clicked(1), "\(stage.host.events)")
        for (index, point) in [CGPoint(x: 40, y: 200), CGPoint(x: 350, y: 560), CGPoint(x: 195, y: 90)].enumerated() {
            await stage.tap(point)
            try #require(await stage.clicked(index + 2), "\(point)")
        }
    }

    @Test func learnMoreIsOneClick() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)])
        defer { stage.window.close() }
        try await stage.play()
        try #require(await stage.pictureTakesTaps())
        await stage.tap(Self.learnMore)
        #expect(await stage.clicked(1), "the button, not also the picture under it: \(stage.host.events)")
    }

    /// Only buttons see these clicks, so "Learn more" is there and is the one that counts, while playing and after the end.
    @Test func learnMoreIsAButtonThatStaysAfterTheEnd() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)], deliversToGestures: false)
        defer { stage.window.close() }
        try await stage.play()
        try #require(await stage.pictureTakesTaps())
        await stage.tap(Self.center)
        #expect(stage.clicks == 0, "the picture is no button")
        await stage.tap(Self.learnMore)
        #expect(await stage.clicked(1))
        await stage.end()
        // It moves down with the bar it loses: until it is drawn there, a click hits nothing.
        for _ in 0..<20 where stage.clicks < 2 {
            await stage.tap(CGPoint(x: Self.learnMore.x, y: Self.size.height - 22))
            _ = await Wait.until(timeout: .seconds(2)) { stage.clicks >= 2 }
        }
        #expect(stage.clicks == 2, "\(stage.host.events)")
    }

    @Test func theControlsKeepTheirTaps() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10, skipOffset: .seconds(5))])
        defer { stage.window.close() }
        try await stage.play()
        try #require(await stage.pictureTakesTaps())
        await stage.tap(Self.play)
        #expect(await stage.eventually { stage.host.videoEvents(adIndex: 0).last == .pause })
        await stage.tap(Self.play)
        #expect(await stage.eventually { stage.host.videoEvents(adIndex: 0).last == .resume })
        await stage.tap(Self.mute)
        #expect(await stage.eventually { stage.host.videoEvents(adIndex: 0).last == .mute })
        // "Skip in N" is no button yet; a finger early on it is not a click on the ad.
        await stage.tap(CGPoint(x: Self.size.width - 36, y: 11))
        await stage.tap(Self.center)
        #expect(await stage.clicked(1), "\(stage.host.events)")
    }

    @Test func skipIsNotAClick() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10, skipOffset: .seconds(0.5))])
        defer { stage.window.close() }
        try await stage.play()
        try #require(await stage.pictureTakesTaps())
        await stage.tap(CGPoint(x: Self.size.width - 45, y: 22))
        #expect(await stage.eventually { stage.host.videoEvents(adIndex: 0).last == .skip }, "\(stage.host.events)")
        #expect(stage.clicks == 0)
    }

    @Test func anIconsTapIsTheIconsClick() async throws {
        var ad = RendererFixtures.linearAd(duration: 10)
        ad.icons = [VASTIcon(program: "AdChoices", width: 60, height: 40, xPosition: .pixels(100), yPosition: .pixels(300), offset: 0,
                             resources: [.staticResource(url: "ccinn-sample://image/icon.png", creativeType: "image/png")],
                             clickThrough: "https://privacy.example/")]
        let stage = Stage([ad])
        defer { stage.window.close() }
        try await stage.play()
        try #require(await stage.pictureTakesTaps())
        #expect(await stage.eventually { stage.host.events.contains(.iconView(adIndex: 0, iconIndex: 0)) })
        await stage.settle()
        await stage.tap(CGPoint(x: 130, y: 320))
        #expect(await stage.eventually { stage.host.events.last == .iconClick(adIndex: 0, iconIndex: 0) }, "\(stage.host.events)")
        #expect(stage.clicks == 0)
    }

    @Test func aSwipeIsNotAClick() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)])
        defer { stage.window.close() }
        try await stage.play()
        try #require(await stage.pictureTakesTaps())
        await stage.drag(from: CGPoint(x: 60, y: 381), to: CGPoint(x: 240, y: 381))
        // Out and back: the finger moved, whatever its last point.
        stage.window.send(.leftMouseDown, Self.center)
        stage.window.send(.leftMouseDragged, CGPoint(x: 195, y: 460))
        stage.window.send(.leftMouseDragged, Self.center)
        stage.window.send(.leftMouseUp, Self.center)
        await stage.settle()
        #expect(stage.clicks == 0, "\(stage.host.events)")
        await stage.drag(from: Self.center, to: CGPoint(x: 197, y: 382), steps: 2)
        #expect(await stage.clicked(1), "a finger trembles: two points are a tap \(stage.host.events)")
    }

    /// When SwiftUI draws while the pod moves from ad 1 to ad 2.
    enum Drawing: CaseIterable {
        /// At each step, as a rule.
        case throughout
        /// Not before the release: a busy main thread goes from one ad to the next without a turn of the run loop (CI did),
        /// which yielding instead of sleeping does here.
        case never
        /// Only once ad 2 plays, before the release.
        case afterwards
    }

    /// A press on ad 1 released after ad 2 started is nobody's click, whatever SwiftUI drew in between. Quick: SwiftUI drops
    /// a long press for its length alone.
    @Test(arguments: Drawing.allCases, [true, false])
    func aPressDoesNotOutliveItsAd(drawing: Drawing, onLearnMore: Bool) async throws {
        let point = onLearnMore ? Self.learnMore : Self.center
        let stage = Stage([RendererFixtures.linearAd(duration: 2), RendererFixtures.linearAd(duration: 10)])
        defer { stage.window.close() }
        try await stage.play(duration: 2)
        try #require(await stage.pictureTakesTaps())
        stage.window.send(.leftMouseDown, point)
        stage.engine.tick(from: 1, to: 2)
        stage.engine.send(.ended)
        if drawing == .throughout {
            try #require(await stage.eventually { stage.engine.loaded.count == 2 })
            stage.window.window.contentView?.layoutSubtreeIfNeeded()
        } else {
            for _ in 0..<100_000 where stage.engine.loaded.count < 2 { await Task.yield() }
            try #require(stage.engine.loaded.count == 2)
        }
        stage.engine.send(.ready(duration: 10))
        stage.engine.tick(from: 0, to: 1)
        if drawing != .never {
            try await Task.sleep(for: .milliseconds(50))
            stage.window.window.contentView?.layoutSubtreeIfNeeded()
        }
        stage.window.send(.leftMouseUp, point)
        await stage.settle()
        #expect(!stage.host.events.contains(.videoClick(adIndex: 0)) && !stage.host.events.contains(.videoClick(adIndex: 1)), "\(stage.host.events)")
        try #require(await stage.pictureTakesTaps())
        await stage.tap(point)
        #expect(await stage.eventually { stage.host.events.contains(.videoClick(adIndex: 1)) })
    }

    @Test func noClickWhileLoading() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)])
        defer { stage.window.close() }
        try await stage.loaded()
        await stage.settle()
        await stage.tap(Self.center)
        await stage.tap(CGPoint(x: 80, y: 200))
        stage.engine.send(.ready(duration: 10))
        stage.engine.tick(from: 0, to: 1)
        await stage.settle()
        try #require(await stage.pictureTakesTaps())
        await stage.tap(Self.center)
        #expect(await stage.clicked(1), "\(stage.host.events)")
    }

    /// The reported bid: no companion, no skip. After the end the middle of the player says "Ad finished".
    @Test func theFinishedAdIsClickedOnItsPictureAndOnLearnMore() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)])
        defer { stage.window.close() }
        try await stage.play()
        try #require(await stage.pictureTakesTaps())
        await stage.end()
        #expect(await stage.eventually { stage.host.videoEvents(adIndex: 0).last == .complete })
        await stage.tap(Self.center)
        #expect(await stage.clicked(1), "on the \"Ad finished\" label: \(stage.host.events)")
        await stage.tap(CGPoint(x: 60, y: 250))
        #expect(await stage.clicked(2))
        await stage.tap(Self.learnMore)
        #expect(await stage.clicked(3))
        // The close control is not the picture.
        await stage.tap(CGPoint(x: Self.size.width - CloseControl.glyphCenterInset, y: CloseControl.glyphCenterInset))
        #expect(await stage.eventually { stage.host.events.last == .closed })
        #expect(stage.clicks == 3)
    }

    @Test func aPlayerThatPlayedNothingHasNoClick() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)])
        defer { stage.window.close() }
        try await stage.loaded()
        stage.engine.send(.failed("404"))
        await stage.settle()
        await stage.tap(Self.center)
        await stage.tap(Self.learnMore)
        #expect(stage.clicks == 0, "\(stage.host.events)")
    }

    @Test func aConnectedTVHasNoClick() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)], device: RendererFixtures.tv, placement: .ctvInstream,
                          size: CGSize(width: 960, height: 540))
        defer { stage.window.close() }
        try await stage.play()
        await stage.tap(CGPoint(x: 480, y: 270))
        #expect(stage.clicks == 0, "\(stage.host.events)")
    }

    @Test func aNativeVideosPictureIsNotTheVASTsClick() async throws {
        let stage = Stage([RendererFixtures.linearAd(duration: 10)], placement: .inFeed, role: .nativeVideo(assetID: 4),
                          size: CGSize(width: 358, height: 201))
        defer { stage.window.close() }
        try await stage.play()
        await stage.tap(CGPoint(x: 179, y: 90))
        #expect(stage.clicks == 0, "\(stage.host.events)")
    }
}
