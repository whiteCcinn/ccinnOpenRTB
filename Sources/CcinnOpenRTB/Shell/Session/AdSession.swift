import CcinnOpenRTBKit
import CoreGraphics
import Foundation
import Observation
import RTBKit

/// One main window's simulator session (design D7, D9, D10): the pasted input, the selected bid, the simulated device
/// and placement, the render lifecycle and its trackers, viewability timers and the tracking mode. Renderers report
/// through `AdRenderingHost`.
///
/// Invariants (adversarially tested in `AdSessionTests`):
/// - Every session starts in Simulated mode; Real mode is only entered through `confirmRealMode(_:)` with the
///   confirmation that listed the tracker hosts.
/// - Each fire-once event fires at most once per render (`LifecycleGate`); win and loss exclude each other.
/// - `render()`, `reset()` and `lose(reason:)` start a new generation: work and timers of the previous one never record.
/// - The shell never synthesises `.rendered` for VAST: the player reports it at the first frame of ad 0.
/// - Renderers talk to `rendererHost`, a per-generation proxy: a renderer of an earlier render can never report into a
///   later one.
/// - A different device or placement is a different impression: Simulated mode renders again, Real mode removes the ad
///   (nothing is sent without an explicit Render).
@MainActor
@Observable
final class AdSession: AdRenderingHost {
    static let consoleCapacity = 1_000
    static let defaultParseDebounce: Duration = .milliseconds(250)

    // MARK: Dependencies

    let monitor: NetworkMonitor
    /// The public listing of the app whose store page is on the device.
    let storeListings: StoreListingLoader
    @ObservationIgnored let services: AdKitServices
    @ObservationIgnored private let clock: any SessionClock
    @ObservationIgnored private let browser: any BrowserOpening
    @ObservationIgnored private let opensClickThroughs: @MainActor () -> Bool
    @ObservationIgnored var parseDebounce: Duration

    // MARK: Input

    /// The response (or bare markup / VAST URL) panel.
    var responseText = "" { didSet { inputChoices = InputChoices(); inputChanged() } }
    /// The optional bid request panel.
    var requestText = "" { didSet { inputChoices.readings = [:]; inputChanged() } }
    /// What the user chose about this input (what to read in it, as what); reset with it.
    private(set) var inputChoices = InputChoices()
    private(set) var parsed = ParsedInput(kind: .empty)
    private(set) var isParsing = false
    var selectedCandidateID: String? {
        didSet { if oldValue != selectedCandidateID { candidateSelectionChanged() } }
    }

    /// Native ad / VAST document of the selected bid, parsed for the inspector and the Real-mode host list.
    private(set) var inspectedNative: NativeAd?
    private(set) var inspectedVAST: VASTDocument?

    // MARK: Device and placement

    var device: DeviceProfile = DeviceCatalog.defaultDevice { didSet { if oldValue != device { deviceChanged() } } }
    var landscape = false { didSet { geometryChanged() } }
    /// Foldables: use the cover screen.
    var folded = false { didSet { geometryChanged() } }
    /// Dual-screen: the app (and the ad) spans both screens.
    var spanned = false { didSet { geometryChanged() } }
    var placement: Placement = .inlineBanner {
        willSet { placementWillChange(to: newValue) }
        didSet { placementChanged(from: oldValue) }
    }
    var bannerPosition: BannerPosition = .bottom
    var zoom: ZoomSetting = .fit
    /// The magnification the canvas applies (Fit resolves to a number); the zoom commands step from it.
    var canvasMagnification = 1.0
    /// The viewability slider for every placement except in-feed (where the feed's scroll position decides).
    var visibility: Double = 1 { didSet { visibilityInputsChanged() } }
    /// Whether the apps deep links name are installed on the device (the Device menu); when not, a deep link opens the bid's
    /// fallback, if any.
    var appsInstalled = true
    /// Open Measurement (the OM SDK simulation): verification scripts run in Real mode, every render has OM sessions,
    /// `[OMIDPARTNER]` / `[APIFRAMEWORKS]` say so. Changing it re-renders in Simulated mode and resets in Real mode.
    var openMeasurement = true { didSet { if oldValue != openMeasurement { openMeasurementChanged() } } }
    /// What a click-through opened on the device, covering the publisher app until `returnToApp()`.
    private(set) var foreground: DeviceForeground? {
        didSet {
            guard oldValue != foreground else { return }
            // The page a click landed on goes with its screen.
            if let landing, landing.foregroundID != foreground?.id { endLanding() }
            storeListings.deviceShows(foreground, on: device)
            visibilityInputsChanged()
        }
    }
    private(set) var shakes = 0
    /// How the user held the device before the ad turned the app.
    @ObservationIgnored private var orientationBeforeAd: Bool?
    /// The home screen, the lock screen or a call over everything, until `endInterruption()`.
    private(set) var interruption: DeviceInterruption? { didSet { if oldValue != interruption { visibilityInputsChanged() } } }
    /// A click-through that opened nothing: the device says why.
    private(set) var clickThroughNotice: ClickThroughNotice?
    /// The click-through whose redirects the in-app browser follows now (Real mode, or confirmed in Simulated mode).
    @ObservationIgnored private var followed: FollowedClick?
    /// The page a click ended on, running: it may redirect itself.
    @ObservationIgnored private var pageRun: PageRun?
    /// The click on the device's screen that Simulated mode may follow, when the user confirms it.
    private var followable: FollowableClick?
    /// The page a click landed on, live in the in-app browser.
    private(set) var landing: LandingPageBrowser?
    /// The click it belongs to, as it goes on.
    @ObservationIgnored private var landingClick: FollowedClick?
    /// How often it went elsewhere by itself.
    @ObservationIgnored private var landingSelfRedirects = 0
    /// A page a confirmed click landed on in Simulated mode: shown when the user says so.
    private var landingOffer: LandingOffer?
    /// The question "Show the page…" asks.
    private(set) var landingConfirmation: LandingConfirmation?
    /// "Follow redirects…" was asked for: nothing is sent until it is confirmed.
    private(set) var followConfirmation: FollowConfirmation?
    /// The in-feed app's scroll position in points.
    var feedOffset: CGFloat = 0 { didSet { visibilityInputsChanged() } }

    // MARK: Macros and mode

    var macros = MacroSettings()
    /// Set while the Real-mode confirmation sheet is shown.
    private(set) var realModeConfirmation: RealModeConfirmation?

    // MARK: Render state

    private(set) var phase: RenderPhase = .idle { didSet { timelinePhaseChanged() } }
    private(set) var prepared: PreparedAd?
    /// The bid being rendered, as it was selected.
    @ObservationIgnored private var rendering: AdCandidate?
    /// The full-screen ad was closed: the publisher app is back on the device, until the next render.
    private(set) var isDismissed = false { didSet { if oldValue != isDismissed { visibilityInputsChanged() } } }
    /// A display ad loaded out of view: its impression fires when the first of it is in view.
    private(set) var impressionAwaitsView = false
    /// Incremented by every render, reset and loss; renderers restart on change.
    private(set) var generation = 0
    /// Which replay of its auction the current play is (0: the first play, or nothing played); see `AuctionReplays`.
    private(set) var replay = 0
    @ObservationIgnored private var replays = AuctionReplays()
    /// The monitor's last entry when the current render started: later ones are this render's.
    @ObservationIgnored private var renderStartEntryID: UUID?
    /// The auction of the current play (its `AuctionReplays` key).
    @ObservationIgnored private var playedAuction: String?
    /// Issues found while rendering (VAST resolution), appended to the input's issues.
    private(set) var renderIssues: [ValidationIssue] = []
    /// What happened, play by play (the Log tab).
    let timeline: SessionTimeline
    var lifecycleLog: [LifecycleLogEntry] { timeline.entries }
    private(set) var console: [ConsoleLine] = []
    /// Latest playback state per pod ad (`[ADPLAYHEAD]`, manual controls).
    private(set) var playback: [Int: PlaybackStatus] = [:]
    /// The pod ad playing most recently.
    private(set) var currentAdIndex = 0
    /// Real-mode script trackers (Native `jstracker`, `eventtrackers` / AdCOM events with method 2) for the renderer to run
    /// once each and report with `monitor.finishRendererLoad` (host requirement). Simulated mode records them and never
    /// lists them; a new render starts an empty list.
    private(set) var scriptTrackers: [ScriptTracker] = []
    /// The creatives whose pages may use the network (Real mode; weak).
    @ObservationIgnored private let networkedCreatives = NSHashTable<CreativeWebController>.weakObjects()
    /// The injectors running this render's script trackers (weak): torn down with the list, in the same turn — never left
    /// to a view's next update, which a hidden or busy window delays (`endScriptTrackers`).
    @ObservationIgnored private var trackerInjectors = NSHashTable<ScriptTrackerInjector>.weakObjects()
    /// The Native video asset's VAST, resolved through `resolveVAST(_:)`.
    private(set) var nativeVideoVAST: ResolvedVAST?
    /// What renderers of the current generation report through (see `RendererHostProxy`).
    private(set) var rendererHost: RendererHostProxy

    /// Observed: the Fire menu and the timer chips disable what already fired.
    private var gate = LifecycleGate()
    @ObservationIgnored private var viewability = ViewabilityController(kind: .none)
    @ObservationIgnored private var lastReportedFraction: Double?
    /// The input as it was when the current render started (auction id, request) — edits do not change its macros.
    @ObservationIgnored private(set) var renderInput = ParsedInput(kind: .empty)
    /// The request texts of the plays so far.
    @ObservationIgnored private var playedRequests = PlayedRequests()
    /// The request text `parsed` was made from.
    @ObservationIgnored private var parsedRequest = ""
    /// Every request whose identifiers may be in what this session recorded: those of its plays, and the one in the editor.
    var requestTexts: [String] {
        var played = playedRequests
        played.add(requestText)
        return played.texts
    }
    /// The texts of the current generation's input, as its first explanation took them (`AdExplanationModel`).
    @ObservationIgnored var explainedTexts: (generation: Int, texts: AdExplanationSource.Texts)?
    @ObservationIgnored private var inputRevision = 0
    @ObservationIgnored private var parseTask: Task<Void, Never>?
    @ObservationIgnored private var inspectionTask: Task<Void, Never>?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var viewabilityTimer: Task<Void, Never>?
    @ObservationIgnored private var transactionID = UUID().uuidString
    /// The current render's Open Measurement side (`nil` while off or without an ad).
    @ObservationIgnored private(set) var openMeasurementHub: OpenMeasurementHub?
    /// Makes the runner of a render's verification scripts (tests use a fake).
    @ObservationIgnored private let makeOMRunner: @MainActor (any AdRenderingHost) -> any OMScriptRunning
    /// Makes the runner of a page a click ended on (tests use a fake).
    @ObservationIgnored private let makePageRunner: @MainActor () -> any PageRedirectRunning
    /// The Native video VAST resolution of the current generation, shared by every caller asking for the same source.
    @ObservationIgnored private var nativeVideoResolution: (source: VASTSource, task: Task<ResolvedVAST, Never>)?
    /// A Native video tag resolved for the Real-mode confirmation (content, allowed in Simulated mode), so the sheet can
    /// list its trackers before the ad plays.
    @ObservationIgnored private var reviewedNativeVideo: (candidateID: String, revision: Int, source: VASTSource, resolved: ResolvedVAST?)?
    @ObservationIgnored private var consoleSequence = 0
    /// Set while a device change adjusts the placement (one context change, not two).
    @ObservationIgnored private var isAdjustingContext = false
    /// The placement suggested for the bid selected last (see `candidateSelectionChanged`).
    @ObservationIgnored private var lastSuggestedPlacement: Placement?

