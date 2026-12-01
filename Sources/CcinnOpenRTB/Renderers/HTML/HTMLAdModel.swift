import CcinnOpenRTBKit
import Foundation
import Observation
import RTBKit

/// Drives one HTML creative (with the MRAID container) and maps what it does to lifecycle events:
/// - `.rendered` once, when the document finished loading;
/// - a click-through (user-gesture navigation, `window.open`, `target=_blank`, `mraid.open`) → `.click(assetID: nil)`, then
///   `host.navigate` (the tracking plan cannot know the URL); none on devices without click-through;
/// - MRAID `hidden` (the creative's `close()` / `unload()`, or the container's close) → `.closed` once;
/// - `expand` / `resize` / custom close are state the view draws;
/// - with Open Measurement on, the OM service is injected and the creative's web view gets its session's events.
@MainActor
@Observable
final class HTMLAdModel {
    enum Status: Equatable {
        case loading, ready
        case failed(String)
    }

    /// What decides a (re)load of the document. Not the device's geometry or the share in view: those are told to the
    /// running page (`follow`), as on a phone — a reload would lose its state and request its pixels again.
    struct LoadKey: Equatable {
        var markup: String
        var blocksNetwork: Bool
        var placement: Placement
        var publisherAppBundle: String?
        var generation: Int
    }

    private(set) var status: Status = .loading
    private(set) var mraidState = "loading"
    private(set) var customClose = false
    /// Where the creative is drawn.
    enum Presentation: Equatable {
        case slot
        /// Over the app, where it asked to be; relative to the max-size area, as MRAID's positions are.
        case resized(MRAIDRect)
        /// Over the whole app, at the expanded size (the max size, or the expand properties').
        case expanded(MRAIDRect)
    }

    private(set) var presentation: Presentation = .slot
    var isExpanded: Bool { if case .expanded = presentation { true } else { false } }
    private(set) var isClosed = false

    @ObservationIgnored let controller: CreativeWebController
    @ObservationIgnored private weak var host: (any AdRenderingHost)?
    @ObservationIgnored private var loadKey: LoadKey?
    @ObservationIgnored private var renderedReported = false
    @ObservationIgnored private var allowsClickThrough = true
    @ObservationIgnored private var isInterstitial = false
    @ObservationIgnored private var forcedOrientation: ForcedOrientation?
    @ObservationIgnored private var source = "creative"
    @ObservationIgnored private(set) var isTornDown = false

    init(host: any AdRenderingHost) {
        self.host = host
        controller = CreativeWebController(host: host)
        controller.onEvent = { [weak self] event in self?.handle(event) }
    }

    /// Whether the creative's own network is blocked now: everywhere but Real mode. Nothing lifts it in Simulated mode —
    /// an HTML creative's own pixels are trackers.
    static func blocksNetwork(_ monitor: NetworkMonitor) -> Bool {
        monitor.mode != .real
    }

    static func loadKey(markup: String, request: RenderRequest, blocksNetwork: Bool) -> LoadKey {
        LoadKey(markup: markup, blocksNetwork: blocksNetwork, placement: request.placement,
                publisherAppBundle: request.publisherAppBundle, generation: request.generation)
    }

    /// Loads the creative, or reloads it when its `LoadKey` changed.
    func load(markup: String, request: RenderRequest, blocksNetwork: Bool) {
        guard !isTornDown else { return }
        let key = Self.loadKey(markup: markup, request: request, blocksNetwork: blocksNetwork)
        guard key != loadKey else { return }
        let reload = loadKey != nil
        loadKey = key
        allowsClickThrough = request.allowsClickThrough
        source = request.sourceRoot + " › adm"
        isInterstitial = MRAIDEnvironment.isInterstitial(request.placement)
        forcedOrientation = nil
        status = .loading
        mraidState = "loading"
        customClose = false
        presentation = .slot
        if reload { log(.info, "Reloading the creative (markup, sandbox or placement changed)") }
        if blocksNetwork {
            log(.info, "Simulated mode: the creative's own network is blocked; attempts are recorded as blocked")
        }
        let environment = MRAIDEnvironment(request: request)
        // Open Measurement on: the OM service is in the creative's web view, so its own verification scripts find it.
        let openMeasurement = host?.openMeasurement
        controller.load(CreativeWebController.Content(document: HTMLDocumentBuilder.document(for: markup), mraid: environment,
                                                      screen: environment.screen(on: request.device), blocksNetwork: blocksNetwork, disableScroll: environment.disableScroll,
                                                      networkParentID: request.markupRequestID, source: source,
                                                      openMeasurement: openMeasurement == nil ? nil : OMServiceConfiguration()))
        openMeasurement?.attachCreative(controller)
    }

