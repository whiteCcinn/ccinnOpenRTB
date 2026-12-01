import CcinnOpenRTBKit
import RTBKit
import SwiftUI

// Contract between the simulator shell (owner: app-shell) and the ad renderers (owner: app-renderers).

/// Where the ad appears in the simulated app.
enum Placement: String, CaseIterable, Identifiable, Sendable {
    case inlineBanner = "Inline banner"
    case inFeed = "In-feed"
    case interstitial = "Interstitial"
    case rewarded = "Rewarded"
    case ctvInstream = "CTV instream"

    var id: String { rawValue }

    /// The bundle id of the simulator's own host app for this placement (the news app, the feed app, the TV home), the
    /// publisher app a creative sees when no bid request names one.
    var simulatedAppBundle: String {
        switch self {
        case .inlineBanner, .interstitial, .rewarded: "com.example.ccinn.dailybrief"
        case .inFeed: "com.example.ccinn.pulse"
        case .ctvInstream: "com.example.ccinn.tvhome"
        }
    }
}

/// Everything a renderer needs to draw one bid.
struct RenderRequest: Equatable {
    var candidate: AdCandidate
    var native: NativeAd?
    /// Resolved before rendering (wrapper chain followed); `nil` for non-VAST markup.
    var vast: ResolvedVAST?
    var device: DeviceProfile
    var placement: Placement
    var landscape: Bool
    /// Dual-screen: the ad spans both screens.
    var spanned: Bool
    /// Foldable: the cover screen is used.
    var folded: Bool
    /// The ad's area in points inside the device screen.
    var adSize: CGSize
    /// 0…1 visible fraction from the simulator's viewability control (0 while another screen covers the app).
    var visibleFraction: Double
    /// A click-through opened another app, a store or the in-app browser over the publisher app: players pause.
    var covered = false
    /// Incremented by the shell to restart playback / reload the creative.
    var generation: Int
    /// The monitor entry of the request that delivered the markup (the nurl / purl win notice, or AdCOM `display.curl`);
    /// `nil` for inline `adm`. The parent of the requests the creative makes itself (decisions.md, "Network relationships").
    var markupRequestID: UUID? = nil
    /// The publisher's app (the pasted request's `app.bundle`); `nil`: the simulated host app (`Placement.simulatedAppBundle`).
    var publisherAppBundle: String? = nil
    /// Where the ad is on the screen in use, in points (`adSize` at its place); `nil`: not on a simulated screen.
    var adFrame: CGRect? = nil
    /// How often the user shook the device.
    var shakes = 0
    /// The player lets the user skip the video (the request's `video.skip`), for a VAST without its own `skipoffset`.
    var videoSkip: BidRequestSummary.Impression.VideoSkip? = nil
    /// Which replay of the auction this render is (0: its first play); shown in every network source (`AuctionReplays`).
    var replay: Int = 0
}

/// What the renderer is playing (VAST pod ad `adIndex`, or a Native video asset with `adIndex` 0). Reported about 4 Hz
/// and on every play / pause / seek / end; the shell's viewability timers run on it.
struct PlaybackStatus: Equatable, Sendable {
    var adIndex: Int
    /// Seconds.
    var playhead: Double
    /// Seconds; `nil` until known.
    var duration: Double?
    var isPlaying: Bool
    var isMuted: Bool
    /// The media file the player chose for this ad, as written in the VAST (the host's `[ASSETURI]`).
    var assetURI: String? = nil
}

/// One line of the renderer console (MRAID bridge, VAST player, Native, HTML).
struct RendererLogEntry: Equatable, Sendable {
    enum Level: String, Sendable { case info, warning, error }

    var date: Date
    /// "MRAID", "VAST", "Native", "HTML".
    var origin: String
    var level: Level
    var message: String
}