    init(services: AdKitServices = .live, monitor: NetworkMonitor? = nil, clock: any SessionClock = SystemSessionClock(),
         browser: (any BrowserOpening)? = nil, opensClickThroughs: (@MainActor () -> Bool)? = nil,
         parseDebounce: Duration = AdSession.defaultParseDebounce,
         makeOMRunner: (@MainActor (any AdRenderingHost) -> any OMScriptRunning)? = nil,
         makePageRunner: (@MainActor () -> any PageRedirectRunning)? = nil) {
        self.services = services
        let monitor = monitor ?? NetworkMonitor()
        self.monitor = monitor
        storeListings = StoreListingLoader(monitor: monitor)
        rendererHost = RendererHostProxy(generation: 0, monitor: monitor, device: DeviceCatalog.defaultDevice)
        self.clock = clock
        timeline = SessionTimeline(clock: clock)
        self.browser = browser ?? WorkspaceBrowser()
        self.opensClickThroughs = opensClickThroughs ?? { NetworkPreferences.opensClickThroughs(in: .standard) }
        self.parseDebounce = parseDebounce
        self.makeOMRunner = makeOMRunner ?? { OMScriptRunner(host: $0) }
        self.makePageRunner = makePageRunner ?? { PageRedirectRunner() }
        monitor.mode = .simulated
        rendererHost.session = self
    }

    // MARK: Derived

    var selectedCandidate: AdCandidate? {
        guard let selectedCandidateID else { return nil }
        return parsed.candidates.first { $0.id == selectedCandidateID }.map(inputChoices.applied(to:))
    }

    /// Input issues plus the ones found while rendering, most severe first.
    var issues: [ValidationIssue] {
        (parsed.issues + renderIssues).enumerated()
            .sorted { $0.element.severity != $1.element.severity ? $0.element.severity > $1.element.severity : $0.offset < $1.offset }
            .map(\.element)
    }

    var layout: ScreenLayout { ScreenLayout(device: device, landscape: landscape, folded: folded, spanned: spanned) }

    /// The candidate the simulator sizes the ad slot for: the rendered one, else the selection.
    var slotCandidate: AdCandidate? { prepared?.candidate ?? selectedCandidate }

    var adSize: CGSize {
        let candidate = slotCandidate
        return AdSizing.adSize(bidSize: candidate?.size, format: candidate?.format ?? .banner, placement: placement, layout: layout)
    }

    var feedGeometry: FeedGeometry {
        FeedGeometry(layout: layout, adSize: adSize, captioned: slotCandidate?.format != .native)
    }

    /// 0…1 of the ad in view: the feed's scroll position for in-feed, else the viewability slider.
    var visibleFraction: Double {
        placement == .inFeed ? feedGeometry.visibleFraction(offset: feedOffset) : min(1, max(0, visibility))
    }

    /// What the ad's viewability and its renderers see: nothing while another app, a store or the in-app browser covers
    /// the publisher app (`foreground`, `interruption`) or once the ad was closed, else `visibleFraction`.
    var exposedFraction: Double { foreground == nil && interruption == nil && !isDismissed ? visibleFraction : 0 }

    /// Back from what a click-through opened (iOS's "◀ App", Android's Back): the publisher app and the ad again.
    func returnToApp() {
        stopFollowing(reason: "the browser was closed")
        foreground = nil
    }

    /// An ad's MRAID `forceOrientation`: the app turns for it, and back with the ad.
    func forceOrientation(_ forced: ForcedOrientation?) {
        guard device.family != .ctv, !isDismissed else { return }
        guard let forced else { return releaseOrientation() }
        if orientationBeforeAd == nil { orientationBeforeAd = landscape }
        guard landscape != (forced == .landscape) else { return }
        landscape = forced == .landscape
        log("the ad turned the app to \(forced.rawValue)", origin: "device", outcome: .note)
    }

    private func releaseOrientation() {
        guard let before = orientationBeforeAd else { return }
        orientationBeforeAd = nil
        if landscape != before { landscape = before }
    }

    /// The user shakes the device (an HTML creative's `devicemotion`).
    func shake() {
        guard device.family != .ctv, phase == .ready, foreground == nil, interruption == nil, !isDismissed else { return }
        shakes &+= 1
        log("the user shook the device", origin: "device", outcome: .note)
    }

    /// The user leaves the app without a click, or a call takes the screen.
    func interrupt(_ interruption: DeviceInterruption) {
        guard device.family != .ctv, self.interruption != interruption else { return }
        self.interruption = interruption
        log(interruption.name + " covers the app", origin: "device", outcome: .note)
    }

    /// Back in the app (or in what a click opened over it).
    func endInterruption() {
        guard let interruption else { return }
        self.interruption = nil
        log("back from " + interruption.name, origin: "device", outcome: .note)
    }

    func dismissClickThroughNotice() {
        clickThroughNotice = nil
    }

    /// A new generation (Render, Reset, Lose — and the render or reset another device or placement starts): the device is
    /// back in the publisher app. A jump only exists while an ad is ready, so this is the one place that ends it.
    private func closeJump() {
        // First: what follows brings the app back into view, and the play's held impression ends with the play.
        impressionAwaitsView = false
        stopFollowing(reason: Self.playEndedCancellation)
        foreground = nil
        interruption = nil
        clickThroughNotice = nil
        isDismissed = false
        releaseOrientation()
    }

    /// The slider: sets the in-feed scroll position or the visibility directly.
    func setVisibleFraction(_ fraction: Double) {
        if placement == .inFeed {
            feedOffset = feedGeometry.offset(forVisibleFraction: fraction)
        } else {
            visibility = fraction.isFinite ? min(1, max(0, fraction)) : 1
        }
    }

    /// Scrolls the mock feed by `delta` points (positive: content moves down, towards the top of the feed).
    func scrollFeed(by delta: CGFloat) {
        guard placement == .inFeed, delta.isFinite else { return }
        feedOffset = feedGeometry.clamped(feedOffset - delta)
    }

    /// What the renderer draws; `nil` unless an ad is on the device.
    var renderRequest: RenderRequest? {
        guard phase == .ready, !isDismissed, let prepared else { return nil }
        var candidate = prepared.candidate
        if let deviceMarkup = prepared.deviceMarkup { candidate.markup = deviceMarkup }
        return RenderRequest(candidate: candidate, native: prepared.native, vast: prepared.vast, device: device, placement: placement,
                             landscape: landscape, spanned: spanned, folded: folded, adSize: adSize, visibleFraction: exposedFraction,
                             covered: foreground != nil || interruption != nil, generation: generation, markupRequestID: prepared.markupEntryID,
                             publisherAppBundle: renderInput.request?.appBundle, adFrame: OMGeometryReader.adFrame(omGeometryInputs), shakes: shakes,
                             videoSkip: Self.requestImpression(for: candidate, in: renderInput)?.videoSkip, replay: replay)
    }

    /// The selected bid differs from the one on the device (the response was edited or another bid picked).
    var renderIsStale: Bool {
        guard let prepared, phase == .ready else { return false }
        guard let selected = selectedCandidate else { return true }
        return selected.id != prepared.candidate.id
            || (prepared.markupEntryID == nil && selected.markup != prepared.candidate.markup)
            || selected.winURL != prepared.candidate.winURL || selected.billingURL != prepared.candidate.billingURL
    }

    var mode: TrackingMode { monitor.mode }

    /// The rendered ad is VAST (video or audio).
    var isVAST: Bool {
        if case .vast = prepared?.candidate.markup { return true }
        return false
    }

    // MARK: Input

    private func inputChanged() {
        inputRevision &+= 1
        parseTask?.cancel()
        isParsing = true
        let revision = inputRevision
        let delay = parseDebounce
        parseTask = Task { [weak self] in
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            await self?.parse(revision: revision)
        }
    }

    /// Parses now (launch arguments, samples, tests), skipping the typing debounce, and returns once the parse of the
    /// current text is applied. An edit while it runs (an editor echoing the change back, a keystroke) supersedes it, so
    /// the newest text is parsed again rather than leaving the input unparsed (bounded: a text that keeps changing is
    /// left to the debounced parse).
    func parseNow() async {
        for _ in 0..<Self.parseNowAttempts {
            parseTask?.cancel()
            let revision = inputRevision
            await parse(revision: revision)
            if revision == inputRevision { return }
        }
    }

    static let parseNowAttempts = 4

    private func parse(revision: Int) async {
        let text = responseText
        let request = requestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : requestText
        let parseInput = services.parseInput
        let choices = inputChoices
        let result = await Task.detached(priority: .userInitiated) { choices.parsed(text, request: request, with: parseInput) }.value
        guard revision == inputRevision else { return }
        isParsing = false
        parsed = result
        parsedRequest = request ?? ""
        if let selectedCandidateID, result.candidates.contains(where: { $0.id == selectedCandidateID }) {
            candidateSelectionChanged()
        } else {
            selectedCandidateID = result.candidates.first?.id
            if selectedCandidateID == nil { candidateSelectionChanged() }
        }
    }

    /// The placement follows the kind of bid selected (its format and size: a 320×480 banner is an interstitial, Native is
    /// in-feed, video full screen): it changes when the suggestion for the selected bid changes, or when the placement
    /// cannot show the format. A placement the user picked stands while they edit the same kind of bid.
    private func candidateSelectionChanged() {
        defer { refreshRealModeConfirmation() }
        if let candidate = selectedCandidate {
            let suggested = Placement.suggested(for: candidate.format, size: candidate.size, on: device, impression: requestImpression(for: candidate))
            let kindChanged = suggested != lastSuggestedPlacement
            lastSuggestedPlacement = suggested
            if placement != suggested, kindChanged || !Self.placement(placement, suits: candidate.format) { placement = suggested }
        }
        inspect()
    }

    /// Whether the user's placement can show `format` sensibly (otherwise the suggestion replaces it).
    private static func placement(_ placement: Placement, suits format: AdFormat) -> Bool {
        switch (placement, format) {
        case (.ctvInstream, _): true
        case (.inlineBanner, .video), (.inlineBanner, .audio), (.inlineBanner, .native): false
        default: true
        }
    }

    /// Parses the selected bid's Native / inline VAST markup off the main actor for the inspector.
    private func inspect() {
        inspectionTask?.cancel()
        let candidate = selectedCandidate
        let hints = candidate.flatMap { nativeHints(for: $0) }
        let services = services
        let revision = inputRevision
        inspectionTask = Task { [weak self] in
            let (native, vast) = await Task.detached(priority: .utility) { () -> (NativeAd?, VASTDocument?) in
                switch candidate?.markup {
                case let .native(json)?: (services.parseNative(json, hints).ad, nil)
                case let .vast(.xml(xml))?: (nil, services.parseVAST(xml).document)
                default: (nil, nil)
                }
            }.value
            guard let self, !Task.isCancelled, revision == self.inputRevision, candidate?.id == self.selectedCandidateID else { return }
            self.inspectedNative = native
            self.inspectedVAST = vast
            // A confirmation shown before the markup was inspected is re-prompted with the complete host list.
            self.refreshRealModeConfirmation()
        }
    }

    private func nativeHints(for candidate: AdCandidate) -> NativeRequestHints? {
        requestImpression(for: candidate)?.nativeHints
    }

    /// The impression of the pasted request that `candidate` bids on: by `impid`, else the request's only impression.
    private func requestImpression(for candidate: AdCandidate) -> BidRequestSummary.Impression? {
        Self.requestImpression(for: candidate, in: parsed)
    }

    static func requestImpression(for candidate: AdCandidate, in input: ParsedInput) -> BidRequestSummary.Impression? {
        guard let impressions = input.request?.impressions else { return nil }
        return impressions.first { $0.id == candidate.impID } ?? (impressions.count == 1 ? impressions.first : nil)
    }

