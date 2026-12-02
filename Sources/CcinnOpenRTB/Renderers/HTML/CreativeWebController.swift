import AppKit
import CcinnOpenRTBKit
import Foundation
import WebKit

/// Owns one creative web view: the sandbox, the injected scripts, the bridge and navigation interception. Used for HTML ads
/// (with MRAID), HTML / iframe companions and script trackers; the owner maps its events to lifecycle events.
///
/// - Non-persistent data store, device User-Agent, no back/forward gestures, no magnification, inspectable.
/// - Simulated mode (`Content.blocksNetwork`): a content rule list blocks every http(s)/ws(s) load before the document is
///   loaded; if the rules cannot be compiled the creative is not loaded at all (fails closed).
/// - Nothing navigates the web view after the document: clicks are reported (`.click`), gesture-less attempts are
///   recorded as auto-redirects, `window.open` never opens a window.
/// - On a touch device the mouse is a finger (`TouchEmulation`): every frame sees touch events, and each tap or swipe
///   is logged.
/// - A page in the in-app browser (`Content.isPage`) is no ad: it may go where `browsing` lets it, and what it loads is
///   recorded as the click's.
/// - Main-actor only; `teardown()` removes the script handlers (they retain their target weakly anyway) and finishes the
///   creative loads still open.
@MainActor
final class CreativeWebController: NSObject {
    nonisolated static let baseURL: URL = {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "ccinn-openrtb.invalid"
        components.path = "/"
        return components.url ?? URL(fileURLWithPath: "/")
    }()

    /// Script-tracker pages (Real mode only): http, so an http tracker is not blocked as mixed content. A creative keeps
    /// the https base: its http scripts are blocked as an app's ATS / cleartext policy would block them.
    nonisolated static let trackerBaseURL: URL = {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "ccinn-openrtb.invalid"
        components.path = "/"
        return components.url ?? URL(fileURLWithPath: "/")
    }()

    struct Content: Equatable {
        /// The full document (see `HTMLDocumentBuilder`).
        var document: String
        /// The MRAID container to inject (`nil`: no MRAID, e.g. companions and script trackers).
        var mraid: MRAIDEnvironment?
        /// The device's screen as it is held; `nil`: upright.
        var screen: CreativeScreen?
        var blocksNetwork: Bool
        var disableScroll: Bool
        /// Network parent of the creative's requests (the markup's entry, when it was fetched).
        var networkParentID: UUID?
        /// Source path for navigations: `bid 0.0 › adm`.
        var source: String
        /// The document's URL (`loadHTMLString` base). The sandbox exempts only `CreativeWebController.baseURL`.
        var baseURL: URL = CreativeWebController.baseURL
        /// The OM service to inject (`OMServiceScript`): Open Measurement is on and this page is an HTML creative or a
        /// verification script's page. `nil`: no service.
        var openMeasurement: OMServiceConfiguration? = nil
        /// The page a click landed on, in the in-app browser: it navigates where `browsing` lets it, has the page's own
        /// background, and its owner ends its network (not `adopt`).
        var isPage = false
    }

    /// Somewhere a page in the in-app browser goes.
    struct BrowserNavigation: Equatable {
        var url: String
        /// A tap or a key just before: the user's own.
        var byUser: Bool
        /// It asked for a window of its own (`target=_blank`, `window.open`): the browser has one tab.
        var newWindow: Bool
    }

    /// Whether a page in the in-app browser may go somewhere: the owner opens what leaves the browser itself.
    var browsing: ((BrowserNavigation) -> Bool)?
    /// The page's own main-frame load in flight, recorded.
    private var pageLoad: UUID?

    enum Event: Equatable {
        /// The document finished loading (once per load).
        case loaded
        case failed(String)
        /// A user click-through (`trigger`: `navigation`, `target=_blank`, `window.open`).
        case click(url: String, trigger: String)
        case mraidOpen(url: String)
        case mraidState(String, customClose: Bool, size: MRAIDSize?, origin: MRAIDPoint? = nil)
        case mraidCommand(MRAIDCommand)
        /// The page's OM service reported a registration, its verification script's outcome or a note (`ready` is handled
        /// here: it releases the events published so far).
        case openMeasurement(OMServiceReport)
    }

