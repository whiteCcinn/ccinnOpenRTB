import Foundation

/// Which lifecycle events an ad can produce on this device and placement, what the tracking plan says each would send, and
/// where each stands given what happened so far (`state(of:in:)`). Pure: the same ad, surface, plan and progress give the
/// same answer.
///
/// An event that has not fired is never a failure here: it is not due yet (and when it is), cannot happen (and why), or is
/// held back by something the user can see (and what).
public enum ExpectedEvents {
    /// The ad on the device.
    public struct Ad: Sendable {
        public var candidate: AdCandidate
        public var native: NativeAd?
        /// The bid's resolved VAST, or a Native video asset's.
        public var vast: ResolvedVAST?
        public var surface: Surface
        /// The simulator sends the win notice on the exchange's behalf (`TrackingPlan.Options.exchangeSendsWinNotice`).
        public var exchangeSendsWinNotice: Bool

        public init(candidate: AdCandidate, native: NativeAd? = nil, vast: ResolvedVAST? = nil, surface: Surface = Surface(),
                    exchangeSendsWinNotice: Bool = true) {
            self.candidate = candidate
            self.native = native
            self.vast = vast
            self.surface = surface
            self.exchangeSendsWinNotice = exchangeSendsWinNotice
        }
    }

    /// What the device and placement let the ad do.
    public struct Surface: Sendable, Hashable {
        /// Click-throughs open (not on CTV).
        public var opensClickThroughs: Bool
        /// The player offers its Skip control (a rewarded ad is watched to the end).
        public var allowsSkip: Bool
        /// The request's skip (`video.skip`), for a video without its own `skipoffset`.
        public var requestedSkip: BidRequestSummary.Impression.VideoSkip?
        /// The ad can be closed while it plays (CTV's Back; a phone's player closes after the end).
        public var closesWhilePlaying: Bool
        /// The ad can be closed while it plays, giving its reward up.
        public var closesBeforeReward: Bool
        public var showsCompanions: Bool
        /// The player runs `omid` verification scripts: theirs report `verificationNotExecuted` only when they fail to load.
        public var runsOpenMeasurement: Bool
        /// What the player draws over or beside each VAST ad, by pod index.
        public var overlays: [Int: Overlays]

        public init(opensClickThroughs: Bool = true, allowsSkip: Bool = true, requestedSkip: BidRequestSummary.Impression.VideoSkip? = nil,
                    closesWhilePlaying: Bool = false, closesBeforeReward: Bool = false, showsCompanions: Bool = true,
                    runsOpenMeasurement: Bool = false, overlays: [Int: Overlays] = [:]) {
            self.opensClickThroughs = opensClickThroughs
            self.allowsSkip = allowsSkip
            self.requestedSkip = requestedSkip
            self.closesWhilePlaying = closesWhilePlaying
            self.closesBeforeReward = closesBeforeReward
            self.showsCompanions = showsCompanions
            self.runsOpenMeasurement = runsOpenMeasurement
            self.overlays = overlays
        }
    }

    public struct Overlays: Sendable, Hashable {
        /// The industry icons the player draws (`iconIndex`).
        public var icons: Set<Int>
        /// The companions that are certain to show (the end card, one beside the video, an audio ad's artwork).
        public var companions: Set<Int>

        public init(icons: Set<Int> = [], companions: Set<Int> = []) {
            self.icons = icons
            self.companions = companions
        }
    }

    /// The events of one ad, in the order they happen.
    public struct Catalogue: Sendable, Hashable {
        public var events: [ExpectedEvent]
        /// How many more the ad has: an ad with more trackers than anyone reads is listed up to `Limits`.
        public var omitted: Int
        /// The ads of the pod (0: no VAST).
        public var adCount: Int

        public init(events: [ExpectedEvent] = [], omitted: Int = 0, adCount: Int = 0) {
            self.events = events
            self.omitted = omitted
            self.adCount = adCount
        }
    }

    enum Limits {
        static let events = 600
        static let ads = 20
        static let eventsPerAd = 80
        static let requestsPerEvent = 20
        static let nativeAssets = 50
        static let overlaysPerAd = 20
        /// Tracker entries the plan may visit: every planned event reads its ad's whole tracker list.
        static let plannedTrackers = 2_000_000
    }