    /// Reads what was found inside the response text instead of it, or (`nil`) the text itself again. Nothing is rendered.
    func use(_ recovery: InputRecovery?) {
        guard !isParsing, inputChoices.recovery != recovery else { return }
        if let recovery { guard recovery.content != .bidRequest, parsed.recoveries.contains(recovery) else { return } }
        inputChoices = InputChoices(recovery: recovery, offers: recovery == nil ? [] : parsed.recoveries)
        inputChanged()
        Task { [weak self] in await self?.parseNow() }
    }

    /// Renders the selected bid with its markup read as `reading` instead of as the bid says, or (`nil`) as it says again.
    func render(as reading: ApparentMarkup?) {
        guard let id = selectedCandidateID, parsed.candidates.contains(where: { $0.id == id }) else { return }
        if inputChoices.readings[id] != reading {
            // The other reading's ad goes first: its placement and its trackers are not this one's.
            if phase != .idle { reset() }
            inputChoices.readings[id] = reading
            candidateSelectionChanged()
        }
        render()
    }

    /// Loads a built-in sample into the editors and renders its first bid.
    func load(_ sample: Sample, render shouldRender: Bool = true) async {
        responseText = sample.response
        requestText = sample.request ?? ""
        await parseNow()
        if shouldRender { render() }
    }

    // MARK: Device and placement

    private func deviceChanged() {
        isAdjustingContext = true
        if device.family != .foldable { folded = false }
        if device.family != .dualScreen { spanned = false }
        if device.family == .ctv {
            impressionAwaitsView = false
            interruption = nil
        }
        let candidate = selectedCandidate
        let compatible = placement.compatible(with: device, format: candidate?.format, size: candidate?.size,
                                              impression: candidate.flatMap(requestImpression(for:)))
        if compatible != placement { placement = compatible }
        isAdjustingContext = false
        geometryChanged()
        impressionContextChanged()
    }

    /// The in-view share carries over between the feed (a scroll position) and the other placements (the slider).
    private func placementWillChange(to newValue: Placement) {
        if placement == .inFeed, newValue != .inFeed { visibility = feedGeometry.visibleFraction(offset: feedOffset) }
    }

    private func placementChanged(from oldValue: Placement) {
        guard placement != oldValue else { return }
        if !Placement.available(on: device).contains(placement) {
            let candidate = selectedCandidate
            placement = placement.compatible(with: device, format: candidate?.format, size: candidate?.size,
                                             impression: candidate.flatMap(requestImpression(for:)))
            return
        }
        if placement == .inFeed { feedOffset = feedGeometry.offset(forVisibleFraction: visibility) }
        geometryChanged()
        if !isAdjustingContext { impressionContextChanged() }
    }

    /// The ad on the device belongs to the device and placement it was rendered for. Simulated mode renders the bid again
    /// (nothing leaves the machine); Real mode removes it, so real trackers only follow an explicit Render. So does an ad
    /// that is not the selected bid's any more: another input's bid is never rendered by arriving in its place.
    /// The bid the current render was started for.
    private var isStillSelected: Bool {
        guard let rendering, let selected = selectedCandidate else { return false }
        if phase == .ready { return !renderIsStale }
        return rendering == selected
    }

    private func impressionContextChanged() {
        switch phase {
        case .ready, .preparing, .needsRealMode:
            break
        case .idle, .noBid, .failed, .lost:
            return
        }
        noteContextChange()
        if monitor.mode == .simulated, let rendered = prepared?.candidate.id ?? selectedCandidateID, rendered == selectedCandidateID, isStillSelected {
            render()
        } else {
            reset()
        }
    }

    private func geometryChanged() {
        defer { refreshRealModeConfirmation() }
        if placement == .inFeed { feedOffset = feedGeometry.clamped(feedOffset) }
        visibilityInputsChanged()
    }

    private func visibilityInputsChanged() {
        openMeasurementHub?.geometryChanged(openMeasurementGeometry)
        let fraction = exposedFraction
        guard fraction != lastReportedFraction else { return }
        lastReportedFraction = fraction
        guard phase == .ready else { return }
        deliver(viewability.visibility(fraction, at: clock.now()), origin: "viewability")
        if impressionAwaitsView, fraction > 0 { handle(.rendered, origin: "renderer") }
        scheduleViewabilityTimer()
    }

    // MARK: Render lifecycle

    /// Renders the selected bid from scratch: a new generation, so every fire-once event can fire again.
    func render() {
        startGeneration()
        guard let candidate = selectedCandidate else {
            beginTimelinePlay(.render, candidateID: nil)
            monitor.mark(.render, label: "Render · no bid")
            switch parsed.kind {
            case .bidResponse: phase = .noBid(reason: parsed.noBidReason)
            case let .invalid(reason): phase = .failed(reason)
            default:
                phase = .idle
                noteNotRendered("there is nothing to render")
            }
            return
        }
        let input = parsed
        renderInput = input
        rendering = candidate
        let token = generation
        phase = .preparing(Self.preparingStep)
        beginPlay(candidate, input: input, kind: .render)
        let asRead = reading(of: candidate).map { " as \($0.title) (not what the bid says)" } ?? ""
        monitor.mark(.render, label: "Render · bid \(candidate.id)\(asRead) · \(device.name)" + replaySuffix)
        log("render bid \(candidate.id)\(asRead) on \(device.name)" + replaySuffix, origin: "simulator", outcome: .note)
        renderTask = Task { [weak self] in await self?.prepare(candidate, input: input, token: token) }
    }

    /// Removes the ad and stops everything of the current render.
    func reset() {
        startGeneration()
        phase = .idle
        monitor.mark(.reset, label: "Reset")
        log("reset", origin: "simulator", outcome: .note)
    }

    /// The bid lost the auction: a new generation without rendering, and the loss notice (`lurl`, `${AUCTION_LOSS}`).
    func lose(_ reason: LossReason) {
        guard let candidate = selectedCandidate else { return }
        startGeneration()
        macros.lossReason = reason  // the picker's default for the next Lose; the context carries it on this lurl only
        prepared = PreparedAd(candidate: candidate, native: nil, vast: nil, markupEntryID: nil, markupFromWinNotice: false)
        phase = .lost(reason)
        renderInput = parsed
        beginPlay(candidate, input: parsed, kind: .lose)
        monitor.mark(.loss, label: "Lose · bid \(candidate.id) (\(reason.title))" + replaySuffix)
        log("lose bid \(candidate.id) (\(reason.title))" + replaySuffix, origin: "simulator", outcome: .note)
        expectEvents()
        deliver([.loss(reason: reason.code)], origin: "manual")
    }

    /// Why the last play's trackers in flight are cancelled when a new play (Render, Reset, Lose) starts.
    nonisolated static let playEndedCancellation = "a new render started"

    /// The phase of a render that has not found out yet what it must fetch.
    static let preparingStep = "Preparing…"
    static let winMarkupTrigger = "win (markup)"

    private func startGeneration() {
        endTimelinePlay()
        endOpenMeasurement()
        closeJump()
        renderTask?.cancel()
        viewabilityTimer?.cancel()
        // The last play ends here: its trackers still in flight are cancelled (no late hit, no further hop) and what the
        // monitor prepared for it (media routes, data: media files) is released before the next render prepares its own.
        monitor.cancelInFlightTrackers(reason: Self.playEndedCancellation)
        monitor.endRender()
        renderStartEntryID = monitor.liveEntries.last?.id
        generation &+= 1
        prepared = nil
        renderIssues = []
        playback = [:]
        currentAdIndex = 0
        endScriptTrackers()
        nativeVideoVAST = nil
        nativeVideoResolution = nil
        rendererHost = RendererHostProxy(generation: generation, monitor: monitor, device: device)
        rendererHost.session = self
        gate = LifecycleGate()
        viewability = ViewabilityController(kind: .none)
        lastReportedFraction = nil
        transactionID = UUID().uuidString
        replay = 0
        playedAuction = nil
        refreshRealModeConfirmation()
    }

    /// The auction a bid belongs to: its `${AUCTION_ID}` (the response id or the macro override); without one, the bid of
    /// this input.
    private func auctionKey(_ candidate: AdCandidate, input: ParsedInput) -> (key: String, auctionID: String) {
        let auctionID = macroContext(for: candidate, input: input, adIndex: nil).auctionID?.trimmingCharacters(in: .whitespaces) ?? ""
        return auctionID.isEmpty ? ("bid \(candidate.id) of input \(inputRevision)", "bid \(candidate.id)") : ("auction " + auctionID, auctionID)
    }

    /// A render or a Lose plays the bid's auction: numbered as a replay after the first.
    private func beginPlay(_ candidate: AdCandidate, input: ParsedInput, kind: TimelinePlay.Kind) {
        let auction = auctionKey(candidate, input: input).key
        playedAuction = auction
        replay = replays.play(auction)
        playedRequests.add(parsedRequest)
        playedRequests.add(requestText)
        beginTimelinePlay(kind, candidateID: candidate.id)
    }

    private var replaySuffix: String { replay > 0 ? " · replay \(replay)" : "" }

    /// The root of the current play's network sources (`bid 0.0`, `bid 0.0 · replay N`).
    private func sourceRoot(_ candidate: AdCandidate) -> String {
        AuctionReplays.sourceRoot(candidateID: candidate.id, replay: replay)
    }

    private func prepare(_ original: AdCandidate, input: ParsedInput, token: Int) async {
        // Cancelling a task that has not started yet does not stop its body: a render superseded within the same turn
        // must not install its ad or fire its win into the next generation.
        guard token == generation, !Task.isCancelled else { return }
        var candidate = original
        var markupEntryID: UUID?
        var fromWinNotice = false
        // The provisional ad lets `.won` and the markup fetch use the session's tracking path.
        prepared = PreparedAd(candidate: candidate, native: nil, vast: nil, markupEntryID: nil, markupFromWinNotice: false)

        if case .none = candidate.markup {
            if let markupURL = candidate.markupURL {
                fireWonIfExchangeSendsIt(input: input)
                phase = .preparing("Fetching markup…")
                do {
                    let (data, entryID) = try await monitor.fetchContent(markupURL, category: .content, trigger: "markup (display.curl)",
                                                                         source: sourceRoot(candidate) + " › display.curl", parentID: nil,
                                                                         userAgent: device.userAgent)
                    guard token == generation else { return }
                    markupEntryID = entryID
                    candidate.markup = Self.markup(fromFetched: TextDecoding.string(from: data, charset: nil), format: candidate.format)
                    log("markup delivered by display.curl", origin: "simulator", outcome: .note, requests: [entryID])
                } catch {
                    guard token == generation else { return }
                    phase = .failed("The markup could not be fetched from display.curl: \(error.localizedDescription)")
                    return
                }
            } else if let winURL = candidate.winURL {
                phase = .preparing("Fetching markup from the win notice…")
                let context = macroContext(for: candidate, input: input, adIndex: nil)
                // A bid-response URL: OpenRTB `${…}` only, as on the `.won` path (OpenRTB 2.6 §4.4).
                let expanded = services.expandOpenRTB(winURL, context)
                let row = reserve(.won, origin: "exchange", why: "its answer is the markup")
                let sequence = monitor.liveEntries.last?.sequence ?? 0
                defer { settle(row, fetchedAs: Self.winMarkupTrigger, after: sequence) }
                do {
                    let (data, entryID) = try await monitor.fetchContent(expanded.url, category: .win, trigger: Self.winMarkupTrigger,
                                                                         source: sourceRoot(candidate) + " › nurl", parentID: nil,
                                                                         userAgent: device.userAgent)
                    guard token == generation else { return }
                    markupEntryID = entryID
                    fromWinNotice = true
                    _ = gate.admit(.won)
                    candidate.markup = Self.markup(fromFetched: TextDecoding.string(from: data, charset: nil), format: candidate.format)
                } catch NetworkMonitorError.notSentInSimulatedMode {
                    guard token == generation else { return }
                    _ = gate.admit(.won)
                    phase = .needsRealMode("The markup is delivered by the win notice — switch to Real to fetch it.")
                    return
                } catch {
                    guard token == generation else { return }
                    phase = .failed("The win notice did not deliver markup: \(error.localizedDescription)")
                    return
                }
            } else {
                phase = .failed("The bid has no markup, no display.curl and no win notice.")
                return
            }
        } else {
            fireWonIfExchangeSendsIt(input: input)
        }

        // What the device receives: inline adm with the exchange's macros substituted; markup fetched after the win as is.
        let deviceMarkup = markupEntryID == nil ? substituteExchangeMacros(in: candidate.markup, candidate: candidate, input: input) : nil
        var native: NativeAd?
        var vast: ResolvedVAST?
        switch deviceMarkup ?? candidate.markup {
        case let .native(json):
            let hints = nativeHints(for: candidate)
            let parseNative = services.parseNative
            native = await Task.detached(priority: .userInitiated) { parseNative(json, hints).ad }.value
            guard token == generation else { return }
            if native == nil {
                phase = .failed("The Native markup could not be read; see the Inspector for its issues.")
                return
            }
        case let .vast(source):
            phase = .preparing("Resolving VAST…")
            let fetch = contentResolution(for: candidate, input: input,
                                          fetcher: MonitorVASTFetcher(monitor: monitor, userAgent: device.userAgent,
                                                                      source: sourceRoot(candidate) + " › VAST", rootParentID: markupEntryID,
                                                                      resolving: source))
            let resolved = await services.resolveVAST(source, fetch.fetcher, markupEntryID, fetch.context)
            guard token == generation else { return }
            vast = resolved
            renderIssues = resolved.issues + RequestRules.vastIssues(resolved, candidate: candidate, request: input.request)
        default:
            break
        }
        if markupEntryID != nil,
           let leftover = Self.unsubstitutedMacroIssue(in: candidate.markup, deliveredBy: fromWinNotice ? "nurl" : "display.curl") {
            renderIssues.append(leftover)
        }

        let ready = PreparedAd(candidate: candidate, native: native, vast: vast, markupEntryID: markupEntryID, markupFromWinNotice: fromWinNotice,
                               deviceMarkup: deviceMarkup)
        prepared = ready
        viewability = ViewabilityController(kind: Self.viewabilityKind(markup: candidate.markup, format: candidate.format))
        lastReportedFraction = exposedFraction
        _ = viewability.visibility(exposedFraction, at: clock.now())
        openMeasurementHub = makeOpenMeasurementHub(ready, input: input)
        phase = .ready
        if let vast { resolutionFollowUps(vast, candidate: candidate, input: input, source: sourceRoot(candidate) + " › VAST") }
    }