    /// The device scrolled, turned, folded or spanned around the creative: it is told, and runs on.
    func follow(_ request: RenderRequest) {
        guard !isTornDown else { return }
        let environment = MRAIDEnvironment(request: request)
        controller.updateScreen(environment.screen(on: request.device))
        controller.updateGeometry(environment.geometry)
        controller.updateExposure(environment.exposedPercentage)
        controller.setHidden(request.covered)
    }

    /// The container's close (chrome X, the expanded view's close): MRAID goes back to `default` from expanded / resized,
    /// to `hidden` otherwise. A full-screen ad is closed at once, whatever the page does.
    func containerClose(fullscreen: Bool) {
        if isExpanded || mraidState == "resized" {
            controller.containerClose()
            return
        }
        controller.containerClose()
        if fullscreen { markClosed() }
    }

    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        controller.teardown()
    }

    // MARK: Events

    private func handle(_ event: CreativeWebController.Event) {
        guard !isTornDown else { return }
        switch event {
        case .loaded:
            status = .ready
            if !renderedReported {
                renderedReported = true
                host?.report(.rendered)
            }
        case let .failed(message):
            status = .failed(message)
        case let .click(url, trigger):
            clickThrough(url, trigger: "HTML \(trigger)")
        case let .mraidOpen(url):
            clickThrough(url, trigger: "mraid.open")
        case let .mraidState(state, custom, size, origin):
            apply(state: state, customClose: custom, size: size, origin: origin)
        case let .mraidCommand(command):
            perform(command)
        case let .openMeasurement(report):
            host?.openMeasurement?.creativeReported(report)
        }
    }

    private func clickThrough(_ url: String, trigger: String) {
        guard allowsClickThrough else {
            log(.info, "\(trigger) \(url): click-through is disabled on this device")
            return
        }
        host?.report(.click(assetID: nil))
        host?.navigate(to: url, trigger: trigger, source: source)
    }

    private func apply(state: String, customClose custom: Bool, size: MRAIDSize?, origin: MRAIDPoint?) {
        let previous = mraidState
        mraidState = state
        customClose = custom
        let size = size ?? MRAIDSize(width: 320, height: 480), origin = origin ?? MRAIDPoint(x: 0, y: 0)
        let frame = MRAIDRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
        switch state {
        case "expanded":
            presentation = .expanded(frame)
        case "resized":
            presentation = .resized(frame)
            if previous != "resized" {
                log(.info, "Resized to \(Int(size.width))×\(Int(size.height))")
            }
        case "hidden":
            presentation = .slot
            markClosed()
        default:
            presentation = .slot
        }
        if forcedOrientation != nil { applyOrientation() }
    }

    private func perform(_ command: MRAIDCommand) {
        switch command {
        case let .expand(url?):
            log(.warning, "Two-part expand (\(url)) is shown as a one-part expand: the simulator does not load the second document")
        case let .orientation(forced):
            forcedOrientation = forced
            applyOrientation()
        case let .playVideo(url):
            guard allowsClickThrough else { return }
            host?.navigate(to: url, trigger: MRAIDCommand.playVideoTrigger, source: source)
        case .open, .close, .unload, .expand, .resize, .useCustomClose, .other:
            // State changes arrive as `mraidState`; `open` as `mraidOpen`.
            break
        }
    }

    /// The app turns for an interstitial or an expanded ad that asks for it, and back when the ad is neither any more.
    private func applyOrientation() {
        host?.forceOrientation(isInterstitial || isExpanded ? forcedOrientation : nil)
    }

    /// The user shook the device: `devicemotion`, as a gesture of theirs (a creative may open its link for it).
    func shake() {
        guard !isTornDown, !isClosed else { return }
        controller.shake()
    }

    private func markClosed() {
        guard !isClosed else { return }
        isClosed = true
        host?.report(.closed)
    }

    private func log(_ level: RendererLogEntry.Level, _ message: String) {
        host?.rendererLog(RendererLogEntry(.html, level, message))
    }
}
