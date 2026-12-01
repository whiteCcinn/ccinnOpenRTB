import CoreGraphics
import RTBKit

/// What the session has on the device, as `AdExplainer` reads it. Every rule is asked where it is (placement, player,
/// companions, full-screen chrome, viewability), so the explanation cannot disagree with the device.
@MainActor
enum AdExplanationSource {
    /// The pasted texts a render was made from.
    struct Texts: Equatable {
        var response = ""
        var request = ""
    }

    static func input(_ session: AdSession, texts: Texts) -> AdExplanationInput {
        let source = session.prepared == nil ? session.parsed : session.renderInput
        return AdExplanationInput(stage: stage(session), kind: source.kind, hasRequest: source.request != nil, responseText: texts.response,
                                  requestText: texts.request, presentation: presentation(session))
    }

    private static func stage(_ session: AdSession) -> AdExplanationInput.Stage {
        let bid = session.prepared.map { explained($0, session: session) }
        return switch session.phase {
        case .idle: .idle(hasBid: session.selectedCandidate != nil)
        case let .preparing(message): .preparing(message)
        case .ready: bid.map { .shown($0) } ?? .idle(hasBid: false)
        case let .noBid(reason): .noBid(reason: reason)
        case let .needsRealMode(message): bid.map { .waitsForWinNotice($0) } ?? .failed(nil, message: message)
        case let .failed(message): .failed(bid, message: message)
        case let .lost(reason): bid.map { .lost($0, reason: reason.code) } ?? .idle(hasBid: false)
        }
    }

    private static func explained(_ prepared: PreparedAd, session: AdSession) -> ExplainedBid {
        ExplainedBid(candidate: prepared.candidate, deviceMarkup: prepared.deviceMarkup, native: prepared.native, vast: prepared.vast,
                     nativeVideo: session.nativeVideoVAST, markupFromWinNotice: prepared.markupFromWinNotice,
                     markupWasFetched: prepared.markupEntryID != nil,
                     impression: AdSession.requestImpression(for: prepared.candidate, in: session.renderInput))
    }

    // MARK: Presentation

    private static func presentation(_ session: AdSession) -> AdPresentation {
        let candidate = session.prepared?.candidate ?? session.selectedCandidate
        let input = session.prepared == nil ? session.parsed : session.renderInput
        let impression = candidate.flatMap { AdSession.requestImpression(for: $0, in: input) }
        let suggested = Placement.suggested(for: candidate?.format, size: candidate?.size, on: session.device, impression: impression)
        var presentation = AdPresentation(slot: session.placement.explainedSlot, suggestedSlot: suggested.explainedSlot, size: whole(session.adSize),
                                          device: session.device, appsInstalled: session.appsInstalled,
                                          sendsWinNotice: session.macros.exchangeSendsWinNotice, openMeasurement: session.openMeasurement,
                                          mode: session.sessionMode.explainedMode, rules: .simulator)
        presentation.allowsClickThrough = session.device.supportsClickThrough && session.device.family != .ctv && session.placement != .ctvInstream
        if let candidate, let vast = session.prepared?.vast {
            presentation.isAudio = RendererKind.isAudio(vast, format: candidate.format)
            addPlayer(of: vast, requestedSkip: impression?.videoSkip, session: session, to: &presentation)
        }
        return presentation
    }

    /// What the player would do with `vast` (`VASTPlayerModel`'s plan of it), and what it has reported since.
    private static func addPlayer(of vast: ResolvedVAST, requestedSkip: BidRequestSummary.Impression.VideoSkip?, session: AdSession,
                                  to presentation: inout AdPresentation) {
        let size = session.adSize
        let configuration = VASTPlayerConfiguration(placement: session.placement, device: session.device, playerSize: size,
                                                    audioOnly: presentation.isAudio, source: "", requestedSkip: requestedSkip)
        let showsCompanions = configuration.showsCompanions && !configuration.isCTV
        let items = VASTPodPlan.items(for: vast, source: "", canShowCompanion: { showsCompanions && CompanionPicker.resource(of: $0) != nil })
        presentation.ads = items.map { item in
            let duration = session.playback[item.adIndex]?.duration ?? item.declaredDuration
            return AdPresentation.PlayerAd(duration: duration, skipAfter: skip(of: item, duration: duration, configuration: configuration),
                                           error: error(of: item, configuration: configuration) ?? PlayerReports.error(adIndex: item.adIndex, session: session))
        }
        guard showsCompanions else { return }
        if configuration.audioOnly {
            presentation.companionBeside = items.first.flatMap { CompanionPicker.pick($0.companions, fitting: nil)?.companion }
        } else {
            presentation.endCard = items.reversed().lazy.compactMap { CompanionPicker.pickEndCard($0.companions, on: size)?.companion }.first
            presentation.companionBeside = items.first.flatMap { beside($0, placement: session.placement, in: size) }
        }
    }

