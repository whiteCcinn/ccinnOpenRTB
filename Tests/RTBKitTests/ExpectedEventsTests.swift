import Foundation
import Testing
@testable import RTBKit

private typealias Progress = ExpectedEvents.Progress
private typealias State = ExpectedEvents.State

private struct NoFetcher: VASTFetcher {
    struct Refused: Error {}
    func fetchVAST(_ url: String, parentRequestID: UUID?) async throws -> (body: String, requestID: UUID?) { throw Refused() }
}

private enum Expected {
    static func catalogue(_ candidate: AdCandidate, native: NativeAd? = nil, vast: ResolvedVAST? = nil,
                          surface: ExpectedEvents.Surface = ExpectedEvents.Surface(), exchangeSendsWinNotice: Bool = true,
                          context: MacroContext = TrackingFixtures.context) -> ExpectedEvents.Catalogue {
        let options = TrackingPlan.Options(exchangeSendsWinNotice: exchangeSendsWinNotice, runsOMIDVerifications: surface.runsOpenMeasurement)
        return ExpectedEvents.catalogue(ExpectedEvents.Ad(candidate: candidate, native: native, vast: vast, surface: surface,
                                                          exchangeSendsWinNotice: exchangeSendsWinNotice)) { event in
            TrackingPlan.requests(for: event, candidate: candidate, native: native, vast: vast, context: context, options: options)
        }
    }

    static func video(_ xml: String, format: AdFormat = .video) async -> (candidate: AdCandidate, vast: ResolvedVAST) {
        let vast = await VASTResolver(fetcher: NoFetcher(), macroContext: TrackingFixtures.context).resolve(.xml(xml))
        var candidate = TrackingFixtures.banner
        candidate.format = format
        candidate.markup = .vast(.xml(xml))
        return (candidate, vast)
    }

    static func event(_ event: AdLifecycleEvent, in catalogue: ExpectedEvents.Catalogue) -> ExpectedEvent? {
        catalogue.events.first { $0.event == event }
    }

    static func state(_ event: AdLifecycleEvent, in catalogue: ExpectedEvents.Catalogue, _ progress: Progress) -> State? {
        Expected.event(event, in: catalogue).map { ExpectedEvents.state(of: $0, in: progress) }
    }

    /// `automatic | won | 1 | not yet: when the bid wins`.
    static func lines(_ catalogue: ExpectedEvents.Catalogue, _ progress: Progress) -> [String] {
        catalogue.events.map { expected in
            let subject = switch expected.subject {
            case let .lifecycle(event): String(describing: event)
            case let .unreported(name): name
            }
            let state = switch ExpectedEvents.state(of: expected, in: progress) {
            case let .fired(times): "fired ×\(times)"
            case let .notYet(when): "not yet: " + when
            case let .notApplicable(why): "n/a: " + why
            case let .blocked(why): "blocked: " + why
            }
            return "\(subject) | \(expected.trigger) | \(expected.requestCount) | \(state)"
        }
    }
}