/// A JavaScript tracker the host recorded in Real mode for the renderer to run (Native `jstracker`, `eventtrackers` /
/// AdCOM events with method 2). The renderer runs each one exactly once (identity: `entryID`) in a hidden, non-persistent
/// web view: `<script src>` when `request.url` is http(s), otherwise as markup. It then calls
/// `monitor.finishRendererLoad(entryID, …)`. In Simulated mode the host records script trackers and never lists them here.
struct ScriptTracker: Identifiable, Equatable, Sendable {
    var entryID: UUID
    var request: TrackerRequest
    var id: UUID { entryID }
}

/// Implemented by the shell's session; renderers report everything through it.
/// Members with default implementations are protocol REQUIREMENTS, so the session's implementations are dynamically
/// dispatched through `any AdRenderingHost`.
@MainActor
protocol AdRenderingHost: AnyObject {
    var monitor: NetworkMonitor { get }
    var device: DeviceProfile { get }
    /// A lifecycle event (impression, viewable, video events, click, close, error); the host fires the tracking plan.
    func report(_ event: AdLifecycleEvent)
    /// The creative or player wants to open `url` (click-through); the host records it (and opens it only if allowed).
    func navigate(to url: String, trigger: String, source: String)
    /// A VAST companion's own document (HTML / iframe / script) opened `url`: the URL is in ad `vastAdIndex`'s inline
    /// document, so the host parents the navigation to the hop that delivered it. The index is untrusted.
    func navigate(to url: String, trigger: String, source: String, vastAdIndex: Int)
    /// A content fetch through the monitor (images, media, dcourl), recorded as `content`.
    func fetchContent(_ url: String, trigger: String, source: String) async throws -> Data
    /// Playback state for viewability (VAST and Native video).
    func playbackChanged(_ status: PlaybackStatus)
    /// The renderer console.
    func rendererLog(_ entry: RendererLogEntry)
    /// Resolves a VAST tag for a Native video asset. The session overrides this with its monitor-backed fetcher and
    /// remembers the result, so `.video(e, adIndex:)` from that player maps to it.
    func resolveVAST(_ source: VASTSource) async -> ResolvedVAST
    /// Real-mode script trackers waiting to be run, oldest first (observable on the session).
    var scriptTrackers: [ScriptTracker] { get }
    /// Takes charge of an injector running this render's script trackers: the session tears it down in the same turn
    /// as Real mode ends (or a new render or reset starts), not when a view next updates.
    func adopt(_ injector: ScriptTrackerInjector)
    /// Takes charge of a creative whose page may use the network: the session ends that in the same turn as Real mode ends,
    /// not when a view next updates.
    func adopt(_ creative: CreativeWebController)
    /// The render's Open Measurement side while Open Measurement is on: an HTML creative attaches its web view (the OM
    /// service is injected into it) and reports what its scripts register. `nil`: off, or not this render any more.
    var openMeasurement: OpenMeasurementHub? { get }
    /// MRAID `forceOrientation`: the app turns for the ad; `nil`: as the user holds the device.
    func forceOrientation(_ orientation: ForcedOrientation?)
}

extension AdRenderingHost {
    func adopt(_ creative: CreativeWebController) {}
}

extension AdRenderingHost {
    var scriptTrackers: [ScriptTracker] { [] }

    var openMeasurement: OpenMeasurementHub? { nil }

    func forceOrientation(_ orientation: ForcedOrientation?) {}

    func adopt(_ injector: ScriptTrackerInjector) {}

    func navigate(to url: String, trigger: String, source: String, vastAdIndex: Int) {
        navigate(to: url, trigger: trigger, source: source)
    }

    func playbackChanged(_ status: PlaybackStatus) {}

    func rendererLog(_ entry: RendererLogEntry) {}

    func resolveVAST(_ source: VASTSource) async -> ResolvedVAST {
        await VASTResolver(fetcher: MonitorVASTFetcher(monitor: monitor, userAgent: device.userAgent, resolving: source)).resolve(source)
    }
}

/// The renderer entry point: picks HTML / image / Native / VAST by markup. Owner: app-renderers.
struct AdView: View {
    let request: RenderRequest
    let host: any AdRenderingHost

    var body: some View {
        RendererRoot(request: request, host: host)
    }
}
