import Foundation

/// How the simulator shows the ad: decided by the app's own rules (placement, player, full-screen chrome) and told here, so
/// the explanation cannot disagree with the device.
public struct AdPresentation: Sendable, Hashable {
    public enum Slot: String, Sendable, Hashable, CaseIterable {
        case banner, inFeed, interstitial, rewarded, ctv

        public var isFullScreen: Bool { self == .interstitial || self == .rewarded || self == .ctv }
    }

    public enum Mode: String, Sendable, Hashable, CaseIterable {
        case offline, simulated, real
    }

    /// One ad of the VAST, as the player plays it.
    public struct PlayerAd: Sendable, Hashable {
        /// `Duration`, seconds.
        public var duration: Double?
        /// Seconds until Skip; `nil`: it cannot be skipped.
        public var skipAfter: Double?
        /// Why the player does not play it.
        public var error: VASTErrorCode?

        public init(duration: Double? = nil, skipAfter: Double? = nil, error: VASTErrorCode? = nil) {
            self.duration = duration
            self.skipAfter = skipAfter
            self.error = error
        }
    }

    /// The simulator's own numbers (seconds, fractions).
    public struct Rules: Sendable, Hashable {
        /// A full-screen display ad's close button; a rewarded ad's, which asks first.
        public var closeDelay: Double
        /// How long a rewarded display ad stays before the reward.
        public var displayReward: Double
        public var endCardCloseDelay: Double
        public var displayViewable: Double
        public var videoViewable: Double
        /// An inline player pauses below this share in view.
        public var inlinePlayerThreshold: Double
        /// How long a Native ad waits for its main images.
        public var nativeImageWait: Double

        public init(closeDelay: Double, displayReward: Double, endCardCloseDelay: Double, displayViewable: Double, videoViewable: Double,
                    inlinePlayerThreshold: Double, nativeImageWait: Double) {
            self.closeDelay = closeDelay
            self.displayReward = displayReward
            self.endCardCloseDelay = endCardCloseDelay
            self.displayViewable = displayViewable
            self.videoViewable = videoViewable
            self.inlinePlayerThreshold = inlinePlayerThreshold
            self.nativeImageWait = nativeImageWait
        }
    }

    /// Where the ad is shown, and where the bid (with its request) suggests.
    public var slot: Slot
    public var suggestedSlot: Slot
    /// The size it is drawn at, points.
    public var size: AdSize
    public var device: DeviceProfile
    /// The player treats the VAST as audio.
    public var isAudio: Bool
    /// The VAST's ads, in play order.
    public var ads: [PlayerAd]
    /// The companion shown after the video, and the one beside it (an audio ad's artwork).
    public var endCard: VASTCompanion?
    public var companionBeside: VASTCompanion?
    public var allowsClickThrough: Bool
    public var appsInstalled: Bool
    /// The exchange's win notice is on (the Macros panel).
    public var sendsWinNotice: Bool
    public var openMeasurement: Bool
    public var mode: Mode
    public var rules: Rules

    public init(slot: Slot, suggestedSlot: Slot, size: AdSize, device: DeviceProfile, isAudio: Bool = false, ads: [PlayerAd] = [],
                endCard: VASTCompanion? = nil, companionBeside: VASTCompanion? = nil, allowsClickThrough: Bool = true, appsInstalled: Bool = true,
                sendsWinNotice: Bool = true, openMeasurement: Bool = true, mode: Mode = .simulated, rules: Rules) {
        self.slot = slot
        self.suggestedSlot = suggestedSlot
        self.size = size
        self.device = device
        self.isAudio = isAudio
        self.ads = ads
        self.endCard = endCard
        self.companionBeside = companionBeside
        self.allowsClickThrough = allowsClickThrough
        self.appsInstalled = appsInstalled
        self.sendsWinNotice = sendsWinNotice
        self.openMeasurement = openMeasurement
        self.mode = mode
        self.rules = rules
    }
}

/// A bid as it was prepared for the device.
public struct ExplainedBid: Sendable, Hashable {
    public var candidate: AdCandidate
    /// The markup as the device receives it, when the exchange changed it.
    public var deviceMarkup: AdMarkup?
    public var native: NativeAd?
    public var vast: ResolvedVAST?
    /// The VAST of a Native ad's video asset.
    public var nativeVideo: ResolvedVAST?
    /// The win notice delivered the markup.
    public var markupFromWinNotice: Bool
    /// `display.curl` or the win notice delivered it: the bid itself carries none.
    public var markupWasFetched: Bool
    /// The impression of the pasted request the bid answers.
    public var impression: BidRequestSummary.Impression?

    public init(candidate: AdCandidate, deviceMarkup: AdMarkup? = nil, native: NativeAd? = nil, vast: ResolvedVAST? = nil,
                nativeVideo: ResolvedVAST? = nil, markupFromWinNotice: Bool = false, markupWasFetched: Bool = false,
                impression: BidRequestSummary.Impression? = nil) {
        self.candidate = candidate
        self.deviceMarkup = deviceMarkup
        self.native = native
        self.vast = vast
        self.nativeVideo = nativeVideo
        self.markupFromWinNotice = markupFromWinNotice
        self.markupWasFetched = markupWasFetched
        self.impression = impression
    }
}

/// What there is to explain.
public struct AdExplanationInput: Sendable, Hashable {
    public enum Stage: Sendable, Hashable {
        /// Nothing rendered; a bid is selected or not.
        case idle(hasBid: Bool)
        case preparing(String)
        case shown(ExplainedBid)
        case noBid(reason: Int?)
        /// The markup is the win notice's answer, which Simulated mode does not ask for.
        case waitsForWinNotice(ExplainedBid)
        /// It could not be rendered, and why.
        case failed(ExplainedBid?, message: String)
        case lost(ExplainedBid, reason: Int)
    }

    public var stage: Stage
    public var kind: InputKind
    /// A bid request was pasted and read.
    public var hasRequest: Bool
    /// The pasted texts, to quote from.
    public var responseText: String
    public var requestText: String
    public var presentation: AdPresentation

    public init(stage: Stage, kind: InputKind, hasRequest: Bool, responseText: String = "", requestText: String = "", presentation: AdPresentation) {
        self.stage = stage
        self.kind = kind
        self.hasRequest = hasRequest
        self.responseText = responseText
        self.requestText = requestText
        self.presentation = presentation
    }
}