    /// The exchange's substitution of its OpenRTB `${…}` auction macros in the bid's inline `adm` — HTML, Native JSON or
    /// VAST XML — before the device gets it (OpenRTB 2.6 §4.4; OpenRTB 3.0 likewise for `${OPENRTB_*}`). VAST `[…]` macros
    /// are the player's and stay until a tracker fires. `nil` when nothing changes (or the markup is a reference).
    private func substituteExchangeMacros(in markup: AdMarkup, candidate: AdCandidate, input: ParsedInput) -> AdMarkup? {
        let text: String
        let rebuild: (String) -> AdMarkup
        switch markup {
        case let .html(adm): (text, rebuild) = (adm, AdMarkup.html)
        case let .native(json): (text, rebuild) = (json, AdMarkup.native)
        case let .vast(.xml(xml)): (text, rebuild) = (xml, { .vast(.xml($0)) })
        case .vast(.url), .image, .none: return nil
        }
        let expanded = services.expandMarkup(text, macroContext(for: candidate, input: input, adIndex: nil))
        var notes: [String] = []
        if !expanded.replaced.isEmpty { notes.append("substituted " + Set(expanded.replaced).sorted().joined(separator: ", ")) }
        if !expanded.unknown.isEmpty { notes.append("unknown, left as is: " + Set(expanded.unknown).sorted().joined(separator: ", ")) }
        if !notes.isEmpty { log("adm macros: " + notes.joined(separator: "; "), origin: "exchange", outcome: .note) }
        return expanded.url == text ? nil : rebuild(expanded.url)
    }

    /// HTML or Native markup fetched after the win (`display.curl`, the nurl response) still carrying OpenRTB `${…}`
    /// macros: they stay literal — only the exchange substitutes them, and only in the bid response (OpenRTB 2.6 §4.4).
    /// VAST documents get the resolver's own warning.
    nonisolated static func unsubstitutedMacroIssue(in markup: AdMarkup, deliveredBy: String) -> ValidationIssue? {
        let text: String
        switch markup {
        case let .html(document), let .native(document): text = document
        case .vast, .image, .none: return nil
        }
        let macros = MacroExpander.unsubstitutedOpenRTBMacros(in: text)
        guard !macros.isEmpty else { return nil }
        let shownLimit = 5
        let shown = macros.prefix(shownLimit).joined(separator: ", ") + (macros.count > shownLimit ? ", …" : "")
        return ValidationIssue(.warning, code: "openrtb.macro.unsubstituted",
                               message: "Unsubstituted OpenRTB macro in the markup delivered by \(deliveredBy): \(shown) stays literal in the creative "
                                   + "and its trackers. Only the exchange substitutes ${…}, and only in the bid response (OpenRTB 2.6 §4.4); "
                                   + "markup fetched after the win must arrive filled in.",
                               path: deliveredBy)
    }

    /// Right after a VAST resolution (decisions.md): the Error URLs of `adFailures` once, then — when no ad could be
    /// produced — `.error(failure, adIndex: nil)` once. Renderers never report the chain failure themselves.
    private func resolutionFollowUps(_ vast: ResolvedVAST, candidate: AdCandidate, input: ParsedInput, source: String) {
        let context = macroContext(for: candidate, input: input, adIndex: nil)
        let requests = services.resolutionRequests(vast, context, source)
        let row = reserveResolution(vast)
        settle(row, vast.chain.compactMap(\.requestID) + dispatch(requests))
        if let failure = vast.failure { deliver([.error(failure, adIndex: nil)], origin: "VAST", input: input) }
    }

    private func fireWonIfExchangeSendsIt(input: ParsedInput) {
        guard macros.exchangeSendsWinNotice else { return }
        deliver([.won], origin: "exchange", input: input)
    }

    static func viewabilityKind(markup: AdMarkup, format: AdFormat) -> ViewabilityController.Kind {
        switch markup {
        case .vast: format == .audio ? .audio : .video
        case .native: .native
        case .html, .image: .display
        case .none: .none
        }
    }

    /// Markup fetched from `display.curl` or the win notice: VAST XML, Native JSON, a VAST tag URL (video/audio) or HTML.
    static func markup(fromFetched body: String, format: AdFormat) -> AdMarkup {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.range(of: "<VAST", options: .caseInsensitive) != nil { return .vast(.xml(trimmed)) }
        if trimmed.hasPrefix("{"), format == .native || trimmed.contains("\"assets\"") || trimmed.contains("\"native\"") {
            return .native(trimmed)
        }
        if format == .video || format == .audio, let scheme = URLText.scheme(trimmed), scheme == "http" || scheme == "https",
           !trimmed.contains(where: \.isWhitespace) {
            return .vast(.url(trimmed))
        }
        return .html(body)
    }

    // MARK: Events

    /// A lifecycle event from the renderer or the manual controls.
    func report(_ event: AdLifecycleEvent) {
        handle(event, origin: "renderer")
    }

    /// The Fire controls.
    func fireManually(_ event: AdLifecycleEvent) {
        handle(event, origin: "manual")
    }

    private func handle(_ event: AdLifecycleEvent, origin: String) {
        guard phase == .ready, prepared != nil else {
            log(event.label, origin: origin, outcome: .ignored("no ad on the device"))
            return
        }
        if let problem = invalidIndex(in: event) {
            log(event.label, origin: origin, outcome: .ignored(problem))
            return
        }
        // An ad nobody sees makes no impression; a player decides itself when its first frame is shown.
        if event == .rendered, origin == "renderer", exposedFraction <= 0, viewability.kind == .display || viewability.kind == .native {
            if !impressionAwaitsView { log("\(event.label): out of view, its impression waits until the ad is in view", origin: origin, outcome: .note) }
            impressionAwaitsView = true
            return
        }
        guard deliver([event], origin: origin) else { return }
        let now = clock.now()
        var follow: [AdLifecycleEvent] = []
        switch event {
        case .rendered:
            follow = viewability.rendered(at: now)
        case let .video(videoEvent, adIndex):
            currentAdIndex = adIndex
            follow = viewability.videoEvent(videoEvent, adIndex: adIndex, at: now)
        case .closed:
            follow = viewability.closed(at: now)
        default:
            break
        }
        // Gone before it was seen: no impression.
        if event == .rendered || event == .closed { impressionAwaitsView = false }
        deliver(follow, origin: "viewability")
        if event == .closed, placement.isFullScreen {
            isDismissed = true
            releaseOrientation()
        }
        scheduleViewabilityTimer()
    }

    /// Renderer-reported indices are untrusted: an ad or companion index outside the resolved VAST is refused here, so
    /// it never reaches the tracking plan (or a gate key that blocks the real event).
    private func invalidIndex(in event: AdLifecycleEvent) -> String? {
        guard let adIndex = event.vastAdIndex else { return nil }
        guard adIndex >= 0 else { return "negative ad index" }
        guard let vast = vast(for: event) else { return nil }
        guard let ad = vast.ads[safe: adIndex] else { return "no ad \(adIndex &+ 1) in the VAST (\(vast.ads.count))" }
        switch event {
        case let .companionView(_, companionIndex), let .companionClick(_, companionIndex):
            let companions = ad.inline.creatives.reduce(0) { $0 + $1.companions.count }
            guard companionIndex >= 0, companionIndex < companions else { return "no companion \(companionIndex &+ 1) in ad \(adIndex &+ 1)" }
            return nil
        case let .iconView(_, iconIndex), let .iconClick(_, iconIndex):
            guard ad.icons.indices.contains(iconIndex) else { return "no icon \(iconIndex &+ 1) in ad \(adIndex &+ 1)" }
            return nil
        case let .verificationNotExecuted(_, verificationIndex, _):
            guard ad.verifications.indices.contains(verificationIndex) else {
                return "no verification \(verificationIndex &+ 1) in ad \(adIndex &+ 1)"
            }
            return nil
        default:
            return nil
        }
    }

    /// Admits each event through the gate and dispatches its trackers. Returns whether the first event fired.
    @discardableResult
    private func deliver(_ events: [AdLifecycleEvent], origin: String, input: ParsedInput? = nil) -> Bool {
        var firstFired = false
        for (index, event) in events.enumerated() {
            guard let prepared else { break }
            let verdict = gate.admit(event)
            switch verdict {
            case .alreadyFired:
                log(event.label, origin: origin, outcome: .alreadyFired, event: event)
            case .contradictsOutcome:
                log(event.label, origin: origin, outcome: .contradictsOutcome, event: event)
            case .admitted:
                if index == 0 { firstFired = true }
                let lossReason = if case let .loss(reason) = event { reason } else { LossReason.bidWon.code }
                let context = macroContext(for: prepared.candidate, input: input ?? renderInput, adIndex: event.vastAdIndex,
                                           lossReason: lossReason)
                let options = TrackingPlanOptions(exchangeSendsWinNotice: macros.exchangeSendsWinNotice && !prepared.markupFromWinNotice,
                                                  markupRequestID: prepared.markupEntryID, runsOMIDVerifications: openMeasurement)
                let requests = services.trackingRequests(event, prepared.candidate, prepared.native, vast(for: event), context, options)
                // What a click-through may be requested as in Simulated mode (if the user asks): the same plan without the
                // pasted request's identifiers, made only then (and for a store's page: does its app id hold any?).
                let withheld = { [services, native = prepared.native, vast = vast(for: event), candidate = prepared.candidate] in
                    services.trackingRequests(event, candidate, native, vast, context.withoutRequestIdentifiers(), options)
                        .first { $0.category == .navigation }
                }
                let row = reserve(event, origin: origin)
                settle(row, dispatch(requests, withheld: withheld))
                openMeasurementHub?.handle(event, playback: omPlayback(for: event))
            }
        }
        return firstFired
    }