    /// - Parameter plan: what the tracking plan sends for an event (`TrackingPlan.requests`).
    public static func catalogue(_ ad: Ad, plan: @escaping (AdLifecycleEvent) -> [TrackerRequest]) -> Catalogue {
        var builder = ExpectedEventsBuilder(ad: ad, plan: plan)
        builder.addAuction()
        switch ad.candidate.markup {
        case .html: builder.addHTML()
        case .image: builder.addImage()
        case .native: builder.addNative()
        case .vast: builder.addVAST(isBidVAST: true)
        case .none: builder.addUndelivered()
        }
        builder.addLoss()
        return builder.catalogue
    }
}

/// An event the ad can produce.
public struct ExpectedEvent: Sendable, Hashable, Identifiable {
    public enum Subject: Sendable, Hashable {
        case lifecycle(AdLifecycleEvent)
        /// Trackers of an event no player reports (an exchange's own event type), named as in the markup.
        case unreported(String)
    }

    public enum Trigger: Sendable, Hashable {
        /// Happens by itself as the ad is shown.
        case automatic
        /// Needs the user.
        case user
        /// Only in some plays (something fails, or ends early).
        case conditional
    }

    /// When it happens.
    public enum Moment: Sendable, Hashable {
        case win
        case rendered(String)
        /// `percent` of the ad in view for `seconds` (of playback, for pod ad `adIndex`).
        case inView(percent: Int, seconds: Int, adIndex: Int?)
        case mediaReady
        case firstFrame
        case playhead(VASTOffset)
        case adEnd
        /// Shown with its ad: what it waits for.
        case shown(String)
        case action(String)
        case onlyIf(String)
        case never(String)
    }

    /// A request the event would send, as written in the markup.
    public struct Request: Sendable, Hashable {
        public var category: TrackerCategory
        public var template: String
        public var source: String
        public var isScript: Bool
        public var unknownMacros: [String]

        public init(category: TrackerCategory, template: String, source: String, isScript: Bool = false, unknownMacros: [String] = []) {
            self.category = category
            self.template = template
            self.source = source
            self.isScript = isScript
            self.unknownMacros = unknownMacros
        }

        init(_ request: TrackerRequest) {
            self.init(category: request.category, template: request.template, source: request.source, isScript: request.isScript,
                      unknownMacros: request.unknownMacros)
        }
    }

    public var subject: Subject
    public var trigger: Trigger
    public var moment: Moment
    /// The first requests it would send (`ExpectedEvents.Limits`), of `requestCount`.
    public var requests: [Request]
    public var requestCount: Int
    /// The declared duration of its VAST ad, in seconds.
    public var duration: Double?
    /// Events that send the same (a tap on a Native asset without a link of its own is a click on the ad).
    public var aliases: [AdLifecycleEvent]

    public init(subject: Subject, trigger: Trigger, moment: Moment, requests: [Request] = [], requestCount: Int? = nil, duration: Double? = nil,
                aliases: [AdLifecycleEvent] = []) {
        self.subject = subject
        self.trigger = trigger
        self.moment = moment
        self.requests = requests
        self.requestCount = requestCount ?? requests.count
        self.duration = duration
        self.aliases = aliases
    }

    public var id: Subject { subject }

    public var event: AdLifecycleEvent? {
        if case let .lifecycle(event) = subject { return event }
        return nil
    }
}

extension AdLifecycleEvent {
    /// The VAST pod ad the event is about; `nil` for an event of the whole ad.
    public var vastAdIndex: Int? {
        switch self {
        case let .video(_, adIndex), let .videoViewability(_, adIndex), let .videoClick(adIndex), let .companionView(adIndex, _),
             let .companionClick(adIndex, _), let .iconView(adIndex, _), let .iconClick(adIndex, _), let .verificationNotExecuted(adIndex, _, _):
            adIndex
        case let .error(_, adIndex):
            adIndex
        case .won, .rendered, .viewable, .click, .closed, .loss:
            nil
        }
    }
}
