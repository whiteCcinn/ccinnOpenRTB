import CcinnOpenRTBKit
import Foundation
import RTBKit

/// One verification script to run: its resource, its Network entry, its session, and the id it is injected with.
struct OMScript: Equatable, Sendable {
    var resource: OMVerificationResource
    var entryID: UUID
    /// The OM session it belongs to (`OMOutput` key).
    var key: Int
    /// `omidVerificationProperties.injectionId`.
    var injectionID: String
}

/// What happened to a running script.
enum OMScriptReport: Equatable, Sendable {
    case loaded(OMScript)
    case failed(OMScript, String)
    /// It was removed before its script loaded (the ad went, Real mode ended): no outcome to report.
    case removed(OMScript, String)
    /// Its page's OM service reported a registration or a note.
    case service(OMScript, OMServiceReport)
}

/// Runs verification scripts and delivers their sessions' events (`OMScriptRunner`; tests use a fake).
@MainActor
protocol OMScriptRunning: AnyObject {
    var onReport: ((OMScriptReport) -> Void)? { get set }
    /// Loads `script`; `past` (a JSON array) is what its session sent before it started, delivered first.
    func start(_ script: OMScript, past: String?)
    /// A JSON array of events for the scripts of session `key`.
    func publish(_ json: String, key: Int)
    /// Session `key` finished: its pages stay a moment (their last beacons), then go.
    func finish(key: Int)
    /// Everything goes now; scripts still loading are reported `removed` with `reason`.
    func teardown(reason: String)
}

/// Each verification script in its own hidden, non-persistent web view with the OM service (OM SDK's isolated
/// verification scripts), the device User-Agent, and the network instrumentation recording its requests as children of
/// its entry. A script that fails to load, or does not load within `timeout`, is reported and its page goes (a late load
/// can then never measure what was reported as not executed); a finished session's pages linger `linger`.
@MainActor
final class OMScriptRunner: OMScriptRunning {
    static let timeout: Duration = .seconds(15)
    static let linger: Duration = .seconds(1)

    var onReport: ((OMScriptReport) -> Void)?
    private let host: any AdRenderingHost
    private var pages: [String: Page] = [:]
    private var tornDown = false

    private final class Page {
        let script: OMScript
        let controller: CreativeWebController
        /// The controller holds its host weakly: the page keeps it.
        let host: OMScriptPageHost
        var settled = false
        var timeout: Task<Void, Never>?

        init(script: OMScript, controller: CreativeWebController, host: OMScriptPageHost) {
            self.script = script
            self.controller = controller
            self.host = host
        }
    }

    init(host: any AdRenderingHost) {
        self.host = host
    }

    var pageCount: Int { pages.count }

    func start(_ script: OMScript, past: String?) {
        guard !tornDown, pages[script.injectionID] == nil else { return }
        let pageHost = OMScriptPageHost(base: host, name: script.resource.displayName)
        let controller = CreativeWebController(host: pageHost)
        let page = Page(script: script, controller: controller, host: pageHost)
        pages[script.injectionID] = page
        let id = script.injectionID
        controller.onEvent = { [weak self] event in self?.handle(event, injectionID: id) }
        let configuration = OMServiceConfiguration(injection: .init(id: id, vendorKey: script.resource.vendorKey,
                                                                    verificationParameters: script.resource.parameters))
        controller.load(CreativeWebController.Content(document: OMServiceScript.verificationDocument(scriptURL: script.resource.scriptURL, injectionID: id),
                                                      mraid: nil, blocksNetwork: false, disableScroll: true, networkParentID: script.entryID,
                                                      source: script.resource.source, baseURL: CreativeWebController.trackerBaseURL,
                                                      openMeasurement: configuration))
        // Held until the page's service is ready, before anything published later.
        if let past { controller.publishOpenMeasurement(past) }
        let limit = Self.timeout
        page.timeout = Task { [weak self] in
            do { try await Task.sleep(for: limit) } catch { return }
            self?.fail(id, "The verification script did not load within \(Int(limit.components.seconds)) s")
        }
    }

    func publish(_ json: String, key: Int) {
        for page in pages.values where page.script.key == key { page.controller.publishOpenMeasurement(json) }
    }

    func finish(key: Int) {
        let finished = pages.values.filter { $0.script.key == key }
        let linger = Self.linger
        for page in finished {
            let id = page.script.injectionID
            Task { [weak self] in
                try? await Task.sleep(for: linger)
                self?.remove(id, reason: "The OM session finished before the verification script loaded")
            }
        }
    }

    func teardown(reason: String) {
        guard !tornDown else { return }
        tornDown = true
        for id in Array(pages.keys) { remove(id, reason: reason) }
    }

    private func handle(_ event: CreativeWebController.Event, injectionID: String) {
        guard let page = pages[injectionID] else { return }
        switch event {
        case let .openMeasurement(.resource(id, loaded)) where id == injectionID:
            if loaded {
                settle(injectionID) { .loaded($0) }
            } else {
                fail(injectionID, "The verification script failed to load (an HTTP error or a network error)")
            }
        case let .openMeasurement(report):
            onReport?(.service(page.script, report))
        case let .failed(message):
            fail(injectionID, "The verification script's page failed: \(message)")
        case .loaded, .click, .mraidOpen, .mraidState, .mraidCommand:
            break
        }
    }

    /// Reports the failure, then takes the page down on the next turn (not inside its own callback).
    private func fail(_ injectionID: String, _ message: String) {
        guard let page = pages[injectionID], !page.settled else { return }
        settle(injectionID) { .failed($0, message) }
        let script = page.script
        Task { [weak self] in self?.remove(script.injectionID, reason: message) }
    }

    private func settle(_ injectionID: String, _ report: (OMScript) -> OMScriptReport) {
        guard let page = pages[injectionID], !page.settled else { return }
        page.settled = true
        page.timeout?.cancel()
        onReport?(report(page.script))
    }

    private func remove(_ injectionID: String, reason: String) {
        guard let page = pages.removeValue(forKey: injectionID) else { return }
        page.timeout?.cancel()
        page.controller.teardown()
        if !page.settled {
            page.settled = true
            onReport?(.removed(page.script, reason))
        }
    }
}

/// The host a verification page reports to: the render's host, with the page's console lines under "OM" and named
/// after the script. Verification pages report no lifecycle events and open nothing.
@MainActor
final class OMScriptPageHost: AdRenderingHost {
    let base: any AdRenderingHost
    let name: String

    init(base: any AdRenderingHost, name: String) {
        self.base = base
        self.name = name
    }

    var monitor: NetworkMonitor { base.monitor }
    var device: DeviceProfile { base.device }

    func report(_ event: AdLifecycleEvent) {}

    func navigate(to url: String, trigger: String, source: String) {}

    func fetchContent(_ url: String, trigger: String, source: String) async throws -> Data { throw CancellationError() }

    func rendererLog(_ entry: RendererLogEntry) {
        base.rendererLog(RendererLogEntry(.openMeasurement, entry.level, "\(name): \(entry.message)", date: entry.date))
    }
}