    private func vast(for event: AdLifecycleEvent) -> ResolvedVAST? {
        prepared?.native != nil ? nativeVideoVAST : prepared?.vast
    }

    /// Dispatches trackers with the device's User-Agent; navigations are recorded (and opened only when allowed). Each
    /// keeps the parent the plan gave it: the request that delivered the document its URL is in, never a tracker.
    /// - Returns: their Network entries.
    private func dispatch(_ requests: [TrackerRequest], withheld: (() -> TrackerRequest?)? = nil) -> [UUID] {
        var entryIDs: [UUID] = []
        var sentNotices = 0
        for var request in requests {
            if let prepared { request.source = AuctionReplays.source(request.source, candidateID: prepared.candidate.id, replay: replay) }
            if request.category == .navigation {
                entryIDs += recordNavigation(url: request.url, trigger: request.trigger, source: request.source, parentID: request.parentID,
                                             fallback: request.fallback, withheld: withheld)
                continue
            }
            let entryID = monitor.dispatch(request, userAgent: device.userAgent)
            entryIDs.append(entryID)
            if request.isScript, monitor.mode == .real {
                scriptTrackers.append(ScriptTracker(entryID: entryID, request: request))
            }
            if monitor.mode == .real, AuctionReplays.noticeCategories.contains(request.category) { sentNotices += 1 }
        }
        if let playedAuction { replays.noteSent(sentNotices, auction: playedAuction) }
        return entryIDs
    }

    /// The one choke point for every click-through (tracking-plan navigations and the renderers' own): what the device
    /// opens (`ClickThroughResolver`: the app a deep link names, a store, the in-app browser, a system app, the bid's
    /// fallback) covers the publisher app. In Real mode the in-app browser follows its page's redirects and the device
    /// opens what they end on — unless "Open click-throughs in browser" has the Mac open the page: the Mac's browser
    /// follows them, and a second request would be a second click. The Network entry and the log say what happened.
    /// - Parameter withheld: the navigation without the pasted request's identifiers (`nil`: the link has none of them).
    /// - Returns: its Network entry, and the page's it goes to when that is another one.
    private func recordNavigation(url: String, trigger: String, source: String, parentID: UUID?, fallback: String? = nil,
                                  withheld: (() -> TrackerRequest?)? = nil) -> [UUID] {
        guard device.supportsClickThrough, trigger != MRAIDCommand.playVideoTrigger else {
            return [monitor.recordNavigation(url: url, trigger: trigger, source: source, parentID: parentID)]
        }
        stopFollowing(reason: "another click-through opened")
        let resolution = ClickThroughResolver.resolve(url, fallback: fallback, platform: device.platform, appsInstalled: appsInstalled)
        var opened = false
        if let page = resolution.webPageURL,
           NetworkPreferences.shouldOpenInBrowser(page, mode: monitor.mode, settingEnabled: opensClickThroughs(), device: device),
           let target = URLText.requestURL(page) {
            opened = browser.open(target)
            if !opened { log(trigger, origin: source, outcome: .ignored("no default web browser: the click-through was not opened")) }
        }
        let note = resolution.summary + (opened ? " · opened in the default browser" : "")
        let click = FollowedClick(url: url, trigger: trigger, source: source, fallback: resolution.usedFallback ? nil : fallback,
                                  usedFallback: resolution.usedFallback)
        func record() -> UUID {
            monitor.recordNavigation(url: url, trigger: trigger, source: source, parentID: parentID, openedInBrowser: opened, note: note)
        }
        var follow: NavigationFollow?
        var recorded: UUID?
        if case let .browser(page)? = resolution.screen, !opened {
            // The page is the link itself, or where it or the bid falls back to: then the page hangs under the recorded link.
            let isLink = page.url == url.trimmingCharacters(in: .whitespacesAndNewlines)
            if !isLink { recorded = record() }
            follow = startFollowing(page, of: click, parentID: isLink ? parentID : recorded, note: note)
            if isLink, follow == nil { recorded = record() }
        } else {
            recorded = record()
        }
        show(resolution, of: click, opened: opened, follow: follow,
             listing: listingSource(of: resolution, clickEntryID: recorded, withheld: withheld))
        if follow == nil, !opened, let recorded, case let .browser(page)? = foreground?.screen, let shown = foreground?.id {
            followable = FollowableClick(foregroundID: shown, navigationID: recorded, page: page, click: click, bidFallback: fallback,
                                         withheld: withheld)
        }
        return [recorded, follow?.entryID].compactMap { $0 }
    }

    /// The device opens `resolution`'s screen (or says why there is none); `follow`: its page's redirects are followed.
    private func show(_ resolution: ClickThroughResolution, of click: FollowedClick, opened: Bool = false, follow: NavigationFollow?,
                      listing: StoreListingSource? = nil) {
        log(resolution.summary, origin: "device", outcome: resolution.screen == nil ? .ignored("nothing opens") : .note)
        guard let screen = resolution.screen else {
            foreground = nil
            clickThroughNotice = ClickThroughNotice(text: resolution.sentences)
            return
        }
        clickThroughNotice = nil
        foreground = DeviceForeground(screen: screen, platform: device.platform, usedFallback: click.usedFallback || resolution.usedFallback,
                                      openedOnMac: opened, load: follow == nil ? nil : .following, listing: listing)
        if let follow { awaitEnd(of: follow, click: click) }
    }

    /// The listing a store screen may ask for. Without the pasted request's identifiers the click must name the same app:
    /// otherwise the app's id is made of them, and they are sent in Real mode only.
    private func listingSource(of resolution: ClickThroughResolution, clickEntryID: UUID?, withheld: (() -> TrackerRequest?)?) -> StoreListingSource? {
        guard var source = StoreListingSource(resolution.screen, requiresRealMode: false, clickEntryID: clickEntryID) else { return nil }
        if let withheld {
            let without = withheld().map {
                ClickThroughResolver.resolve($0.url, fallback: $0.fallback, platform: device.platform, appsInstalled: appsInstalled).screen
            }
            let named = StoreListingSource(without ?? nil, requiresRealMode: false, clickEntryID: clickEntryID)?.app
            source.requiresRealMode = named != source.app
        }
        return source
    }

    // MARK: Following redirects

    /// A click-through whose redirects are followed.
    private struct FollowedClick {
        var url: String
        var trigger: String
        var source: String
        /// The bid's fallback, until it was used.
        var fallback: String?
        var usedFallback: Bool
        /// Pages followed so far: a page that redirects itself, or an intent's browser fallback, starts another.
        var pages = 0
        /// Redirects so far, HTTP and the pages' own, and how the click got here, for the log.
        var redirects = 0
        var steps: [String] = []
        /// What this click requested: nothing is requested twice (a click server would count a second click).
        var requested: Set<String> = []
        /// The page being followed, and the click's first one (whose note says what the click came to).
        var entryID: UUID?
        var rootID: UUID?
        /// The user confirmed this click's chain in Simulated mode.
        var userConfirmed = false
    }

    /// A page running for where it redirects itself.
    private struct PageRun {
        var runner: any PageRedirectRunning
        var click: FollowedClick
        var outcome: NavigationOutcome
        var status: Int
        var document: NavigationDocument
        /// The first link it tried that nothing opens.
        var unopened: String?
    }

    /// A recorded click whose page is on the device, unrequested.
    private struct FollowableClick {
        var foregroundID: UUID
        /// The click's recorded navigation.
        var navigationID: UUID
        var page: WebPage
        var click: FollowedClick
        var bidFallback: String?
        var withheld: (() -> TrackerRequest?)?
    }

    /// How many pages one click may follow.
    static let maxFollowedPages = 5
    /// How often the page a click landed on may go elsewhere by itself.
    static let maxLandingRedirects = 20

    /// A page a click landed on, received, not shown.
    private struct LandingOffer {
        var foregroundID: UUID
        var document: NavigationDocument
        var status: Int
        var click: FollowedClick
    }

    /// Why `page` is not followed for `click`; `nil`: it may be.
    private static func refusal(of page: WebPage, click: FollowedClick) -> String? {
        if click.requested.contains(page.url) { return "\(page.host) was already requested by this click" }
        if click.pages >= maxFollowedPages { return "more than \(maxFollowedPages) pages" }
        return nil
    }

    private func startFollowing(_ page: WebPage, of click: FollowedClick, parentID: UUID?, note: String) -> NavigationFollow? {
        guard Self.refusal(of: page, click: click) == nil else { return nil }
        let platform = device.platform
        return monitor.followNavigation(url: page.url, trigger: click.trigger, source: click.source, parentID: parentID,
                                        userAgent: device.userAgent, note: note, userConfirmed: click.userConfirmed,
                                        handsOver: { ClickThroughResolver.leavesBrowser($0, platform: platform) })
    }

    private func awaitEnd(of follow: NavigationFollow, click: FollowedClick) {
        var click = click
        click.pages += 1
        click.entryID = follow.entryID
        if click.rootID == nil { click.rootID = follow.entryID }
        followed = click
        Task { [weak self] in
            let outcome = await follow.outcome.value
            // Closed, replaced or rendered again meanwhile: the answer is nobody's.
            guard let self, var current = self.followed, current.entryID == follow.entryID else { return }
            self.followed = nil
            current.requested.formUnion(self.monitor.chain(of: follow.entryID).filter(\.wasSent).map(\.url))
            current.redirects += outcome.redirects
            if outcome.redirects > 0 { current.steps.append(outcome.redirects == 1 ? "1 redirect" : "\(outcome.redirects) redirects") }
            self.chainEnded(outcome, click: current)
        }
    }

    private func chainEnded(_ outcome: NavigationOutcome, click: FollowedClick) {
        switch outcome.end {
        case .handedOver:
            open(outcome.url, of: click)
        case let .page(status):
            guard let document = outcome.document else {
                stay(on: outcome.url, click: click, load: .page(status: status, redirects: click.redirects), summary: "The page answers HTTP \(status)")
                return
            }
            // Real mode is a phone: its browser shows the page, which redirects itself if it does. Simulated mode looks for
            // where it goes without letting it reach anything, and shows it when the user says so.
            if monitor.mode == .real, !monitor.offline, document.refreshTarget == nil {
                showLanding(document, status: status, click: click)
                return
            }
            run(document, outcome: outcome, status: status, click: click)
        case let .stopped(reason):
            stay(on: outcome.url, click: click, load: .stopped(reason, redirects: click.redirects), summary: "Stopped: \(reason)")
        }
    }

    /// The device opens `url` itself, or goes to the page it falls back to.
    private func open(_ url: String, of click: FollowedClick) {
        var click = click
        var resolution = ClickThroughResolver.resolve(url, fallback: click.fallback, platform: device.platform, appsInstalled: appsInstalled)
        if resolution.usedFallback { (click.fallback, click.usedFallback) = (nil, true) }
        resolution.steps = click.steps + resolution.steps
        annotate(click, resolution.summary)
        guard case let .browser(page)? = resolution.screen else {
            // A chain that was not confirmed in Simulated mode went out in Real mode, with the request's values in it.
            show(resolution, of: click, follow: nil,
                 listing: StoreListingSource(resolution.screen, requiresRealMode: !click.userConfirmed, clickEntryID: click.entryID))
            foreground?.clickedURL = click.url
            return
        }
        go(to: page, of: click, resolution: resolution)
    }