    /// Seconds until the player's Skip; `nil`: it shows none.
    private static func skip(of item: VASTPodItem, duration: Double?, configuration: VASTPlayerConfiguration) -> Double? {
        var offset = item.skipOffset
        if offset == nil, let requested = configuration.requestedSkip, let duration, duration > requested.minimumDuration {
            offset = .seconds(requested.after)
        }
        guard let offset, SkipButtonState.make(skipOffset: offset, playhead: 0, duration: duration, enabled: configuration.skipEnabled) != .hidden else {
            return nil
        }
        return offset.seconds(inAdOf: duration ?? 0)
    }

    /// Why the player passes the ad over.
    private static func error(of item: VASTPodItem, configuration: VASTPlayerConfiguration) -> VASTErrorCode? {
        guard item.linear != nil else { return item.missingLinearError }
        if let code = item.companionRequirementError { return code }
        let choice = VASTMediaSelector.choose(item.mediaFiles, playerWidth: Double(configuration.playerSize.width),
                                              playerHeight: Double(configuration.playerSize.height), scale: configuration.device.scale,
                                              audioOnly: configuration.audioOnly)
        if case let .unsupported(code) = choice { return code }
        return nil
    }

    /// The companion under an inline player, or beside a full-screen one when it asks for that (`VideoPlayerLayout`).
    private static func beside(_ item: VASTPodItem, placement: Placement, in size: CGSize) -> VASTCompanion? {
        guard size.width > 0 else { return nil }
        let remaining = size.height - size.width / (16.0 / 9.0) - CompanionArrangement.spacing
        guard remaining > 0 else { return nil }
        let fitting = CGSize(width: size.width, height: remaining)
        let choice = placement.isFullScreen ? CompanionPicker.pickBeside(item.companions, fitting: fitting)
            : CompanionPicker.pick(item.companions, fitting: fitting)
        return choice?.companion
    }

    private static func whole(_ size: CGSize) -> AdSize {
        func points(_ value: CGFloat) -> Int { value.isFinite ? Int(max(0, min(value, 100_000)).rounded()) : 0 }
        return AdSize(width: points(size.width), height: points(size.height))
    }
}

/// The player's errors of a render, as the session's lifecycle has them.
@MainActor
enum PlayerReports {
    /// What a player reports for an ad it cannot play (`VASTPlayerModel`).
    private static let codes: [VASTErrorCode] = [.unexpectedLinearity, .linearError, .fileNotFound, .mediaTimeout, .noSupportedMedia,
                                                 .mediaDisplayProblem, .requiredCompanionUnavailable]
    /// Ads looked at (a longer pod's later ads are told as planned).
    static let maxAds = 16

    /// Why an ad did not play; `nil` for one that did, even when it broke off later (it made its impression).
    static func error(adIndex: Int, session: AdSession) -> VASTErrorCode? {
        guard (0..<maxAds).contains(adIndex), !session.hasFired(.video(.creativeView, adIndex: adIndex)) else { return nil }
        return codes.first { session.hasFired(.error($0, adIndex: adIndex)) }
    }
}

extension AdPresentation.Rules {
    /// The simulator's own numbers.
    @MainActor static var simulator: AdPresentation.Rules {
        let wait = NativeAdModel.renderedCap.components
        return AdPresentation.Rules(closeDelay: FullscreenChromePolicy.interstitialCloseDelay, displayReward: FullscreenChromePolicy.displayRewardDuration,
                                    endCardCloseDelay: FullscreenChromePolicy.endCardCloseDelay,
                                    displayViewable: ViewabilityTracker.requiredDuration(of: .mrc50),
                                    videoViewable: ViewabilityTracker.requiredDuration(of: .video50),
                                    inlinePlayerThreshold: VASTPlayerConfiguration.visibilityThreshold,
                                    nativeImageWait: Double(wait.seconds) + Double(wait.attoseconds) / 1e18)
    }
}

extension Placement {
    var explainedSlot: AdPresentation.Slot {
        switch self {
        case .inlineBanner: .banner
        case .inFeed: .inFeed
        case .interstitial: .interstitial
        case .rewarded: .rewarded
        case .ctvInstream: .ctv
        }
    }
}

extension SessionMode {
    var explainedMode: AdPresentation.Mode {
        switch self {
        case .offline: .offline
        case .simulated: .simulated
        case .real: .real
        }
    }
}
