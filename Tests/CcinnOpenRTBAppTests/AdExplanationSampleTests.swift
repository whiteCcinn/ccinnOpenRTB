import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// The explanation of every built-in sample, on every kind of device in every placement: rendered by the real kit, and
/// held against what the simulator does with it.
@MainActor
@Suite("Ad explanation: samples", .serialized)
struct AdExplanationSampleTests {
    nonisolated static let sampleIDs = SampleLibrary.all.map(\.id)

    private static func session() -> AdSession {
        AdSession(monitor: NetworkMonitor(transport: CountingTransport(), publishInterval: .zero), clock: ManualSessionClock(),
                  browser: RecordingBrowser(), opensClickThroughs: { false }, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() })
    }

    private static func settled(_ session: AdSession) async -> Bool {
        await Wait.until(timeout: .seconds(60)) {
            if case .preparing = session.phase { false } else { true }
        }
    }

    private static func explain(_ session: AdSession) -> AdExplanation {
        AdExplainer.explain(AdExplanationSource.input(session, texts: .init(response: session.responseText, request: session.requestText)))
    }

    /// What each sample is on the default phone, in the placement it suggests.
    nonisolated static let titles: [String: String] = [
        "ortb25-banner-html": "Banner 320×50",
        "ortb26-mraid-interstitial": "Interstitial, HTML rich media (MRAID 3)",
        "ortb26-app-install": "Interstitial, HTML rich media (MRAID 3)",
        "ortb25-nurl-markup": "Ad not delivered yet",
        "ortb26-html-omid": "Banner 300×250",
        "ortb25-native10-wrapped": "In-feed native ad",
        "ortb26-native12-eventtrackers": "In-feed native ad",
        "ortb26-vast20-inline": "Interstitial video",
        "ortb26-vast30-skippable": "Interstitial video",
        "ortb26-vast40-inline": "Interstitial video",
        "ortb26-vast41-ctv-pod": "Interstitial video pod of 2",
        "ortb26-vast42-verification": "Interstitial video",
        "ortb26-vast30-wrapper-chain": "Interstitial video",
        "ortb26-vast30-vpaid-only": "Video ad not shown (VAST error 403)",
        "ortb26-audio-vast40": "Audio ad",
        "ortb30-display-banner": "Image banner 320×50",
        "ortb30-display-native": "In-feed native ad",
        "ortb30-display-curl": "Banner 300×250",
        "ortb30-video": "Interstitial video",
        "ortb26-no-bid": "No bid",
    ]

    @Test func everySampleHasItsTitle() {
        #expect(Set(Self.titles.keys) == Set(Self.sampleIDs))
    }

    @Test(arguments: sampleIDs)
    func theTitleSaysWhatItIs(sampleID: String) async throws {
        let session = Self.session()
        await session.load(try #require(SampleLibrary.sample(id: sampleID)))
        try #require(await Self.settled(session))
        let explanation = Self.explain(session)
        #expect(explanation.title == Self.titles[sampleID])
        #expect(explanation.missing.isEmpty)
    }

    @Test(arguments: sampleIDs)
    func everyPlacementOnEveryKindOfDevice(sampleID: String) async throws {
        let sample = try #require(SampleLibrary.sample(id: sampleID))
        for family in DeviceProfile.Family.allCases {
            let device = try #require(DeviceCatalog.all.first { $0.family == family })
            let session = Self.session()
            session.device = device
            await session.load(sample, render: false)
            for placement in Placement.available(on: device) {
                session.placement = placement
                session.render()
                try #require(await Self.settled(session))
                let context = "\(sampleID) · \(device.name) · \(placement.rawValue)"
                let explanation = Self.explain(session)
                checkComplete(explanation, context: context)
                checkQuotes(explanation, of: sample, context: context)
                if session.phase == .ready { try await checkAgainstTheDevice(explanation, session: session, context: context) }
            }
        }
    }

    /// The request's skip, as the player takes it: after `skipafter`, only in a video longer than `skipmin`.
    @Test(arguments: [#""skip": 0"#, #""skip": 1"#, #""skip": 1, "skipafter": 7"#, #""skip": 1, "skipmin": 10"#, #""skip": 1, "skipmin": 15"#,
                      #""skip": 1, "skipmin": 30, "skipafter": 7"#, #""skip": 1, "skipafter": 15"#])
    func theRequestsSkip(_ skip: String) async throws {
        var sample = try #require(SampleLibrary.sample(id: "ortb26-vast40-inline"))
        let request = try #require(sample.request)
        #expect(request.contains(#""skip": 1"#))
        sample.request = request.replacingOccurrences(of: #""skip": 1"#, with: skip)
        for placement in [Placement.interstitial, .inFeed, .rewarded] {
            let session = Self.session()
            await session.load(sample, render: false)
            session.placement = placement
            session.render()
            try #require(await Self.settled(session))
            let context = "\(skip) · \(placement.rawValue)"
            let explanation = Self.explain(session)
            checkQuotes(explanation, of: sample, context: context)
            try await checkAgainstTheDevice(explanation, session: session, context: context)
        }
    }

    // MARK: Checks

    /// Everything has something to say, in plain words, and only once.
    private func checkComplete(_ explanation: AdExplanation, context: String) {
        #expect(!explanation.title.isEmpty && explanation.title.count <= 60, "\(context): \(explanation.title)")
        #expect(explanation.shortTitle.count <= explanation.title.count, "\(context)")
        #expect((3...5).contains(explanation.steps.count), "\(context): \(explanation.steps)")
        #expect(!explanation.evidence.isEmpty || !explanation.assumptions.isEmpty, "\(context)")
        #expect(!explanation.money.isEmpty && !explanation.terms.isEmpty, "\(context)")
        #expect(Set(explanation.terms).count == explanation.terms.count && explanation.terms.count <= 16, "\(context)")
        #expect(Set(explanation.money.map(\.moment)).count == explanation.money.count, "\(context)")
        var texts: [String] = [explanation.title, explanation.summary]
        for evidence in explanation.evidence { texts += [evidence.code, evidence.meaning] }
        texts += explanation.assumptions
        texts += explanation.steps
        for money in explanation.money { texts += [money.moment, money.effect] }
        texts += explanation.warnings
        for term in explanation.terms { texts += [term.name, term.text] }
        for text in texts {
            #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty && text.count < 420, "\(context): \(text)")
            #expect(!text.contains("Optional(") && !text.contains("nil") && !text.contains("  "), "\(context): \(text)")
            #expect(text.filter { $0 == "`" }.count.isMultiple(of: 2), "\(context): \(text)")
        }
    }

    /// Every quote of the response and the request is there, at its path, with its value.
    private func checkQuotes(_ explanation: AdExplanation, of sample: Sample, context: String) {
        for evidence in explanation.evidence {
            let text: String? = switch evidence.origin {
            case .response: sample.response
            case .request: sample.request
            case .markup, .simulator: nil
            }
            guard let text else { continue }
            for quote in evidence.quotes where !quote.path.isEmpty {
                #expect(JSONQuotes.value(at: quote.path, of: text) == quote.value, "\(context): \(quote.code)")
            }
        }
    }

    /// What the explanation says is what the renderer is asked to do.
    private func checkAgainstTheDevice(_ explanation: AdExplanation, session: AdSession, context: String) async throws {
        let request = try #require(session.renderRequest)
        let input = AdExplanationSource.input(session, texts: .init())
        #expect(input.presentation.allowsClickThrough == request.allowsClickThrough, "\(context)")
        switch RendererKind.resolve(request) {
        case .video, .audio:
            try await checkAgainstThePlayer(explanation, presentation: input.presentation, request: request, context: context)
        case .message:
            #expect(explanation.kind == .notShown, "\(context)")
        case .html, .image, .native:
            let duration = FullscreenChromePolicy.displayRewardDuration
            let close = FullscreenChromePolicy.phase(placement: session.placement, elapsed: 0)
            let text = explanation.steps.joined(separator: " ")
            switch close {
            case .none: #expect(!text.contains("✕ appears"), "\(context)")
            case let .closeIn(seconds): #expect(text.contains("✕ appears after \(seconds) s"), "\(context)")
            case let .rewardIn(seconds, _): #expect(seconds == Int(duration) && text.contains("after \(seconds) s on screen the reward"), "\(context)")
            case .closable: Issue.record("closable at once: \(context)")
            }
        }
    }

    /// The real player, driven to its end: whether it can be skipped and when, the reward, the end card, what it plays.
    private func checkAgainstThePlayer(_ explanation: AdExplanation, presentation: AdPresentation, request: RenderRequest, context: String) async throws {
        let vast = try #require(request.vast)
        let host = RecordingHost(device: request.device)
        let engine = FakeEngine()
        let configuration = VASTPlayerConfiguration(request: request, role: .ad(audioOnly: presentation.isAudio), playerSize: request.adSize)
        let model = VASTPlayerModel(vast: vast, configuration: configuration, host: host, engine: engine)
        defer { model.teardown() }
        model.start()
        for (index, ad) in presentation.ads.enumerated() {
            if let error = ad.error {
                #expect(await Wait.until(timeout: .seconds(60)) { host.events.contains(.error(error, adIndex: index)) }, "\(context): ad \(index)")
                continue
            }
            try #require(await Wait.until(timeout: .seconds(60)) { engine.loaded.count > 0 && model.currentItem?.adIndex == index && model.phase == .loading }, "\(context): ad \(index)")
            let duration = try #require(ad.duration)
            engine.send(.ready(duration: duration))
            switch model.skipState {
            case .hidden: #expect(ad.skipAfter == nil, "\(context)")
            case let .countdown(seconds): #expect(ad.skipAfter.map { PlayerClock.wholeSeconds($0) } == seconds, "\(context)")
            case .available: #expect(ad.skipAfter == 0, "\(context)")
            }
            engine.tick(from: 0, to: duration, step: 0.5)
            engine.send(.ended)
        }
        #expect(await Wait.until(timeout: .seconds(60)) { model.phase == .finished }, "\(context)")
        #expect(model.rewardGranted == (explanation.steps.joined().contains("the reward is granted") && explanation.kind != .notShown), "\(context)")
        if presentation.isAudio {
            #expect(presentation.endCard == nil, "\(context)")
        } else {
            #expect(model.endCard?.choice.companion == presentation.endCard, "\(context)")
        }
        #expect((model.startedAds == 0) == (explanation.kind == .notShown), "\(context)")
    }
}

/// Reads a value of JSON text at `seatbid[0].bid[0].mtype`, as an explanation quotes it.
enum JSONQuotes {
    static func value(at path: String, of json: String) -> String? {
        guard let root = try? JSONValue.parse(json) else { return nil }
        var current: JSONValue? = root
        for part in path.split(separator: ".") {
            let pieces = part.split(separator: "[")
            guard let key = pieces.first else { return nil }
            current = current?[String(key)]
            for index in pieces.dropFirst() { current = Int(index.dropLast()).flatMap { current?[$0] } }
        }
        switch current {
        case nil: return nil
        case .object?: return "{…}"
        case .array?: return "[…]"
        case let value?:
            let text = value.serialized()
            return text.count > 64 ? text.prefix(64) + "…" : text
        }
    }
}