    /// The browser goes to another page of the click.
    private func go(to page: WebPage, of click: FollowedClick, resolution: ClickThroughResolution) {
        let refusal = Self.refusal(of: page, click: click)
        let follow = refusal == nil ? startFollowing(page, of: click, parentID: click.entryID, note: resolution.steps.last ?? "") : nil
        annotate(click, resolution.summary)
        show(resolution, of: click, follow: follow)
        foreground?.clickedURL = click.url
        if follow == nil {
            foreground?.load = .stopped(refusal ?? "it may no longer be sent (Real mode ended)", redirects: click.redirects)
        }
    }

    // MARK: A page that redirects itself

    /// Runs the page a chain ended on: its own redirect (script, `<meta>`, `Refresh`) continues the click.
    private func run(_ document: NavigationDocument, outcome: NavigationOutcome, status: Int, click: FollowedClick) {
        let runner = makePageRunner()
        pageRun = PageRun(runner: runner, click: click, outcome: outcome, status: status, document: document)
        if let target = document.refreshTarget, pageRedirected(PageRedirect(url: target, method: "GET")) { return }
        stay(on: outcome.url, click: click, load: .running(status: status, redirects: click.redirects), summary: nil)
        runner.run(document, on: device, onRedirect: { [weak self] redirect in
            self?.pageRedirected(redirect) ?? true
        }, onEnd: { [weak self] in
            self?.pageStayed()
        })
    }

    /// The running page tries to go somewhere. `true`: the click goes there; `false`: nothing opens it, the page goes on.
    private func pageRedirected(_ redirect: PageRedirect) -> Bool {
        guard let run = pageRun else { return true }
        var click = run.click
        guard redirect.method == "GET" else {
            let reason = "the page submits a form (\(redirect.method)), which is not followed"
            endPageRun()
            stay(on: run.outcome.url, click: click, load: .stopped(reason, redirects: click.redirects), summary: "Stopped: \(reason)")
            return true
        }
        let resolution = ClickThroughResolver.resolve(redirect.url, platform: device.platform, appsInstalled: appsInstalled)
        guard let screen = resolution.screen else {
            if run.unopened == nil { pageRun?.unopened = redirect.url }
            return false
        }
        endPageRun()
        click.redirects += 1
        click.steps.append("The page redirects itself")
        if case let .browser(page) = screen {
            var next = resolution
            next.steps = click.steps + resolution.steps
            go(to: page, of: click, resolution: next)
        } else {
            monitor.recordNavigation(url: redirect.url, trigger: click.trigger, source: click.source, parentID: click.entryID,
                                     note: "The page goes here; the device opens it: not requested")
            open(redirect.url, of: click)
        }
        return true
    }

    /// The running page goes nowhere the device opens.
    private func pageStayed() {
        guard let run = pageRun else { return }
        endPageRun()
        if let unopened = run.unopened {
            if run.click.fallback != nil {
                open(unopened, of: run.click)
                return
            }
            let reason = ClickThroughResolver.resolve(unopened, platform: device.platform, appsInstalled: appsInstalled).sentences
            stay(on: run.outcome.url, click: run.click, load: .stopped(reason, redirects: run.click.redirects), summary: "The page tries \(unopened.prefix(200)): \(reason)")
            return
        }
        stay(on: run.outcome.url, click: run.click, load: .page(status: run.status, redirects: run.click.redirects),
             summary: "The page answers HTTP \(run.status)")
        if monitor.mode == .real {
            showLanding(run.document, status: run.status, click: run.click)
        } else if let shown = foreground?.id {
            landingOffer = LandingOffer(foregroundID: shown, document: run.document, status: run.status, click: run.click)
        }
    }

    private func endPageRun() {
        pageRun?.runner.stop()
        pageRun = nil
    }

    /// Leaving the mode a page runs in ends it where it is.
    private func stopPage(reason: String) {
        landingOffer = nil
        landingConfirmation = nil
        if let landing, let click = landingClick {
            let url = landing.controller.webView.url?.absoluteString ?? click.url
            endLanding()
            stay(on: url, click: click, load: .stopped(reason, redirects: click.redirects), summary: "Stopped: \(reason)")
        }
        guard let run = pageRun else { return }
        endPageRun()
        stay(on: run.outcome.url, click: run.click, load: .stopped(reason, redirects: run.click.redirects), summary: "Stopped: \(reason)")
    }

    /// The in-app browser shows `url`; `summary` is what the click came to (`nil`: not yet).
    private func stay(on url: String, click: FollowedClick, load: DeviceForeground.PageLoad, summary: String?) {
        if let summary {
            let text = (click.steps + [summary]).joined(separator: " → ")
            annotate(click, text)
            log(text, origin: "device", outcome: .note)
        }
        guard var shown = foreground else { return }
        let last = ClickThroughResolver.resolve(url, platform: device.platform, appsInstalled: appsInstalled)
        if case .browser? = last.screen, let screen = last.screen { shown.screen = screen }
        shown.load = load
        shown.clickedURL = click.redirects > 0 || click.pages > 1 ? click.url : nil
        foreground = shown
    }

    private func annotate(_ click: FollowedClick, _ note: String) {
        if let id = click.rootID { monitor.annotateNavigation(id, note: note) }
    }

    // MARK: The page a click landed on

    /// The in-app browser shows the page live: what it loads is the click's, and it goes where `landingNavigates` lets it.
    private func showLanding(_ document: NavigationDocument, status: Int, click: FollowedClick) {
        endLanding()
        guard let shown = foreground?.id, let base = URLText.requestURL(document.url) else { return }
        let browser = LandingPageBrowser(foregroundID: shown, document: document, base: base, host: rendererHost, parentID: click.entryID) {
            [weak self] navigation in self?.landingNavigates(navigation) ?? false
        }
        landing = browser
        landingClick = click
        landingSelfRedirects = 0
        stay(on: document.url, click: click, load: .shown(status: status, redirects: click.redirects),
             summary: "The page answers HTTP \(status): the browser shows it")
    }

    /// Where the page goes. In the browser: an http(s) page the click has not requested, a bounded number of times by
    /// itself. A store, an app or a system app: the device opens it (not requested). Nothing that opens it: it stays.
    private func landingNavigates(_ navigation: CreativeWebController.BrowserNavigation) -> Bool {
        guard var click = landingClick, landing != nil else { return false }
        let note = navigation.byUser ? "The page opens" : "The page goes"
        if click.requested.contains(navigation.url) {
            log("\(note) \(navigation.url.prefix(200)) again: not requested twice for one click (a click server would count a second click)",
                origin: "device", outcome: .ignored("already requested by this click"))
            return false
        }
        let resolution = ClickThroughResolver.resolve(navigation.url, platform: device.platform, appsInstalled: appsInstalled)
        switch resolution.screen {
        case let .browser(page)? where ["http", "https"].contains(URLText.scheme(page.url)?.lowercased() ?? ""):
            if !navigation.byUser {
                landingSelfRedirects += 1
                click.redirects += 1
                guard landingSelfRedirects <= Self.maxLandingRedirects else {
                    log("\(note) to \(page.host) by itself more than \(Self.maxLandingRedirects) times: left where it is", origin: "device",
                        outcome: .ignored("the page keeps redirecting itself"))
                    return false
                }
            }
            click.requested.insert(navigation.url)
            landingClick = click
            foreground?.screen = .browser(page)
            foreground?.clickedURL = click.url
            if case let .shown(status, _)? = foreground?.load { foreground?.load = .shown(status: status, redirects: click.redirects) }
            return true
        case nil:
            log("\(note) to \(navigation.url.prefix(200)): \(resolution.sentences)", origin: "device", outcome: .ignored("nothing opens it"))
            return false
        default:
            // After WebKit has its answer: the device opens it, and the browser goes.
            let url = navigation.url
            Task { @MainActor [weak self] in self?.landingLeaves(to: url) }
            return false
        }
    }

    /// The page leads to a store, an app or a system app: the device opens it, as the browser would hand it over.
    private func landingLeaves(to url: String) {
        guard var click = landingClick, landing != nil else { return }
        click.steps.append("The page goes elsewhere")
        monitor.recordNavigation(url: url, trigger: click.trigger, source: CreativeWebController.pageSource, parentID: click.entryID,
                                 note: "The page goes here; the device opens it: not requested")
        endLanding()
        open(url, of: click)
    }

    private func endLanding() {
        landing?.end()
        landing = nil
        landingClick = nil
        landingOffer = nil
        landingConfirmation = nil
    }

    /// Simulated mode: the page a confirmed click landed on may be shown, when the user says so.
    var canShowLanding: Bool {
        guard monitor.mode == .simulated, !monitor.offline, let landingOffer, landing == nil else { return false }
        return landingOffer.foregroundID == foreground?.id
    }

    func requestShowLanding() {
        guard canShowLanding, let offer = landingOffer else { return }
        landingConfirmation = LandingConfirmation(foregroundID: offer.foregroundID, host: URLText.requestURL(offer.document.url)?.host ?? offer.document.url)
    }

    func cancelShowLanding() {
        landingConfirmation = nil
    }

    /// Shows the page: only with the question currently asked, and only while it still describes the device.
    func confirmShowLanding(_ confirmation: LandingConfirmation) {
        guard landingConfirmation?.id == confirmation.id else { return }
        landingConfirmation = nil
        guard canShowLanding, let offer = landingOffer, offer.foregroundID == confirmation.foregroundID else { return }
        landingOffer = nil
        log("Showing the page of \(confirmation.host) at your request (Simulated mode): it loads what it loads", origin: "device", outcome: .note)
        showLanding(offer.document, status: offer.status, click: offer.click)
    }

    // MARK: Following redirects in Simulated mode (confirmed)

    /// The in-app browser shows a page Simulated mode has not requested: the user may have it followed.
    var canFollowRedirects: Bool {
        guard monitor.mode == .simulated, !monitor.offline, let followable, let foreground else { return false }
        return foreground.id == followable.foregroundID && foreground.load == nil && !foreground.openedOnMac
    }

    /// Asks before the chain is sent: `confirmFollowRedirects` with this question sends it.
    func requestFollowRedirects() {
        guard canFollowRedirects, let followable, let page = withheldPage(of: followable) else { return }
        followConfirmation = FollowConfirmation(foregroundID: followable.foregroundID, url: page.url, host: page.host,
                                                withholdsIdentifiers: page.url != followable.page.url)
    }

    func cancelFollowRedirects() {
        followConfirmation = nil
    }

    /// Sends the click's chain: only with the question currently asked, and only while it still describes the device.
    func confirmFollowRedirects(_ confirmation: FollowConfirmation) {
        guard followConfirmation?.id == confirmation.id else { return }
        followConfirmation = nil
        guard canFollowRedirects, let followable, followable.foregroundID == confirmation.foregroundID else { return }
        var click = followable.click
        click.userConfirmed = true
        click.rootID = followable.navigationID
        let page = ClickThroughResolver.resolve(confirmation.url, platform: device.platform, appsInstalled: appsInstalled)
        guard case let .browser(target)? = page.screen,
              let follow = startFollowing(target, of: click, parentID: followable.navigationID, note: Self.confirmedFollowNote) else { return }
        self.followable = nil
        foreground?.load = .following
        log("Following redirects of \(confirmation.host) at your request (Simulated mode)", origin: "device", outcome: .fired(requests: 1),
            requests: [follow.entryID])
        awaitEnd(of: follow, click: click)
    }

    nonisolated static let confirmedFollowNote = "Sent at your request (Simulated mode)"

    /// The page as Simulated mode may request it: nothing derived from the pasted request's identifiers leaves the Mac
    /// before Real mode is confirmed (`contentResolution`). `nil`: it is no web page without them.
    private func withheldPage(of followable: FollowableClick) -> WebPage? {
        guard let withheld = followable.withheld else { return followable.page }
        guard let request = withheld() else { return nil }
        let resolution = ClickThroughResolver.resolve(request.url, fallback: request.fallback, platform: device.platform, appsInstalled: appsInstalled)
        guard case let .browser(page)? = resolution.screen else { return nil }
        return page
    }