@Suite("Expected events – display")
struct ExpectedDisplayEventsTests {
    @Test func anHTMLBannerBeforeItRenders() {
        let catalogue = Expected.catalogue(TrackingFixtures.banner)
        #expect(Expected.lines(catalogue, Progress(stage: .onDevice, fired: [.won: 1])) == [
            "won | automatic | 1 | fired ×1",
            "rendered | automatic | 1 | not yet: when the creative's document has loaded",
            "viewable(RTBKit.ViewabilityLevel.mrc50) | automatic | 0 | n/a: no tracker in the ad asks for it",
            "viewable(RTBKit.ViewabilityLevel.mrc100) | automatic | 0 | n/a: no tracker in the ad asks for it",
            "click(assetID: nil) | user | 0 | n/a: an HTML creative opens its own links: its click trackers are in its markup",
            "loss(reason: 0) | conditional | 1 | n/a: only a bid that loses sends it (Lose)",
        ])
    }

    @Test func requestsAreThePlansTemplates() throws {
        let catalogue = Expected.catalogue(TrackingFixtures.banner)
        let won = try #require(Expected.event(.won, in: catalogue))
        #expect(won.requests == [ExpectedEvent.Request(category: .win, template: "https://t.example/win?p=${AUCTION_PRICE}&a=${AUCTION_ID}",
                                                       source: "bid 0.0 › win notice")])
    }

    @Test func aBidWithoutNoticesSaysSo() {
        var candidate = TrackingFixtures.banner
        (candidate.winURL, candidate.billingURL) = (nil, nil)
        let catalogue = Expected.catalogue(candidate)
        #expect(Expected.state(.won, in: catalogue, Progress()) == .notApplicable("the bid has no win notice"))
        #expect(Expected.state(.rendered, in: catalogue, Progress()) == .notApplicable("the bid has no billing notice or impression tracker"))
    }

    /// The win notice delivers the markup: what else the ad does is known then.
    @Test func markupThatIsNotDeliveredYet() {
        var candidate = TrackingFixtures.banner
        candidate.markup = .none
        let catalogue = Expected.catalogue(candidate)
        #expect(catalogue.events.compactMap(\.event) == [.won, .rendered, .loss(reason: 0)])
        #expect(Expected.state(.rendered, in: catalogue, Progress()) == .notYet("once the markup is delivered and on screen"))
    }

    @Test func noWinNoticeWhenTheExchangeSendsItItself() {
        let catalogue = Expected.catalogue(TrackingFixtures.banner, exchangeSendsWinNotice: false)
        #expect(Expected.state(.won, in: catalogue, Progress()) == .notApplicable("the simulator does not send the win notice (Macros)"))
    }

    @Test func viewabilityWaitsForTheTimerAndSaysWhatHoldsItBack() {
        var candidate = TrackingFixtures.banner
        candidate.markup = .image(ImageBanner(imageURL: "https://i.example/a.png", link: AdLink(url: "https://l.example/")))
        candidate.adcomEvents = [AdcomEvent(type: 3, method: 1, url: "https://t.example/v50"), AdcomEvent(type: 4, method: 1, url: "https://t.example/v100"),
                                 AdcomEvent(type: 501, method: 1, url: "https://t.example/vendor")]
        let catalogue = Expected.catalogue(candidate)
        let full = Progress(stage: .onDevice, fired: [.won: 1, .rendered: 1])
        #expect(Expected.state(.viewable(.mrc50), in: catalogue, full) == .notYet("after 1 s with 50 % in view"))
        #expect(Expected.state(.viewable(.mrc100), in: catalogue, full) == .notYet("after 1 s with 100 % in view"))
        #expect(Expected.state(.click(assetID: nil), in: catalogue, full) == .notYet("when the user taps the image"))

        var third = full
        third.fractionInView = 0.499
        #expect(Expected.state(.viewable(.mrc50), in: catalogue, third) == .blocked("49 % in view: it needs 50 %"))
        third.fractionInView = 0.5
        #expect(Expected.state(.viewable(.mrc50), in: catalogue, third) == .notYet("after 1 s with 50 % in view"))
        #expect(Expected.state(.viewable(.mrc100), in: catalogue, third) == .blocked("50 % in view: it needs 100 %"))
        // `ViewabilityTracker` counts 99.9 % as all of it.
        third.fractionInView = 0.9995
        #expect(Expected.state(.viewable(.mrc100), in: catalogue, third) == .notYet("after 1 s with 100 % in view"))

        var covered = full
        covered.coveredBy = "Google Play"
        covered.fractionInView = 0
        #expect(Expected.state(.viewable(.mrc50), in: catalogue, covered) == .blocked("Google Play covers the ad"))
        #expect(catalogue.events.last { $0.event == nil }?.requests.map(\.template) == ["https://t.example/vendor"])
    }

    @Test func nothingIsAFailureWhilePreparing() {
        let catalogue = Expected.catalogue(TrackingFixtures.banner)
        #expect(Expected.state(.rendered, in: catalogue, Progress()) == .notYet("when the creative's document has loaded"))
        #expect(ExpectedEvents.summary(of: catalogue.events, in: Progress()) == ExpectedEvents.Summary(notYet: 2))
    }

    @Test func aRenderThatFailsOrWaitsHoldsEverythingBack() {
        let catalogue = Expected.catalogue(TrackingFixtures.banner)
        let waiting = Progress(stage: .waiting("it needs Real mode"), fired: [.won: 1])
        #expect(Expected.state(.rendered, in: catalogue, waiting) == .blocked("it needs Real mode"))
        #expect(Expected.state(.won, in: catalogue, waiting) == .fired(times: 1))
        let failed = Progress(stage: .notRendered("no markup"))
        #expect(ExpectedEvents.summary(of: catalogue.events, in: failed) == ExpectedEvents.Summary(blocked: 2))
    }

    @Test func aLostBidExpectsItsLossNoticeOnly() {
        let catalogue = Expected.catalogue(TrackingFixtures.banner)
        let lost = Progress(stage: .lost, fired: [.loss(reason: 102): 1])
        #expect(Expected.state(.loss(reason: 0), in: catalogue, lost) == .fired(times: 1), "whatever the reason it was sent with")
        #expect(Expected.state(.won, in: catalogue, lost) == .notApplicable("the bid lost the auction"))
        #expect(ExpectedEvents.summary(of: catalogue.events, in: lost) == ExpectedEvents.Summary())
    }

    @Test func aPlayThatEndedKeepsWhatItHadNotReached() {
        var candidate = TrackingFixtures.banner
        candidate.markup = .image(ImageBanner(imageURL: "https://i.example/a.png", link: AdLink(url: "https://l.example/")))
        let catalogue = Expected.catalogue(candidate)
        let ended = Progress(stage: .onDevice, hasEnded: true, fired: [.won: 1])
        #expect(Expected.state(.rendered, in: catalogue, ended) == .blocked("the play ended first"))
        #expect(Expected.state(.click(assetID: nil), in: catalogue, ended) == .notApplicable("it did not happen in this play"))
    }

    @Test func aTVOpensNoClickThroughs() {
        var candidate = TrackingFixtures.banner
        candidate.markup = .image(ImageBanner(imageURL: "https://i.example/a.png", link: AdLink(url: "https://l.example/", clickTrackers: ["https://c.example/"])))
        let catalogue = Expected.catalogue(candidate, surface: ExpectedEvents.Surface(opensClickThroughs: false))
        #expect(Expected.state(.click(assetID: nil), in: catalogue, Progress(stage: .onDevice)) == .notApplicable("a connected TV opens no click-throughs"))
    }
}