    var onEvent: ((Event) -> Void)?
    let webView: WKWebView
    private weak var host: (any AdRenderingHost)?
    private let messageProxy = ScriptMessageProxy()
    private var content: Content?
    private var ledger = CreativeRequestLedger()
    /// The last real click or key press in this web view (seen natively, never reported by the page).
    private var lastGesture: Date?
    private var gestureMonitor: Any?
    private var pressTracker = GesturePressTracker()
    /// This load's secret: every message of the injected scripts carries it; anything else was posted by the page.
    private var bridgeNonce = ""
    private var messageBudget = CreativeWebController.messageCapacity
    private var forgedReported = false
    /// Blocks every load; compiled before a page that may use the network is loaded.
    private var networkSeal: WKContentRuleList?
    private var awaitingInitialLoad = false
    /// The old page is being replaced by an empty one.
    private var emptiesPage = false
    private var initialNavigation: WKNavigation?
    private var controllerName = ""
    /// This load's device global (random), and the screen it was told.
    private var deviceController = ""
    private var screen: CreativeScreen?
    private var isHidden = false
    /// The MRAID geometry and exposure the page has, or gets once its script is there.
    private var geometry: MRAIDGeometry?
    private var exposure = 0.0
    private var loadToken = 0
    private var loadTask: Task<Void, Never>?
    private var tornDown = false
    /// Console lines left for this load: a page can post to the handler directly, bypassing the script's own cap.
    private var logBudget = CreativeWebController.logCapacity
    /// This load's OM service global (random), empty without a service.
    private var omServiceName = ""
    /// The service of this load reported `ready`: published events go straight in.
    private var omReady = false
    /// OM event batches published before the service was ready (JSON arrays), oldest first.
    private var omPending: [String] = []
    /// Batches held at most until the service is ready; beyond, the oldest are dropped (a page that never loads).
    static let omPendingCapacity = 2_000

    static let logCapacity = 2_000
    /// Bridge messages accepted per load (the scripts cap their own reports well below this).
    static let messageCapacity = 20_000

    init(host: any AdRenderingHost) {
        self.host = host
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.suppressesIncrementalRendering = false
        // What pauses an ad is the simulated device, not whether WebKit finds its view in a window just now.
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isFraudulentWebsiteWarningEnabled = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let parentProvider = ParentProvider()
        configuration.setURLSchemeHandler(SampleSchemeHandler(monitor: host.monitor) { parentProvider.parentID }, forURLScheme: SampleURL.scheme)
        webView = WKWebView(frame: .zero, configuration: configuration)
        self.parentProvider = parentProvider
        super.init()
        messageProxy.target = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.customUserAgent = host.device.userAgent
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.allowsLinkPreview = false
        webView.isInspectable = true
        Self.makeTransparent(webView)
        let controller = configuration.userContentController
        controller.add(messageProxy, contentWorld: .page, name: BridgeMessage.handlerName)
        installGestureMonitor()
    }