    /// The browser is closed, or leaves for another page: the chain ends where it is, and an unanswered question is void.
    private func stopFollowing(reason: String) {
        followConfirmation = nil
        followable = nil
        endLanding()
        endPageRun()
        guard let click = followed else { return }
        followed = nil
        if let id = click.entryID { monitor.cancelNavigation(id, reason: reason) }
    }

    /// The one choke point for what the player fetches to render (VAST tag and wrapper URIs: the render's, the Native video
    /// tag's, the Real-mode review's): the macros a fetch may carry, and the fetcher that sends it.
    /// - Before Real mode is confirmed, nothing derived from the pasted request's personal data leaves the Mac: its
    ///   identifiers, address, location and consent strings are unknown and `[DEVICEUA]` is the simulated device's (spec
    ///   review, blocker on 0864bf9).
    /// - A context filled for Real mode comes with a fetcher that sends only while the session is still in Real mode, so no
    ///   later hop of a resolution goes out with the request's values after leaving it.
    func contentResolution(for candidate: AdCandidate, input: ParsedInput, fetcher: MonitorVASTFetcher)
        -> (context: MacroContext, fetcher: any VASTFetcher) {
        let context = macroContext(for: candidate, input: input, adIndex: nil)
        guard monitor.mode == .real else { return (context.withoutRequestIdentifiers(), fetcher) }
        return (context, RealModeOnlyVASTFetcher(base: fetcher) { [weak self] in await self?.isInRealMode() ?? false })
    }

    private func isInRealMode() -> Bool { monitor.mode == .real }

    /// Leaving Real mode stops everything Real mode started (as Reset does): a render still being prepared — its VAST
    /// resolution may have later hops to fetch with the request's values — is stopped; render again in the new mode.
    private func stopRenderStartedInRealMode() {
        guard case .preparing = phase else { return }
        startGeneration()
        phase = .idle
        log(Self.notRenderedLabel, origin: "simulator", outcome: .notRendered("Real mode ended before the ad was ready: render again in this mode"))
    }

    func macroContext(for candidate: AdCandidate, input: ParsedInput, adIndex: Int?, lossReason: Int = LossReason.bidWon.code) -> MacroContext {
        macros.context(candidate: candidate, input: input, device: device, playerSize: adSize, transactionID: transactionID,
                       playhead: playback[adIndex ?? currentAdIndex]?.playhead, lossCode: lossReason,
                       assetURI: playback[adIndex ?? currentAdIndex]?.assetURI, openMeasurement: openMeasurement)
    }

    // MARK: Viewability timers

    /// Fires every viewability timer that has completed (the timer task calls this at each deadline; tests call it after
    /// moving the clock).
    func settleViewability() {
        guard phase == .ready else { return }
        deliver(viewability.advance(to: clock.now()), origin: "viewability")
        scheduleViewabilityTimer()
    }