@Suite("Expected events – Native")
struct ExpectedNativeEventsTests {
    private var native: NativeAd {
        NativeAd(version: "1.2", assets: [NativeAsset(id: 1, content: .title(text: "T")),
                                          NativeAsset(id: 4, content: .data(value: "Go", label: nil, type: .callToAction), link: AdLink(url: "https://l4.example/"))],
                 link: AdLink(url: "https://l.example/", clickTrackers: ["https://c.example/"]), impressionTrackers: ["https://i.example/"],
                 eventTrackers: [NativeEventTracker(event: 2, method: 1, url: "https://t.example/v50"),
                                 NativeEventTracker(event: 555, method: 2, url: "https://om.example/v.js"),
                                 NativeEventTracker(event: 600, method: 1, url: "https://t.example/600")])
    }

    private var candidate: AdCandidate {
        var candidate = TrackingFixtures.banner
        candidate.format = .native
        candidate.markup = .native("{}")
        return candidate
    }

    @Test func aNativeAd() {
        let catalogue = Expected.catalogue(candidate, native: native)
        #expect(Expected.lines(catalogue, Progress(stage: .onDevice, fired: [.won: 1, .rendered: 1])) == [
            "won | automatic | 1 | fired ×1",
            "rendered | automatic | 2 | fired ×1",
            "viewable(RTBKit.ViewabilityLevel.mrc50) | automatic | 1 | not yet: after 1 s with 50 % in view",
            "viewable(RTBKit.ViewabilityLevel.mrc100) | automatic | 0 | n/a: no tracker in the ad asks for it",
            "viewable(RTBKit.ViewabilityLevel.video50) | automatic | 0 | n/a: the ad has no video asset",
            "click(assetID: nil) | user | 2 | not yet: when the user taps the ad",
            "click(assetID: Optional(4)) | user | 1 | not yet: when the user taps asset 4",
            "Native event 555 | conditional | 1 | n/a: an Open Measurement script: run in Real mode, no event of the ad",
            "Native event 600 | conditional | 1 | n/a: an exchange's own event type: the simulator does not know when it happens",
            "loss(reason: 0) | conditional | 1 | n/a: only a bid that loses sends it (Lose)",
        ])
    }

    /// Native 1.2 §5.4: an asset without a link of its own is clicked as the ad.
    @Test func aTapOnAnAssetWithoutALinkIsTheAdsClick() {
        let catalogue = Expected.catalogue(candidate, native: native)
        let progress = Progress(stage: .onDevice, fired: [.click(assetID: 1): 2])
        #expect(Expected.state(.click(assetID: nil), in: catalogue, progress) == .fired(times: 2))
        #expect(Expected.state(.click(assetID: 4), in: catalogue, progress) == .notYet("when the user taps asset 4"))
    }

    /// A Native video is measured as event 4 of the ad; it shows no companions and its picture is the Native ad's click.
    @Test func aNativeVideosOwnEvents() async {
        var ad = native
        ad.assets.append(NativeAsset(id: 9, content: .video(vastTag: "<VAST/>")))
        let (_, vast) = await Expected.video(VASTSamples.inline30Skippable)
        let catalogue = Expected.catalogue(candidate, native: ad, vast: vast)
        #expect(catalogue.events.filter { $0.event == .rendered }.count == 1)
        #expect(Expected.event(.videoViewability(.viewable, adIndex: 0), in: catalogue) == nil)
        let state = Expected.state(.companionView(adIndex: 0, companionIndex: 0), in: catalogue, Progress(stage: .onDevice))
        #expect(state == .notApplicable("a Native ad's video shows no companions"))
        #expect(Expected.state(.videoClick(adIndex: 0), in: catalogue, Progress(stage: .onDevice)) == .notYet("when the user taps Learn more"))
    }
}