    /// A real click, release or key press in this web view, seen in the app's event stream (the page cannot synthesise
    /// one). A click-through, `mraid.open` or `mraid.playVideo` needs one within `NavigationClassifier.gestureWindow`.
    private func installGestureMonitor() {
        gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown, .keyDown]) {
            [weak self] event in
            MainActor.assumeIsolated { self?.observe(event) }
            return event
        }
    }

    /// One event of the app's stream (`date`: when it happened; tests pass it). A press in the web view is a gesture, and
    /// so is its release wherever the pointer is then: a creative opens its landing page when a swipe's finger lifts.
    func observe(_ event: NSEvent, at date: Date = Date()) {
        guard !tornDown, let window = webView.window, event.window === window else { return }
        switch event.type {
        case .keyDown:
            if let responder = window.firstResponder as? NSView, responder === webView || responder.isDescendant(of: webView) { noteUserGesture(at: date) }
        case .leftMouseUp:
            if pressTracker.release() { noteUserGesture(at: date) }
        default:
            if pressTracker.press(inside: webView.bounds.contains(webView.convert(event.locationInWindow, from: nil))) { noteUserGesture(at: date) }
        }
    }

    /// Records a user gesture now (the native event monitor; tests stand in for a real click).
    func noteUserGesture(at date: Date = Date()) {
        lastGesture = date
    }

    private var hasRecentGesture: Bool { NavigationClassifier.hasRecentGesture(lastGesture, now: Date()) }

    private let parentProvider: ParentProvider

    // MARK: Loading

    /// Loads (or reloads) the creative: resets the scripts, the sandbox and the request bookkeeping.
    func load(_ content: Content) {
        guard !tornDown else { return }
        loadToken &+= 1
        let token = loadToken
        loadTask?.cancel()
        finishOpenRequests("The creative was reloaded before the load finished")
        // Real mode ended: the page goes now, not when the one that replaces it has its sandbox.
        let losesNetwork = content.blocksNetwork && self.content?.blocksNetwork == false
        self.content = content
        ledger = CreativeRequestLedger()
        logBudget = Self.logCapacity
        parentProvider.parentID = content.networkParentID
        lastGesture = nil
        pressTracker = GesturePressTracker()
        bridgeNonce = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        messageBudget = Self.messageCapacity
        forgedReported = false
        awaitingInitialLoad = false
        initialNavigation = nil
        finishPageLoad(error: "The page was replaced")
        webView.stopLoading()
        Self.setDrawsBackground(webView, content.isPage)
        if losesNetwork {
            emptiesPage = true
            webView.loadHTMLString("", baseURL: nil)
        }

        let userContent = webView.configuration.userContentController
        userContent.removeAllUserScripts()
        userContent.removeAllContentRuleLists()
        userContent.addUserScript(WKUserScript(source: CreativeScripts.instrumentation(nonce: bridgeNonce), injectionTime: .atDocumentStart,
                                               forMainFrameOnly: false, in: .page))
        if let device = host?.device {
            deviceController = "__ccinnDevice_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let held = content.screen ?? CreativeScreen(device: device)
            screen = held
            userContent.addUserScript(WKUserScript(source: CreativeDeviceScript.source(device: device, screen: held, controller: deviceController),
                                                   injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if let device = host?.device, device.maxTouchPoints > 0 {
            userContent.addUserScript(WKUserScript(source: TouchEmulation.script(nonce: bridgeNonce, maxTouchPoints: device.maxTouchPoints),
                                                   injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if let environment = content.mraid {
            controllerName = "__ccinnMRAID_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            geometry = environment.geometry
            exposure = environment.exposedPercentage
            userContent.addUserScript(WKUserScript(source: CreativeScripts.mraid(environment: environment, controller: controllerName, nonce: bridgeNonce),
                                                   injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        } else {
            controllerName = ""
        }
        // The page being replaced has the network no more, also until the new one's sandbox is there.
        if content.blocksNetwork, let networkSeal { userContent.add(networkSeal) }
        if content.blocksNetwork {
            userContent.addUserScript(WKUserScript(source: CreativeScripts.blockWebRTC(nonce: bridgeNonce), injectionTime: .atDocumentStart, forMainFrameOnly: false,
                                                   in: .page))
        }
        if content.disableScroll {
            userContent.addUserScript(WKUserScript(source: CreativeScripts.noScroll, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .page))
        }
        omReady = false
        omPending = []
        if let configuration = content.openMeasurement {
            omServiceName = "__ccinnOM_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            userContent.addUserScript(WKUserScript(source: OMServiceScript.source(nonce: bridgeNonce, serviceName: omServiceName,
                                                                                  configuration: configuration),
                                                   injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        } else {
            omServiceName = ""
        }

        loadTask = Task { [weak self] in
            var lists: [WKContentRuleList] = []
            if let mraidJS = try? await CreativeContentRules.mraidJS() { lists.append(mraidJS) }
            if !content.blocksNetwork {
                // At hand for the moment it may use the network no more (`endNetwork`).
                let seal = try? await CreativeContentRules.blockNetwork()
                self?.networkSeal = seal
            }
            if content.blocksNetwork {
                do {
                    lists.append(try await CreativeContentRules.blockNetwork())
                } catch {
                    guard let self, token == self.loadToken else { return }
                    self.log(.html, .error, "The Simulated-mode sandbox is unavailable (\(error.localizedDescription)); the creative is not loaded")
                    self.onEvent?(.failed("The network sandbox could not be prepared, so the creative was not loaded."))
                    return
                }
            }
            guard let self, token == self.loadToken, !Task.isCancelled, !self.tornDown else { return }
            for list in lists { userContent.add(list) }
            self.awaitingInitialLoad = true
            self.initialNavigation = self.webView.loadHTMLString(content.document, baseURL: content.baseURL)
        }
        if !content.blocksNetwork, !content.isPage { host?.adopt(self) }
    }

    /// MRAID exposure (0…100) from the shell's visible fraction.
    func updateExposure(_ percentage: Double) {
        guard !controllerName.isEmpty, percentage.isFinite else { return }
        exposure = min(100, max(0, percentage))
        callController("update(update)", arguments: ["update": ["exposure": exposure]])
    }

    /// The device turned, folded or spanned: MRAID's sizes and positions, `sizeChange` when the ad's own size changed.
    func updateGeometry(_ next: MRAIDGeometry) {
        guard !controllerName.isEmpty, next != geometry else { return }
        let resizes = geometry.map { $0.defaultPosition.size != next.defaultPosition.size || $0.maxSize != next.maxSize } ?? true
        geometry = next
        callController("setGeometry(geometry)", arguments: ["geometry": next.argument])
        guard resizes else { return }
        endLayoutWait(of: next, token: loadToken, checksLeft: Self.layoutChecks)
    }

    /// The page waits for its viewport; this ends the wait of one that gets another size (or none, off screen). It looks
    /// at the app's own layout, which a busy app does late, a few times before it gives up on it.
    private func endLayoutWait(of geometry: MRAIDGeometry, token: Int, checksLeft: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.layoutCheckInterval) { [weak self] in
            guard let self, self.loadToken == token, self.geometry == geometry, !self.tornDown else { return }
            let wanted = geometry.defaultPosition.size
            // The window's turn to lay out comes after everything else the main thread has to do.
            if !self.hasSize(wanted) { self.webView.window?.contentView?.layoutSubtreeIfNeeded() }
            let size = self.webView.bounds.size, isWanted = self.hasSize(wanted)
            if !isWanted, self.webView.window != nil, checksLeft > 1 {
                self.endLayoutWait(of: geometry, token: token, checksLeft: checksLeft - 1)
            } else {
                self.callController("layoutDone(width, height)", arguments: ["width": size.width, "height": size.height])
            }
        }
    }

    private func hasSize(_ size: MRAIDSize) -> Bool {
        abs(Double(webView.bounds.width) - size.width) <= 1 && abs(Double(webView.bounds.height) - size.height) <= 1
    }

    private static let layoutCheckInterval = 0.5
    private static let layoutChecks = 16

    /// The device turned, folded or spanned: `screen`, its orientation and `orientationchange`.
    func updateScreen(_ next: CreativeScreen) {
        guard !deviceController.isEmpty, next != screen else { return }
        screen = next
        tellScreen(next)
    }

    /// The publisher app is covered (or not any more): the page is hidden, as a web view's is on a phone, and its media
    /// stand still.
    func setHidden(_ hidden: Bool) {
        guard hidden != isHidden, !tornDown else { return }
        isHidden = hidden
        webView.setAllMediaPlaybackSuspended(hidden)
        tellVisibility()
    }

    /// The user shook the device.
    func shake() {
        guard !deviceController.isEmpty, !tornDown else { return }
        noteUserGesture()
        let script = "const device = window[\(JSLiteral.string(deviceController))]; if (device) { device.shake(); }"
        webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page, completionHandler: nil)
    }

    private func tellVisibility() {
        guard !deviceController.isEmpty, !tornDown else { return }
        let script = "const device = window[\(JSLiteral.string(deviceController))]; if (device) { device.setHidden(hidden); }"
        webView.callAsyncJavaScript(script, arguments: ["hidden": isHidden], in: nil, in: .page, completionHandler: nil)
    }

    private func tellScreen(_ screen: CreativeScreen) {
        guard !tornDown else { return }
        let script = "const device = window[\(JSLiteral.string(deviceController))]; if (device) { device.turn(screen); }"
        webView.callAsyncJavaScript(script, arguments: ["screen": screen.argument], in: nil, in: .page, completionHandler: nil)
    }

    /// What changed while the document loaded (its script answers only from the document's start), then `ready`.
    private func becomeReady() {
        if let screen { tellScreen(screen) }
        if isHidden { tellVisibility() }
        if let geometry { callController("setGeometry(geometry)", arguments: ["geometry": geometry.argument]) }
        callController("update(update)", arguments: ["update": ["exposure": exposure]])
        callController("ready()")
    }

    /// Publishes OM events (a JSON array of `{adSessionId, timestamp, type, data}`) to the page's service: at once when it
    /// is ready, else when it reports `ready`. Nothing without a service.
    func publishOpenMeasurement(_ json: String) {
        guard !omServiceName.isEmpty, !tornDown else { return }
        guard omReady else {
            omPending.append(json)
            if omPending.count > Self.omPendingCapacity { omPending.removeFirst(omPending.count - Self.omPendingCapacity) }
            return
        }
        callService(json)
    }

    private func callService(_ json: String) {
        let script = "const service = window[name]; if (service) { service.publish(json); }"
        webView.callAsyncJavaScript(script, arguments: ["name": omServiceName, "json": json], in: nil, in: .page, completionHandler: nil)
    }

    /// The container's own close control (chrome X, expanded-state close).
    func containerClose() {
        callController("containerClose()")
    }

    /// The page may use the network no more: whatever it still asks for is blocked from now on, and it goes. A page that is
    /// about to be loaded is not.
    func endNetwork() {
        guard !tornDown, content?.blocksNetwork == false else { return }
        loadToken &+= 1
        loadTask?.cancel()
        loadTask = nil
        awaitingInitialLoad = false
        initialNavigation = nil
        if let networkSeal { webView.configuration.userContentController.add(networkSeal) }
        webView.stopLoading()
        emptiesPage = true
        webView.loadHTMLString("", baseURL: nil)
    }

    func teardown() {
        guard !tornDown else { return }
        finishPageLoad(error: "The browser was closed")
        browsing = nil
        tornDown = true
        loadToken &+= 1
        loadTask?.cancel()
        loadTask = nil
        finishOpenRequests("The creative was removed before the load finished")
        onEvent = nil
        webView.stopLoading()
        // The page goes now, not when the web view is released: its scripts and timers stop at once (safety review B1).
        // The content rule lists stay with the web view, so nothing it had queued gets out unblocked.
        webView.loadHTMLString("", baseURL: nil)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        let userContent = webView.configuration.userContentController
        userContent.removeAllScriptMessageHandlers()
        userContent.removeAllUserScripts()
        messageProxy.target = nil
        if let gestureMonitor { NSEvent.removeMonitor(gestureMonitor) }
        gestureMonitor = nil
    }

    /// Runs `body` with the MRAID controller bound to `controller` (the page world); errors are ignored.
    private func callController(_ body: String, arguments: [String: Any] = [:]) {
        guard !controllerName.isEmpty, !tornDown else { return }
        let script = "const controller = window[\(JSLiteral.string(controllerName))]; if (controller) { controller.\(body); }"
        webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page, completionHandler: nil)
    }

    // MARK: Bridge

    fileprivate func receive(_ message: WKScriptMessage) {
        guard !tornDown else { return }
        // Only the injected scripts know this load's secret: a message without it was posted by the page (safety review).
        guard let body = message.body as? [String: Any], !bridgeNonce.isEmpty, body[BridgeMessage.nonceKey] as? String == bridgeNonce else {
            reportForgedMessage()
            return
        }
        guard messageBudget > 0 else { return }
        messageBudget -= 1
        if messageBudget == 0 { log(.html, .warning, "The creative posted more than \(Self.messageCapacity) bridge messages; further ones are ignored") }
        guard let bridge = BridgeMessage.decode(body) else { return }
        let isMainFrame = message.frameInfo.isMainFrame
        switch bridge {
        case let .mraid(command, description):
            guard isMainFrame else { return }
            log(.mraid, .info, description)
            switch command {
            case let .open(url):
                guard hasRecentGesture else { return blockWithoutGesture(url, trigger: "mraid.open") }
                onEvent?(.mraidOpen(url: url))
            case let .playVideo(url):
                guard hasRecentGesture else { return blockWithoutGesture(url, trigger: "mraid.playVideo") }
                onEvent?(.mraidCommand(command))
            case .other: break
            default: onEvent?(.mraidCommand(command))
            }
        case let .mraidError(message, action):
            guard isMainFrame else { return }
            log(.mraid, .warning, "error event: \(message)" + (action.isEmpty ? "" : " (\(action))"))
        case let .mraidState(state, customClose, size, origin):
            guard isMainFrame else { return }
            onEvent?(.mraidState(state, customClose: customClose, size: size, origin: origin))
        case let .network(network):
            handle(network)
        case let .windowOpen(url):
            navigationAttempt(NavigationFacts(url: url, isMainFrame: isMainFrame, targetsNewWindow: true, isInitialDocument: false),
                              trigger: "window.open")
        case let .console(level, text):
            let mapped: RendererLogEntry.Level = switch level {
            case "error": .error
            case "warn": .warning
            default: .info
            }
            log(.html, mapped, "console.\(level): \(text)")
        case let .touch(gesture):
            log(.touch, .info, gesture.logLine)
        case let .openMeasurement(report):
            guard isMainFrame, !omServiceName.isEmpty else { return }
            if report == .ready {
                guard !omReady else { return }
                omReady = true
                let pending = omPending
                omPending = []
                for json in pending { callService(json) }
            } else {
                onEvent?(.openMeasurement(report))
            }
        }
    }

    private func handle(_ message: CreativeNetworkMessage) {
        guard let host, let content else { return }
        let monitor = host.monitor
        let parentID = content.networkParentID
        let isPage = content.isPage
        let record: CreativeRequestLedger.Record = { url, kind, blocked in
            isPage ? monitor.recordCreativeRequest(url: url, kind: kind, blocked: blocked, parentID: parentID, category: .navigation,
                                                   source: Self.pageSource, note: "Loaded by the page in the in-app browser")
                : monitor.recordCreativeRequest(url: url, kind: kind, blocked: blocked, parentID: parentID)
        }
        switch message {
        case let .start(rid, url, kind):
            if ledger.start(rid: rid, url: url, kind: kind, blocked: content.blocksNetwork, record: record) == .overflow { logOverflow() }
        case let .end(rid, status, bytes, error):
            let url = ledger.openURL(rid: rid)
            if let id = ledger.end(rid: rid) {
                let explained = error.map { Self.explain($0, url: url, page: content.baseURL) }
                monitor.finishRendererLoad(id, status: status, error: explained, responseBytes: bytes)
            }
        case let .timing(url, kind, status, bytes):
            switch ledger.timing(url: url, kind: kind, blocked: content.blocksNetwork, record: record) {
            case let .recorded(id): monitor.finishRendererLoad(id, status: status ?? 200, responseBytes: bytes)
            case .overflow: logOverflow()
            case .ignored: break
            }
        case .overflow:
            logOverflow()
        }
    }

    /// A failed http load from an https page was blocked as mixed content; say so (the page only sees "load error").
    nonisolated static func explain(_ error: String, url: String?, page: URL) -> String {
        guard page.scheme == "https", let url, URLText.scheme(url)?.lowercased() == "http" else { return error }
        return error + " (http content in an https page is blocked as mixed content, as an app's ATS / cleartext policy would)"
    }

    private func logOverflow() {
        log(.html, .warning, "The creative made more than \(CreativeRequestLedger.defaultCapacity) requests; further ones are not recorded")
    }

    private func finishOpenRequests(_ reason: String) {
        guard let monitor = host?.monitor else { return }
        for id in ledger.drainOpen() { monitor.finishRendererLoad(id, error: reason) }
    }

    private func reportForgedMessage() {
        guard !forgedReported else { return }
        forgedReported = true
        log(.html, .warning, "A message to the ad container did not come from its scripts (forged by the page): dropped")
    }

    /// `mraid.open` / `mraid.playVideo` without a user gesture: an auto-redirect, recorded and not followed (MRAID 3.0
    /// §5: these respond to a user interaction), as for `window.open`.
    private func blockWithoutGesture(_ url: String, trigger: String) {
        log(.mraid, .warning, "\(trigger) without a user gesture blocked: \(url)")
        host?.monitor.recordNavigation(url: url, trigger: "auto-redirect blocked (\(trigger), no user gesture)", source: content?.source ?? "creative",
                                       parentID: content?.networkParentID)
    }

    /// A navigation the creative attempted (main frame, new window, `window.open`).
    private func navigationAttempt(_ facts: NavigationFacts, trigger: String) {
        switch NavigationClassifier.decide(facts, lastGesture: lastGesture, now: Date()) {
        case .allow, .ignore:
            break
        case let .click(url):
            log(.html, .info, "Click-through (\(trigger)): \(url)")
            onEvent?(.click(url: url, trigger: trigger))
        case let .autoRedirect(url):
            log(.html, .warning, "Auto-redirect without a user gesture blocked (\(trigger)): \(url)")
            host?.monitor.recordNavigation(url: url, trigger: "auto-redirect blocked (\(trigger), no user gesture)",
                                           source: content?.source ?? "creative", parentID: content?.networkParentID)
        }
    }

    private func log(_ origin: RendererLogOrigin, _ level: RendererLogEntry.Level, _ message: String) {
        guard logBudget > 0 else { return }
        logBudget -= 1
        let line = logBudget == 0 ? message + " (log limit reached: further output of this creative is not shown)" : message
        host?.rendererLog(RendererLogEntry(origin, level, line))
    }

    private static func makeTransparent(_ webView: WKWebView) {
        setDrawsBackground(webView, false)
    }

    /// A page has the browser's white behind it; a creative lets the slot show through.
    private static func setDrawsBackground(_ webView: WKWebView, _ draws: Bool) {
        let selector = NSSelectorFromString("setDrawsBackground:")
        if webView.responds(to: selector) { webView.setValue(draws, forKey: "drawsBackground") }
        webView.underPageBackgroundColor = draws ? .white : .clear
    }

    /// Where a page's requests come from, in the Network log.
    nonisolated static let pageSource = "landing page"

    // MARK: A page in the in-app browser

    /// Where the page goes, if `browsing` lets it: `true` allows the navigation (recorded as the click's).
    private func pageNavigates(_ url: String, newWindow: Bool) -> Bool {
        guard let browsing, let content, !tornDown else { return false }
        let byUser = hasRecentGesture
        guard browsing(BrowserNavigation(url: url, byUser: byUser, newWindow: newWindow)) else { return false }
        finishPageLoad(error: "The page went elsewhere before it loaded")
        pageLoad = host?.monitor.recordCreativeRequest(url: url, kind: byUser ? "page (a tap)" : "page (by itself)", blocked: false,
                                                       parentID: content.networkParentID, category: .navigation, source: Self.pageSource,
                                                       note: "Opened in the in-app browser")
        log(.html, .info, (byUser ? "The page opens " : "The page goes to ") + url.prefix(300))
        return true
    }

    private func finishPageLoad(status: Int? = nil, error: String? = nil, mimeType: String? = nil) {
        guard let id = pageLoad else { return }
        pageLoad = nil
        host?.monitor.finishRendererLoad(id, status: status, error: error, mimeType: mimeType)
    }
}

// MARK: - WebKit delegates

extension CreativeWebController: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url?.absoluteString ?? ""
        if emptiesPage, url == "about:blank", navigationAction.targetFrame?.isMainFrame == true {
            emptiesPage = false
            decisionHandler(.allow)
            return
        }
        if content?.isPage == true {
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? false
            let isDocument = awaitingInitialLoad && url == content?.baseURL.absoluteString
            // The page's frames load as they do; the page itself goes where the browser lets it.
            if navigationAction.targetFrame != nil, !isMainFrame || isDocument || url == "about:blank" {
                if isDocument { awaitingInitialLoad = false }
                decisionHandler(.allow)
                return
            }
            decisionHandler(pageNavigates(url, newWindow: navigationAction.targetFrame == nil) ? .allow : .cancel)
            return
        }
        let facts = NavigationFacts(url: url, isMainFrame: navigationAction.targetFrame?.isMainFrame ?? false,
                                    targetsNewWindow: navigationAction.targetFrame == nil,
                                    isInitialDocument: awaitingInitialLoad && url == content?.baseURL.absoluteString,
                                    currentURL: webView.url?.absoluteString)
        let decision = NavigationClassifier.decide(facts, lastGesture: lastGesture, now: Date())
        if decision == .allow {
            if facts.isMainFrame, awaitingInitialLoad { awaitingInitialLoad = false }
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        navigationAttempt(facts, trigger: facts.targetsNewWindow ? "target=_blank" : "navigation")
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        guard content?.isPage == true, navigationResponse.isForMainFrame else {
            decisionHandler(.allow)
            return
        }
        let status = (navigationResponse.response as? HTTPURLResponse)?.statusCode
        // A browser on a phone downloads nothing an ad leads to.
        guard navigationResponse.canShowMIMEType else {
            finishPageLoad(status: status, error: "Not shown: \(navigationResponse.response.mimeType ?? "a download")", mimeType: navigationResponse.response.mimeType)
            decisionHandler(.cancel)
            return
        }
        finishPageLoad(status: status, mimeType: navigationResponse.response.mimeType)
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard let navigation, navigation === initialNavigation else { return }
        initialNavigation = nil
        becomeReady()
        onEvent?(.loaded)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) {
        initialLoadFailed(navigation, error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error) {
        if navigation !== initialNavigation { finishPageLoad(error: error.localizedDescription) }
        initialLoadFailed(navigation, error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        log(.html, .error, "The creative's web content process terminated")
        onEvent?(.failed("The creative's web content process terminated."))
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if content?.isPage == true {
            // One tab: the page that asked for a window goes there itself, if the browser lets it (asked as it loads).
            if !tornDown, navigationAction.request.url != nil { webView.load(navigationAction.request) }
            return nil
        }
        navigationAttempt(NavigationFacts(url: navigationAction.request.url?.absoluteString ?? "", isMainFrame: false, targetsNewWindow: true,
                                          isInitialDocument: false), trigger: "new window")
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor () -> Void) {
        log(.html, .warning, "alert(): \(message.prefix(500))")
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (Bool) -> Void) {
        log(.html, .warning, "confirm(): \(message.prefix(500)) → false")
        completionHandler(false)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        log(.html, .warning, "prompt(): \(prompt.prefix(500)) → null")
        completionHandler(nil)
    }

    private func initialLoadFailed(_ navigation: WKNavigation?, _ error: any Error) {
        guard let navigation, navigation === initialNavigation else { return }
        initialNavigation = nil
        awaitingInitialLoad = false
        log(.html, .error, "The creative document failed to load: \(error.localizedDescription)")
        onEvent?(.failed(error.localizedDescription))
    }
}

/// Holds the network parent the scheme handler records under (the handler is created with the configuration, before the
/// first load sets it).
@MainActor
private final class ParentProvider {
    var parentID: UUID?
}

/// The user content controller retains its handlers; the proxy keeps that reference weak, so the controller can go away.
@MainActor
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: CreativeWebController?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.receive(message)
    }
}