    private func scheduleViewabilityTimer() {
        viewabilityTimer?.cancel()
        guard phase == .ready, let deadline = viewability.nextDeadline else { return }
        let delay = max(0, deadline - clock.now())
        let token = generation
        viewabilityTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay) + .milliseconds(5)) } catch { return }
            guard let self, self.generation == token else { return }
            self.settleViewability()
        }
    }

    /// Progress (0…1) of a display viewability timer, for the simulator's readout.
    func viewabilityProgress(of level: ViewabilityLevel) -> Double {
        viewability.displayProgress(of: level, at: clock.now())
    }

    func hasFired(_ event: AdLifecycleEvent) -> Bool { gate.hasFired(event) }

    // MARK: Playback (renderer)

    /// The player's state, about 4 Hz and on every play / pause / seek / end: `[ADPLAYHEAD]` and the video viewability
    /// timers. Reports with a negative ad index or a non-finite playhead are ignored.
    func playbackChanged(_ status: PlaybackStatus) {
        guard phase == .ready, status.adIndex >= 0, status.playhead.isFinite, status.playhead >= 0 else { return }
        playback[status.adIndex] = status
        currentAdIndex = status.adIndex
        deliver(viewability.playback(adIndex: status.adIndex, isPlaying: status.isPlaying, at: clock.now()), origin: "viewability")
        scheduleViewabilityTimer()
    }

    // MARK: Renderer services

    /// A destination only the creative knows (`mraid.open`, `window.open`, an anchor): its URL is in the markup, so its
    /// parent is the request that delivered the markup (`nil` for inline adm), never the click tracker.
    func navigate(to url: String, trigger: String, source: String) {
        guard phase == .ready else { return }
        let row = reserveNavigation(trigger)
        settle(row, recordNavigation(url: url, trigger: trigger, source: source, parentID: prepared?.markupEntryID))
    }

    /// A destination a VAST companion's own document opened (HTML / iframe / script companions): its URL is in ad
    /// `vastAdIndex`'s inline document, so its parent is the hop that delivered that document — the parent of the ad's
    /// media and companion loads. An index outside the bid's VAST is refused.
    func navigate(to url: String, trigger: String, source: String, vastAdIndex: Int) {
        guard phase == .ready, let prepared else { return }
        guard let vast = prepared.vast, vastAdIndex >= 0, let ad = vast.ads[safe: vastAdIndex] else {
            log(trigger, origin: "renderer", outcome: .ignored("no ad \(vastAdIndex &+ 1) in the bid's VAST"))
            return
        }
        let parent = ad.origin.last.flatMap { vast.chain[safe: $0.hop]?.requestID }
        let row = reserveNavigation(trigger)
        settle(row, recordNavigation(url: url, trigger: trigger, source: source, parentID: parent))
    }

    func fetchContent(_ url: String, trigger: String, source: String) async throws -> Data {
        try await monitor.fetchContent(url, category: .content, trigger: trigger, source: source, parentID: prepared?.markupEntryID,
                                       userAgent: device.userAgent).data
    }

    /// A Native video asset's VAST (the host requirement): resolved through the monitor (`MonitorVASTFetcher`), so every
    /// wrapper hop is a content entry under the markup's entry, and remembered for the asset's `.video(e, adIndex:)`
    /// events. Concurrent and repeated calls for the same source share one resolution and its follow-ups.
    func resolveVAST(_ source: VASTSource) async -> ResolvedVAST {
        guard phase == .ready, let prepared else { return ResolvedVAST() }
        if let pending = nativeVideoResolution, pending.source == source { return await pending.task.value }
        let token = generation
        let parent = prepared.markupEntryID
        let label = sourceRoot(prepared.candidate) + " › native video"
        let fetch = contentResolution(for: prepared.candidate, input: renderInput,
                                      fetcher: MonitorVASTFetcher(monitor: monitor, userAgent: device.userAgent, source: label, rootParentID: parent,
                                                                  resolving: source))
        let resolve = services.resolveVAST
        let task = Task { await resolve(source, fetch.fetcher, parent, fetch.context) }
        nativeVideoResolution = (source, task)
        let resolved = await task.value
        guard token == generation, phase == .ready else { return resolved }
        nativeVideoVAST = resolved
        renderIssues += resolved.issues + RequestRules.nativeVideoIssues(resolved, source: source, native: prepared.native,
                                                                         candidate: prepared.candidate, request: renderInput.request)
        openMeasurementHub?.addResources(TrackingPlan.vastVerificationResources(adIndex: 0, candidate: prepared.candidate,
                                                                                native: prepared.native, vast: resolved), key: 0)
        resolutionFollowUps(resolved, candidate: prepared.candidate, input: renderInput, source: label)
        expectEvents()
        return resolved
    }

    /// The renderer console (MRAID bridge, VAST player, Native, HTML); the oldest lines go beyond `consoleCapacity`.
    func rendererLog(_ entry: RendererLogEntry) {
        consoleSequence &+= 1
        console.append(ConsoleLine(id: consoleSequence, entry: entry))
        if console.count > Self.consoleCapacity { console.removeFirst(console.count - Self.consoleCapacity) }
        noteRendererFailure(entry)
    }

    func clearConsole() { console.removeAll() }

    // MARK: Tracking mode

    /// Asks to switch to Real mode: shows the confirmation listing the tracker hosts of the bid it would act on. The mode
    /// does not change until `confirmRealMode(_:)`.
    func requestRealMode() {
        guard monitor.mode != .real else { return }
        realModeConfirmation = RealModeConfirmation(target: realModeTarget())
        reviewNativeVideoIfNeeded()
    }

    /// The Native ad Real mode would be confirmed for: the one on the device, else the inspected one.
    private var realModeNative: NativeAd? {
        let candidate = realModeCandidate
        if candidate != nil, candidate?.id == prepared?.candidate.id { return prepared?.native }
        return candidate?.id == selectedCandidateID ? inspectedNative : nil
    }

    /// Resolves the Native video tag of the bid under review once, then re-prompts with its trackers.
    private func reviewNativeVideoIfNeeded() {
        guard realModeConfirmation != nil, let candidateID = realModeCandidate?.id, let native = realModeNative,
              let source = native.assets.lazy.compactMap(\.vastSource).first, case .url = source else { return }
        if candidateID == prepared?.candidate.id, nativeVideoVAST != nil { return }
        if let reviewed = reviewedNativeVideo, reviewed.candidateID == candidateID, reviewed.revision == inputRevision, reviewed.source == source {
            return
        }
        let revision = inputRevision
        reviewedNativeVideo = (candidateID, revision, source, nil)
        let parent = candidateID == prepared?.candidate.id ? prepared?.markupEntryID : nil
        let reviewFetcher = MonitorVASTFetcher(monitor: monitor, userAgent: device.userAgent,
                                               source: "bid \(candidateID) › native video (Real-mode review)", rootParentID: parent,
                                               resolving: source)
        let fetch: (context: MacroContext, fetcher: any VASTFetcher) = realModeCandidate.map {
            contentResolution(for: $0, input: parsed, fetcher: reviewFetcher)
        } ?? (MacroContext(), reviewFetcher)
        let resolve = services.resolveVAST
        Task { [weak self] in
            let resolved = await resolve(source, fetch.fetcher, parent, fetch.context)
            guard let self, let pending = self.reviewedNativeVideo, pending.candidateID == candidateID, pending.revision == revision,
                  pending.source == source else { return }
            self.reviewedNativeVideo = (candidateID, revision, source, resolved)
            self.refreshRealModeConfirmation()
        }
    }

    /// The bid Real mode is confirmed for: the one on the device while it is the selected bid, else the selected bid.
    private var realModeCandidate: AdCandidate? {
        if let prepared, prepared.candidate.id == selectedCandidateID { return prepared.candidate }
        return selectedCandidate
    }

    /// The snapshot a confirmation shows and acts on.
    private func realModeTarget() -> RealModeTarget {
        let candidate = realModeCandidate
        let onDevice = candidate != nil && candidate?.id == prepared?.candidate.id
        let native = realModeNative
        let resolved = onDevice ? prepared?.vast : nil
        let documents = (resolved == nil && candidate?.id == selectedCandidateID) ? [inspectedVAST].compactMap { $0 } : []
        let reviewed = reviewedNativeVideo.flatMap { $0.candidateID == candidate?.id && $0.revision == inputRevision ? $0.resolved : nil }
        let nativeVideo = (onDevice ? nativeVideoVAST : nil) ?? reviewed
        let summary = TrackerHosts.summary(candidate: candidate, native: native, vastDocuments: documents, resolved: resolved,
                                           nativeVideo: nativeVideo, openMeasurement: openMeasurement)
        return RealModeTarget(candidateID: candidate?.id, bidLabel: candidate.map { "bid \($0.bidID)" + ($0.seat.map { " · seat \($0)" } ?? "") },
                              summary: summary, inputRevision: inputRevision, generation: generation, deviceID: device.id,
                              placement: placement, landscape: landscape, folded: folded, spanned: spanned,
                              sentNotices: candidate.flatMap { candidate in
                                  let auction = auctionKey(candidate, input: parsed)
                                  return replays.sentNotices(auction: auction.key, auctionID: auction.auctionID)
                              })
    }

    /// A shown confirmation always describes the current target: anything that changed it re-prompts with a new snapshot.
    private func refreshRealModeConfirmation() {
        guard let shown = realModeConfirmation else { return }
        let target = realModeTarget()
        defer { reviewNativeVideoIfNeeded() }
        guard target != shown.target else { return }
        realModeConfirmation = RealModeConfirmation(target: target)
        log("Real mode: what would be confirmed changed; confirm the new list", origin: "mode", outcome: .ignored("re-prompted"))
    }

    /// Enters Real mode, only with the confirmation currently shown and only if it still describes the current target.
    /// The ad of another bid on the device is removed (nothing unlisted can send); a bid waiting for its win notice to
    /// deliver the markup is rendered now — exactly the confirmed one.
    func confirmRealMode(_ confirmation: RealModeConfirmation) {
        guard realModeConfirmation?.id == confirmation.id else { return }
        guard confirmation.target == realModeTarget() else {
            refreshRealModeConfirmation()
            return
        }
        realModeConfirmation = nil
        followConfirmation = nil
        let anotherBidOnTheDevice = prepared.map { $0.candidate.id != confirmation.target.candidateID } ?? false
        monitor.mode = .real
        log("Real mode on: trackers are sent", origin: "mode", outcome: .note)
        if anotherBidOnTheDevice {
            reset()
        } else if case .needsRealMode = phase {
            render()
        }
    }

    func cancelRealMode() {
        realModeConfirmation = nil
    }

    /// The content hosts the current render contacted (the VAST tag and wrappers, images, media, markup by reference):
    /// they see the device's requests in Simulated mode too.
    var contactedContentHosts: [TrackerHosts.Host] {
        let entries = monitor.liveEntries
        // A log cleared or trimmed past the render's start has only what came after it.
        let start = renderStartEntryID.flatMap { id in entries.lastIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        return TrackerHosts.contentHosts(Array(entries[start...]))
    }

    /// The toolbar's mode: Offline, Simulated or Real.
    var sessionMode: SessionMode { SessionMode(monitor) }

    /// Switches to `mode`: Real only asks (`requestRealMode`).
    func choose(_ mode: SessionMode) {
        switch mode {
        case .offline: useOfflineMode()
        case .simulated: useSimulatedMode()
        case .real: requestRealMode()
        }
    }

    /// Offline: Simulated tracking, and no content from the network — only `data:` URLs and built-in samples load. Ends
    /// Real mode at once, and cancels every request in flight, content included.
    func useOfflineMode() {
        realModeConfirmation = nil
        followConfirmation = nil
        guard !monitor.offline else { return }
        stopPage(reason: "the session went Offline")
        let wasReal = monitor.mode == .real
        monitor.offline = true
        if wasReal { stopRenderStartedInRealMode() }
        endScriptTrackers()
        endCreativesNetwork()
        openMeasurementHub?.stopScripts(reason: Self.realModeEndedBeforeLoad)
        log("Offline: nothing is loaded or sent; only data: URLs and built-in samples", origin: "mode", outcome: .note)
    }

    func adopt(_ creative: CreativeWebController) {
        guard monitor.mode == .real else {
            creative.endNetwork()
            return
        }
        networkedCreatives.add(creative)
    }

    /// No page of an ad uses the network any more: each is emptied now, and the sandboxed one takes its place.
    private func endCreativesNetwork() {
        let creatives = networkedCreatives.allObjects
        networkedCreatives.removeAllObjects()
        for creative in creatives { creative.endNetwork() }
    }

    func adopt(_ injector: ScriptTrackerInjector) {
        trackerInjectors.add(injector)
    }

    /// No script tracker runs any more: the list empties and every injector's web views are torn down now.
    private func endScriptTrackers() {
        scriptTrackers = []
        let injectors = trackerInjectors.allObjects
        trackerInjectors.removeAllObjects()
        for injector in injectors { injector.teardown() }
    }

    func useSimulatedMode() {
        realModeConfirmation = nil
        if monitor.offline {
            monitor.offline = false
            log("Simulated mode: trackers are recorded, not sent; content loads from the markup's URLs", origin: "mode", outcome: .note)
            return
        }
        guard monitor.mode != .simulated else { return }
        stopPage(reason: "Real mode ended")
        monitor.mode = .simulated
        stopRenderStartedInRealMode()
        endScriptTrackers()
        endCreativesNetwork()
        openMeasurementHub?.stopScripts(reason: Self.realModeEndedBeforeLoad)
        log("Simulated mode: trackers are recorded, not sent", origin: "mode", outcome: .note)
    }

    // MARK: Open Measurement

    /// Why a verification script still loading is dropped when Real mode ends.
    nonisolated static let realModeEndedBeforeLoad = "Real mode ended before the verification script loaded"
    /// Why the scripts of a render go when a new one starts.
    nonisolated static let renderEndedBeforeLoad = "The ad was removed (a new render or Reset) before the verification script loaded"

    /// The ad's OM geometry now: the simulator's own exposed fraction, where the placement draws the ad, what hides it.
    var openMeasurementGeometry: OMGeometry {
        OMGeometryReader.geometry(omGeometryInputs)
    }

    private var omGeometryInputs: OMGeometryReader.Inputs {
        OMGeometryReader.Inputs(placement: placement, layout: layout, adSize: adSize, bannerPosition: bannerPosition, feed: feedGeometry,
                                feedOffset: feedOffset, exposedFraction: exposedFraction, foreground: foreground,
                                isBackgrounded: interruption != nil)
    }

    /// The OM side of a render that just became ready: VAST (a session per pod ad), Native, HTML; none for an image banner
    /// or while Open Measurement is off.
    private func makeOpenMeasurementHub(_ prepared: PreparedAd, input: ParsedInput) -> OpenMeasurementHub? {
        guard openMeasurement else { return nil }
        let candidate = prepared.candidate
        let request = input.request
        let environment = OMEnvironment(partner: request?.omidPartner ?? .simulator, appID: request?.appBundle ?? placement.simulatedAppBundle,
                                        device: device, contentURL: request?.contentURL)
        let kind: OMRenderSessions.Kind
        let resources: OpenMeasurementHub.Resources
        if let vast = prepared.vast {
            let position: OMVideoPosition = placement == .ctvInstream ? .preroll : .standalone
            kind = .vast(creativeType: candidate.format == .audio ? .audio : .video, ads: vast.ads.map { OMVideoProperties(ad: $0, position: position) })
            resources = { TrackingPlan.vastVerificationResources(adIndex: $0, candidate: candidate, native: nil, vast: vast) }
        } else if let native = prepared.native {
            let video = native.assets.contains { $0.vastSource != nil }
                ? OMVideoProperties(skippable: false, skipOffset: nil, autoPlay: true, position: .standalone) : nil
            kind = .display(adSessionType: .native, creativeType: video == nil ? .nativeDisplay : .video, video: video)
            let options = TrackingPlan.Options(markupRequestID: prepared.markupEntryID)
            resources = { $0 == 0 ? TrackingPlan.nativeVerificationResources(candidate: candidate, native: native, options: options) : [] }
        } else if case .html = prepared.deviceMarkup ?? candidate.markup {
            kind = .display(adSessionType: .html, creativeType: .htmlDisplay, video: nil)
            resources = { _ in [] }
        } else {
            return nil
        }
        let host = rendererHost
        let makeRunner = makeOMRunner
        return OpenMeasurementHub(host: host, sessions: OMRenderSessions(kind: kind, environment: environment, geometry: openMeasurementGeometry),
                                  resources: resources, makeRunner: { makeRunner(host) })
    }

    /// What the player knows for an event's OM payload (its ad's last playback status).
    private func omPlayback(for event: AdLifecycleEvent) -> OMPlayback? {
        guard case let .video(_, adIndex) = event, let status = playback[adIndex] else { return nil }
        return OMPlayback(duration: status.duration, muted: status.isMuted)
    }

    /// The render ends: its sessions finish and its scripts go at once (as script trackers do).
    private func endOpenMeasurement() {
        guard let hub = openMeasurementHub else { return }
        openMeasurementHub = nil
        hub.end()
        hub.stopScripts(reason: Self.renderEndedBeforeLoad)
    }

    private func openMeasurementChanged() {
        log(openMeasurement ? "Open Measurement on: verification scripts run in Real mode" : "Open Measurement off: verificationNotExecuted (reason 2)",
            origin: "mode", outcome: .note)
        refreshRealModeConfirmation()
        impressionContextChanged()
    }

    /// A verification script of the ad was not executed (the hub): its `verificationNotExecuted` with `reason`, once.
    func verificationScriptFailed(adIndex: Int, verificationIndex: Int, reason: VASTVerificationFailure) {
        handle(.verificationNotExecuted(adIndex: adIndex, verificationIndex: verificationIndex, reason: reason), origin: "OM")
    }

    /// A network source of the current play (the replay suffix applied).
    func networkSource(_ source: String) -> String {
        guard let prepared else { return source }
        return AuctionReplays.source(source, candidateID: prepared.candidate.id, replay: replay)
    }

    // MARK: Log

    func clearLifecycleLog() { timeline.clear() }
}

/// Inline banner anchoring in the mock news app.
enum BannerPosition: String, CaseIterable, Identifiable, Sendable {
    case top = "Top"
    case bottom = "Bottom"
    var id: String { rawValue }
}

/// The Real-mode confirmation: the hosts trackers would go to.
/// The confirmation before Real mode: an immutable snapshot of what the user is shown and what confirming acts on.
struct RealModeConfirmation: Identifiable, Equatable, Sendable {
    let id = UUID()
    let target: RealModeTarget
    var bidLabel: String? { target.bidLabel }
    var summary: TrackerHosts.Summary { target.summary }
}

/// What a Real-mode confirmation covers: the bid (its label and exact host list), the render generation, the device and
/// placement. Confirming acts on exactly this; anything that differs re-prompts (safety review).
struct RealModeTarget: Equatable, Sendable {
    var candidateID: String?
    var bidLabel: String?
    var summary: TrackerHosts.Summary
    var inputRevision: Int
    var generation: Int
    var deviceID: String
    var placement: Placement
    var landscape: Bool
    var folded: Bool
    var spanned: Bool
    /// Notices of this bid's auction already sent this session (sending again may double-count at the DSP).
    var sentNotices: AuctionReplays.SentNotices? = nil
}

/// One line of the renderer console, numbered in arrival order.
struct ConsoleLine: Identifiable, Equatable, Sendable {
    let id: Int
    let entry: RendererLogEntry
}

/// The fetcher of a resolution whose macros were filled for Real mode: each fetch goes out only while the session is still
/// in Real mode; after leaving it the resolution stops (no hop carries the request's values in Simulated or Offline mode).
struct RealModeOnlyVASTFetcher: VASTFetcher {
    struct RealModeEnded: Error, LocalizedError {
        var errorDescription: String? { "Real mode ended: the rest of the wrapper chain is not fetched with Real-mode values." }
    }

    let base: MonitorVASTFetcher
    let isRealMode: @Sendable () async -> Bool

    func fetchVAST(_ url: String, parentRequestID: UUID?) async throws -> (body: String, requestID: UUID?) {
        try await fetchVAST(url, template: url, parentRequestID: parentRequestID)
    }

    func fetchVAST(_ url: String, template: String, parentRequestID: UUID?) async throws -> (body: String, requestID: UUID?) {
        guard await isRealMode() else { throw RealModeEnded() }
        return try await base.fetchVAST(url, template: template, parentRequestID: parentRequestID)
    }
}