@Suite("Expected events – VAST")
struct ExpectedVASTEventsTests {
    private let overlays = [0: ExpectedEvents.Overlays(companions: [0])]

    private func skippable() async -> (ExpectedEvents.Catalogue, ResolvedVAST) {
        let (candidate, vast) = await Expected.video(VASTSamples.inline30Skippable)
        return (Expected.catalogue(candidate, vast: vast, surface: ExpectedEvents.Surface(overlays: overlays)), vast)
    }

    @Test func theSkippableSampleBeforeItPlays() async {
        let (catalogue, _) = await skippable()
        #expect(catalogue.adCount == 1 && catalogue.omitted == 0)
        #expect(Expected.lines(catalogue, Progress(stage: .onDevice, fired: [.won: 1])) == [
            "won | automatic | 1 | fired ×1",
            "rendered | automatic | 1 | not yet: at the first frame of the first ad that plays",
            "video(RTBKit.VASTEvent.creativeView, adIndex: 0) | automatic | 2 | not yet: at the first frame",
            "video(RTBKit.VASTEvent.start, adIndex: 0) | automatic | 1 | not yet: at the first frame",
            "video(RTBKit.VASTEvent.firstQuartile, adIndex: 0) | automatic | 1 | not yet: at 3.75 s of 15 s",
            "video(RTBKit.VASTEvent.progress(RTBKit.VASTOffset.percent(25.0)), adIndex: 0) | automatic | 1 | not yet: at 3.75 s of 15 s",
            "video(RTBKit.VASTEvent.midpoint, adIndex: 0) | automatic | 1 | not yet: at 7.5 s of 15 s",
            "video(RTBKit.VASTEvent.progress(RTBKit.VASTOffset.seconds(10.0)), adIndex: 0) | automatic | 1 | not yet: at 10 s of 15 s",
            "video(RTBKit.VASTEvent.thirdQuartile, adIndex: 0) | automatic | 1 | not yet: at 11.25 s of 15 s",
            "video(RTBKit.VASTEvent.complete, adIndex: 0) | automatic | 1 | not yet: at the end (15 s)",
            "video(RTBKit.VASTEvent.skip, adIndex: 0) | user | 1 | not yet: when the user skips it, from 5 s",
            "video(RTBKit.VASTEvent.mute, adIndex: 0) | user | 1 | not yet: when the user mutes it",
            "video(RTBKit.VASTEvent.unmute, adIndex: 0) | user | 1 | not yet: when the user unmutes it",
            "video(RTBKit.VASTEvent.pause, adIndex: 0) | user | 1 | not yet: when it pauses: the user, out of view, or another screen over it",
            "video(RTBKit.VASTEvent.resume, adIndex: 0) | user | 1 | not yet: when it plays again after a pause",
            "video(RTBKit.VASTEvent.closeLinear, adIndex: 0) | user | 1 | n/a: this player closes only after the ad has ended",
            "video(RTBKit.VASTEvent.playerExpand, adIndex: 0) | user | 1 | n/a: this player has no full-screen control",
            "video(RTBKit.VASTEvent.playerCollapse, adIndex: 0) | user | 1 | n/a: this player has no full-screen control",
            "videoViewability(RTBKit.VideoViewability.viewable, adIndex: 0) | automatic | 0 | n/a: no tracker in the ad asks for it",
            "videoViewability(RTBKit.VideoViewability.notViewable, adIndex: 0) | conditional | 0 | n/a: no tracker in the ad asks for it",
            "videoViewability(RTBKit.VideoViewability.undetermined, adIndex: 0) | conditional | 0 | n/a: only for audio: the simulator sees this ad",
            "companionView(adIndex: 0, companionIndex: 0) | automatic | 1 | not yet: when the companion shows, with the ad or as its end card",
            "companionClick(adIndex: 0, companionIndex: 0) | user | 2 | not yet: when the user taps the companion",
            "videoClick(adIndex: 0) | user | 2 | not yet: when the user taps the video or Learn more",
            "error(RTBKit.VASTErrorCode.undefinedError, adIndex: Optional(0)) | conditional | 1 | not yet: only if the ad cannot play",
            "loss(reason: 0) | conditional | 1 | n/a: only a bid that loses sends it (Lose)",
        ])
    }

    /// The catalogue and the plan agree on every event the player can report: the tracker an ad names is in it exactly once.
    @Test(arguments: SampleLibrary.all.map(\.id)) func everyTrackerOfTheVASTSamplesIsListedOnce(sampleID: String) async throws {
        let sample = try #require(SampleLibrary.sample(id: sampleID))
        let candidate = InputParser.parse(sample.response, request: sample.request).candidates.first ?? TrackingFixtures.banner
        guard case let .vast(source) = candidate.markup, case .xml = source else { return }
        let vast = await VASTResolver(fetcher: NoFetcher(), macroContext: TrackingFixtures.context).resolve(source)
        let catalogue = Expected.catalogue(candidate, vast: vast)
        for (index, ad) in vast.ads.enumerated() {
            let listed = catalogue.events.filter { $0.event?.vastAdIndex == index }.flatMap(\.requests)
            for tracking in ad.trackingEvents {
                #expect(listed.filter { $0.template == tracking.url }.count == 1, "\(tracking.event) of ad \(index)")
            }
            for url in ad.impressions + ad.clickTrackings + ad.errors {
                #expect(listed.contains { $0.template == url }, "\(url)")
            }
        }
        #expect(Set(catalogue.events.map(\.subject)).count == catalogue.events.count, "no event twice")
    }

    @Test func aDroppedQuartileIsMissingAndEverythingElseFired() async {
        let (catalogue, _) = await skippable()
        var fired: [AdLifecycleEvent: Int] = [.won: 1, .rendered: 1, .companionView(adIndex: 0, companionIndex: 0): 1]
        for event: VASTEvent in [.creativeView, .start, .firstQuartile, .progress(.percent(25)), .progress(.seconds(10)), .thirdQuartile, .complete] {
            fired[.video(event, adIndex: 0)] = 1
        }
        let progress = Progress(stage: .onDevice, fired: fired)
        #expect(ExpectedEvents.summary(of: catalogue.events, in: progress) == ExpectedEvents.Summary(fired: 10, blocked: 1))
        #expect(Expected.state(.video(.midpoint, adIndex: 0), in: catalogue, progress) == .blocked("the ad has ended"))
    }

    @Test func thePlayheadsMomentsFollowTheMediaAndThePause() async {
        let (catalogue, _) = await skippable()
        var progress = Progress(stage: .onDevice, fired: [.rendered: 1, .video(.start, adIndex: 0): 1],
                                playback: [0: Progress.Playback(playhead: 3.2, duration: 30, isPlaying: true)])
        #expect(Expected.state(.video(.midpoint, adIndex: 0), in: catalogue, progress) == .notYet("at 15 s of 30 s"))
        progress.playback[0]?.isPlaying = false
        #expect(Expected.state(.video(.midpoint, adIndex: 0), in: catalogue, progress) == .notYet("at 15 s of 30 s; paused at 3.2 s"))
        progress.coveredBy = "Google Play"
        #expect(Expected.state(.video(.complete, adIndex: 0), in: catalogue, progress) == .notYet("at the end (30 s); paused while Google Play covers the ad"))
        // A media file shorter than the offset: the offset is never reached.
        progress.playback[0] = Progress.Playback(playhead: 3.2, duration: 6, isPlaying: true)
        #expect(Expected.state(.video(.progress(.seconds(10)), adIndex: 0), in: catalogue, progress) == .notApplicable("at 10 s: ad 1 ends at 6 s"))
    }

    @Test func aSkippedAdsRestIsHeldBackAndItsEndCardIsNot() async {
        let (catalogue, _) = await skippable()
        let progress = Progress(stage: .onDevice, fired: [.rendered: 1, .video(.start, adIndex: 0): 1, .video(.skip, adIndex: 0): 1])
        #expect(Expected.state(.video(.midpoint, adIndex: 0), in: catalogue, progress) == .blocked("the ad was skipped: the rest of it does not play"))
        #expect(Expected.state(.companionView(adIndex: 0, companionIndex: 0), in: catalogue, progress)
            == .notYet("when the companion shows, with the ad or as its end card"))
        #expect(Expected.state(.videoClick(adIndex: 0), in: catalogue, progress) == .notYet("when the user taps the video or Learn more"))
    }

    @Test func anAdThatFailedSaysItsCode() async {
        let (catalogue, _) = await skippable()
        let progress = Progress(stage: .onDevice, fired: [.error(.noSupportedMedia, adIndex: 0): 1])
        #expect(Expected.state(.video(.start, adIndex: 0), in: catalogue, progress) == .blocked("the ad stopped with error 403"))
        #expect(Expected.state(.error(.undefinedError, adIndex: 0), in: catalogue, progress) == .fired(times: 1), "one expected error for every code")
    }

    @Test func skippingIsNotOfferedWhereThePlayerDoesNot() async {
        let (candidate, vast) = await Expected.video(VASTSamples.inline30Skippable)
        let rewarded = Expected.catalogue(candidate, vast: vast, surface: ExpectedEvents.Surface(allowsSkip: false))
        #expect(Expected.state(.video(.skip, adIndex: 0), in: rewarded, Progress(stage: .onDevice)) == .notApplicable("a rewarded ad is watched to the end"))
        let tv = Expected.catalogue(candidate, vast: vast, surface: ExpectedEvents.Surface(opensClickThroughs: false, closesWhilePlaying: true,
                                                                                          showsCompanions: false))
        #expect(Expected.state(.video(.closeLinear, adIndex: 0), in: tv, Progress(stage: .onDevice)) == .notYet("when the user goes Back while it plays"))
        #expect(Expected.state(.companionView(adIndex: 0, companionIndex: 0), in: tv, Progress(stage: .onDevice))
            == .notApplicable("this player shows no companions"))
    }

    /// Loaded but unseen: the impression is held back, not "not loaded yet".
    @Test func aHeldImpressionIsHeldBack() {
        let catalogue = Expected.catalogue(TrackingFixtures.banner)
        var progress = Progress(stage: .onDevice)
        progress.holdsImpression = true
        #expect(Expected.state(.rendered, in: catalogue, progress) == .blocked("the ad has loaded, and nobody has seen it: it waits for the first of it in view"))
        progress.coveredBy = "the lock screen"
        #expect(Expected.state(.rendered, in: catalogue, progress) == .blocked("the ad has loaded: the lock screen covers it"))
    }

    /// The request's skip stands in for a missing `skipoffset`; a rewarded ad can be closed before its reward.
    @Test func theRequestsSkipAndTheRewardAreTheSurfaces() async {
        var (candidate, vast) = await Expected.video(VASTSamples.inline30Skippable)
        candidate.format = .video
        func state(_ event: VASTEvent, _ surface: ExpectedEvents.Surface) -> ExpectedEvents.State? {
            Expected.state(.video(event, adIndex: 0), in: Expected.catalogue(candidate, vast: vast, surface: surface), Progress(stage: .onDevice))
        }
        for index in vast.ads[0].inline.creatives.indices { vast.ads[0].inline.creatives[index].linear?.skipOffset = nil }
        #expect(state(.skip, .init()) == .notApplicable("the ad has no skipoffset"))
        #expect(state(.skip, .init(requestedSkip: .init(after: 4))) == .notYet("when the user skips it, from 4 s"))
        #expect(state(.skip, .init(requestedSkip: .init(minimumDuration: 15))) == .notApplicable("the ad has no skipoffset"), "not longer than skipmin")
        vast.ads[0].trackingEvents.append(VASTTracking(event: .closeLinear, url: "https://t.example/close"))
        #expect(state(.closeLinear, .init()) == .notApplicable("this player closes only after the ad has ended"))
        #expect(state(.closeLinear, .init(closesBeforeReward: true)) == .notYet("when the user closes it and gives the reward up"))
    }

    @Test func viewableAndNotViewableExcludeEachOther() async {
        var (candidate, vast) = await Expected.video(VASTSamples.inline30Skippable)
        candidate.format = .video
        vast.ads[0].viewableImpression = VASTViewableImpression(viewable: ["https://v.example/y"], notViewable: ["https://v.example/n"])
        let catalogue = Expected.catalogue(candidate, vast: vast)
        let open = Progress(stage: .onDevice, fired: [.rendered: 1])
        #expect(Expected.state(.videoViewability(.viewable, adIndex: 0), in: catalogue, open) == .notYet("after 2 s of playback with 50 % in view"))
        #expect(Expected.state(.videoViewability(.notViewable, adIndex: 0), in: catalogue, open)
            == .notYet("only if the ad ends before 2 s with 50 % in view"))
        let viewable = Progress(stage: .onDevice, fired: [.videoViewability(.viewable, adIndex: 0): 1])
        #expect(Expected.state(.videoViewability(.notViewable, adIndex: 0), in: catalogue, viewable) == .notApplicable("the ad was viewable"))
        let not = Progress(stage: .onDevice, fired: [.videoViewability(.notViewable, adIndex: 0): 1, .video(.skip, adIndex: 0): 1])
        #expect(Expected.state(.videoViewability(.viewable, adIndex: 0), in: catalogue, not) == .blocked("the ad ended before 2 s with 50 % in view"))
    }

    @Test func anAudioAdsViewabilityIsUndetermined() async {
        let (candidate, vast) = await Expected.video(VASTSamples.audio40, format: .audio)
        let catalogue = Expected.catalogue(candidate, vast: vast)
        #expect(Expected.event(.videoViewability(.undetermined, adIndex: 0), in: catalogue)?.trigger == .automatic)
        #expect(Expected.state(.videoViewability(.viewable, adIndex: 0), in: catalogue, Progress(stage: .onDevice))
            == .notApplicable("an audio ad cannot be seen"))
    }

    @Test func equivalentSpellingsAreOneEvent() {
        let trackings = [VASTTracking(event: .fullscreen, url: "a"), VASTTracking(event: .playerExpand, url: "b"), VASTTracking(event: .close, url: "c"),
                         VASTTracking(event: .closeLinear, url: "d")]
        let events = ExpectedEventsBuilder.playerEvents(of: trackings)
        #expect(events.filter { $0 == .playerExpand || $0 == .fullscreen } == [.playerExpand])
        #expect(events.filter { $0 == .close || $0 == .closeLinear } == [.closeLinear])
    }

    @Test func aVASTWithoutAdsExpectsItsErrorAndSaysWhyNothingElseComes() {
        var candidate = TrackingFixtures.banner
        candidate.markup = .vast(.xml("<VAST/>"))
        let vast = ResolvedVAST(failure: .noAdsAfterWrapper, failureErrorURLs: ["https://e.example/?c=[ERRORCODE]"])
        let catalogue = Expected.catalogue(candidate, vast: vast)
        let progress = Progress(stage: .notRendered("error 303"), fired: [.error(.noAdsAfterWrapper, adIndex: nil): 1])
        #expect(Expected.state(.error(.noAdsAfterWrapper, adIndex: nil), in: catalogue, progress) == .fired(times: 1))
        #expect(Expected.state(.rendered, in: catalogue, progress) == .blocked("error 303"))
    }

    // MARK: Bounds

    @Test func aHugePodIsListedUpToTheLimit() {
        var candidate = TrackingFixtures.banner
        candidate.markup = .vast(.xml("<VAST/>"))
        let ad = ResolvedVASTAd(inline: VASTInline(), impressions: ["https://i.example/"])
        let catalogue = Expected.catalogue(candidate, vast: ResolvedVAST(ads: Array(repeating: ad, count: 500)))
        #expect(catalogue.adCount == 500)
        #expect(catalogue.omitted == 480)
        #expect(Set(catalogue.events.compactMap { $0.event?.vastAdIndex }).max() == 19)
    }

    @Test func anAdWithHugeTrackerListsStopsAtTheBudget() {
        var candidate = TrackingFixtures.banner
        candidate.markup = .vast(.xml("<VAST/>"))
        let trackings = (0..<200_000).map { VASTTracking(event: .other("e\($0)"), url: "https://t.example/\($0)") }
        let ad = ResolvedVASTAd(inline: VASTInline(), trackingEvents: trackings)
        let recorder = CallCounter()
        let catalogue = ExpectedEvents.catalogue(ExpectedEvents.Ad(candidate: candidate, vast: ResolvedVAST(ads: [ad]))) { event in
            if event.vastAdIndex != nil { recorder.count += 1 }
            return []
        }
        #expect(recorder.count <= 10, "2,000,000 visits at 200,000 each")
        #expect(catalogue.omitted > 199_000)
        #expect(catalogue.events.count < ExpectedEvents.Limits.eventsPerAd)
    }

    @Test func untrustedNumbersNeverTrap() {
        for value in [Double.nan, .infinity, -.infinity, -1, 1e300] {
            #expect(!ExpectedEventText.seconds(value).isEmpty)
            #expect(!ExpectedEventText.time(of: .percent(value), duration: nil).isEmpty)
            #expect(!ExpectedEventText.time(of: .seconds(value), duration: value).isEmpty)
        }
        let trackings = [VASTOffset.seconds(.nan), .seconds(.infinity), .percent(-5), .percent(1e300), .seconds(-3)].map {
            VASTTracking(event: .progress($0), url: "x")
        }
        #expect(ExpectedEventsBuilder.playerEvents(of: trackings, duration: .nan).count == 11)
        var candidate = TrackingFixtures.banner
        candidate.markup = .vast(.xml("<VAST/>"))
        let linear = VASTLinear(duration: .infinity, skipOffset: .percent(.nan), trackingEvents: trackings)
        let ad = ResolvedVASTAd(inline: VASTInline(creatives: [VASTCreative(linear: linear)]), trackingEvents: trackings)
        let catalogue = Expected.catalogue(candidate, vast: ResolvedVAST(ads: [ad]))
        let progress = Progress(stage: .onDevice, playback: [0: Progress.Playback(playhead: .nan, duration: -.infinity, isPlaying: false)],
                                fractionInView: .nan)
        #expect(Expected.lines(catalogue, progress).count == catalogue.events.count)
        #expect(Expected.state(.error(.undefinedError, adIndex: .max), in: catalogue, progress) == nil)
    }
}

private final class CallCounter {
    var count = 0
}
