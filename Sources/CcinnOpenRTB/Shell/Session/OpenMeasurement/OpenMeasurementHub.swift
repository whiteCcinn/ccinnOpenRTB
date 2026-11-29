import CcinnOpenRTBKit
import Foundation
import RTBKit

/// What the OM hub needs from the session it belongs to (the render's generation-bound host).
@MainActor
protocol OMHubHost: AnyObject {
    var monitor: NetworkMonitor { get }
    var device: DeviceProfile { get }
    func rendererLog(_ entry: RendererLogEntry)
    /// Verification `verificationIndex` of VAST ad `adIndex` was not executed: its `verificationNotExecuted` fires with
    /// `reason` (3: it failed to load; 1: the player refused it).
    func verificationScriptFailed(adIndex: Int, verificationIndex: Int, reason: VASTVerificationFailure)
    /// A network source of this render (the replay suffix applied).
    func networkSource(_ source: String) -> String
}

/// Takes OM events published for an HTML creative's own scripts (the creative's web view).
@MainActor
protocol OMEventSink: AnyObject {
    func publishOpenMeasurement(_ json: String)
}

extension CreativeWebController: OMEventSink {}

/// The OM side of one render: it turns the session's lifecycle events and geometry into OM sessions
/// (`OMRenderSessions`), records each verification script as a `verification` Network entry, runs the scripts in Real
/// mode (`OMScriptRunning`), delivers every event to them and to an HTML creative's own scripts, and writes the "OM"
/// console. A script that fails to load reports to the session (`verificationNotExecuted`, reason 3), once.
///
/// - Scripts load only in Real mode (Offline is Simulated tracking); otherwise they are recorded and the events are still
///   computed and shown.
/// - Geometry changes are coalesced to one `geometryChange` per `geometryInterval` (the latest wins); the console notes
///   only a change of the percentage in view or of the reasons.
/// - `end()` finishes every session (`sessionFinish` is published); `stopScripts` takes every script down at once (the
///   session calls both when a render ends, and `stopScripts` alone when Real mode ends). After `end()` nothing happens.
/// - A script that starts after its session did (a Native video's VAST resolved late) first gets what the session sent:
///   `sessionStart`, the other events in order (geometry: the latest), then the session's end if it came.
@MainActor
final class OpenMeasurementHub {
    typealias Resources = (Int) -> [OMVerificationResource]

    /// Verification scripts loaded per render at most.
    static let maxScripts = 20
    /// Events kept per session for a creative that attaches late.
    static let replayCapacity = 500
    /// A loaded script that registered no session observer within this is called out.
    static let defaultRegistrationGrace: Duration = .seconds(3)

    private weak var host: (any OMHubHost)?
    private var sessions: OMRenderSessions
    private let resources: Resources
    private let makeRunner: () -> any OMScriptRunning
    /// The runner of the scripts loading now; a new one after `stopScripts` (Real mode can come back within a render).
    private var runner: (any OMScriptRunning)?
    private let geometryInterval: Duration
    private let registrationGrace: Duration
    private let now: () -> Date
    private var sessionIDs: [Int: String] = [:]
    private var extraResources: [Int: [OMVerificationResource]] = [:]
    /// What each session sent, in order (the latest `replayCapacity`): for inspection.
    private var log: [Int: [String]] = [:]
    /// What a script or creative that attaches late gets, per session.
    private var replay: [Int: OMReplay] = [:]
    private weak var creative: (any OMEventSink)?
    private var scriptsStarted = 0
    private var registered: Set<String> = []
    private var lastLoggedGeometry: [Int: String] = [:]
    private var pendingGeometry: OMGeometry?
    private var geometryTask: Task<Void, Never>?
    private var lastGeometryEmit: ContinuousClock.Instant?
    private(set) var isEnded = false

    init(host: any OMHubHost, sessions: OMRenderSessions, resources: @escaping Resources, makeRunner: @escaping () -> any OMScriptRunning,
         geometryInterval: Duration = .milliseconds(200), registrationGrace: Duration = OpenMeasurementHub.defaultRegistrationGrace,
         now: @escaping () -> Date = Date.init) {
        self.host = host
        self.sessions = sessions
        self.resources = resources
        self.makeRunner = makeRunner
        self.geometryInterval = geometryInterval
        self.registrationGrace = registrationGrace
        self.now = now
    }

    /// The runner, made when the first script loads.
    private func activeRunner() -> any OMScriptRunning {
        if let runner { return runner }
        let made = makeRunner()
        made.onReport = { [weak self] report in self?.scriptReported(report) }
        runner = made
        return made
    }

    /// Sessions running now (`OMOutput` keys), in start order.
    var activeSessions: [Int] { sessions.activeKeys }

    /// The events session `key` sent so far, in order (the wire JSON a script gets, the latest `replayCapacity`).
    func events(of key: Int) -> [String] { log[key] ?? [] }

    /// What a script or creative attaching to session `key` now gets first (a JSON array), `nil` when nothing was sent.
    func replayBatch(of key: Int) -> String? {
        guard let events = replay[key]?.events, !events.isEmpty else { return nil }
        return "[" + events.joined(separator: ",") + "]"
    }

    /// Their types, in order.
    func eventTypes(of key: Int) -> [String] {
        events(of: key).compactMap { json in
            guard case let .object(members)? = try? JSONValue.parse(json), case let .string(type)? = members["type"] else { return nil }
            return type
        }
    }

    // MARK: Inputs

    /// A lifecycle event the session admitted.
    func handle(_ event: AdLifecycleEvent, playback: OMPlayback?) {
        guard !isEnded else { return }
        flushGeometry()
        execute(sessions.handle(event, playback: playback))
    }

    /// The ad moved, scrolled, was covered or uncovered.
    func geometryChanged(_ geometry: OMGeometry) {
        guard !isEnded else { return }
        pendingGeometry = geometry
        let clock = ContinuousClock()
        let wait = lastGeometryEmit.map { geometryInterval - (clock.now - $0) } ?? .zero
        guard wait > .zero else { return flushGeometry() }
        guard geometryTask == nil else { return }
        geometryTask = Task { [weak self] in
            do { try await Task.sleep(for: wait) } catch { return }
            self?.geometryTask = nil
            self?.flushGeometry()
        }
    }

    /// The latest geometry, now.
    func flushGeometry() {
        geometryTask?.cancel()
        geometryTask = nil
        guard let geometry = pendingGeometry, !isEnded else { return }
        pendingGeometry = nil
        lastGeometryEmit = ContinuousClock().now
        execute(sessions.geometryChanged(geometry))
    }

    /// More scripts for session `key` (a Native ad's video VAST resolved after the ad rendered): they start now if the
    /// session runs, else with it.
    func addResources(_ list: [OMVerificationResource], key: Int) {
        guard !isEnded, !list.isEmpty else { return }
        extraResources[key, default: []] += list
        guard sessions.activeKeys.contains(key) else { return }
        log(.info, "\(label(key)): \(list.count) more verification script\(list.count == 1 ? "" : "s") from the video's VAST")
        for resource in list { startScript(resource, key: key) }
    }

    /// An HTML creative's web view: it gets the events of the creative's session, those so far first.
    func attachCreative(_ sink: any OMEventSink) {
        guard !isEnded else { return }
        creative = sink
        if let past = replayBatch(of: 0) { sink.publishOpenMeasurement(past) }
    }

    /// The creative's own service reported a registration or a note.
    func creativeReported(_ report: OMServiceReport) {
        guard !isEnded else { return }
        switch report {
        case let .observer(vendorKey, _):
            log(.info, "A script in the creative registered a session observer" + (vendorKey.map { " (\($0))" } ?? ""))
        case let .listeners(types, _):
            log(.info, "A script in the creative listens to " + types.joined(separator: ", "))
        case let .note(text):
            log(.warning, "The creative: " + text)
        case .ready, .resource:
            break
        }
    }

    /// Real mode ended: every script goes now (scripts of sessions that start later, back in Real mode, get a new runner).
    func stopScripts(reason: String) {
        let stopped = runner
        runner = nil
        stopped?.teardown(reason: reason)
    }

    /// The render is over (a new render, Reset, Lose, another device or placement): every session finishes, then the
    /// scripts go after their last moment.
    func end() {
        guard !isEnded else { return }
        flushGeometry()
        execute(sessions.finishAll())
        isEnded = true
        geometryTask?.cancel()
        creative = nil
    }

    // MARK: Outputs

    private func execute(_ outputs: [OMOutput]) {
        var batches: [Int: [String]] = [:]
        var order: [Int] = []
        func flush() {
            for key in order {
                guard let batch = batches[key], !batch.isEmpty else { continue }
                let json = "[" + batch.joined(separator: ",") + "]"
                runner?.publish(json, key: key)
                if case .display = sessions.kind, key == 0 { creative?.publishOpenMeasurement(json) }
            }
            batches = [:]
            order = []
        }
        for output in outputs {
            switch output {
            case let .started(key):
                flush()
                sessionIDs[key] = UUID().uuidString.lowercased()
                started(key)
            case let .event(key, event):
                guard let wire = wire(event, key: key) else { continue }
                if batches[key] == nil { order.append(key) }
                batches[key, default: []].append(wire)
                var kept = log[key] ?? []
                kept.append(wire)
                if kept.count > Self.replayCapacity { kept.removeFirst(kept.count - Self.replayCapacity) }
                log[key] = kept
                replay[key, default: OMReplay()].record(wire, type: event.type)
                logEvent(event, key: key)
            case let .finished(key):
                flush()
                log(.info, "\(label(key)) finished")
                runner?.finish(key: key)
            }
        }
        flush()
    }

    private func started(_ key: Int) {
        let list = resources(key) + (extraResources[key] ?? [])
        let kind = "\(sessions.adSessionType(of: key).rawValue) · \(sessions.creativeType(of: key).rawValue)"
        let partner = sessions.environment.partner
        var line = "\(label(key)) started (\(kind), partner \(partner.name) \(partner.version)): "
        if list.isEmpty {
            line += sessions.adSessionType(of: key) == .html
                ? "the creative's own verification scripts can register with the OM service in its web view"
                : "no verification script"
        } else {
            line += list.map(\.displayName).joined(separator: ", ")
        }
        log(.info, line)
        for resource in list { startScript(resource, key: key) }
    }

    private func startScript(_ resource: OMVerificationResource, key: Int) {
        guard let host else { return }
        let monitor = host.monitor
        let request = TrackerRequest(parentID: resource.parentID, category: .verification, trigger: "OM verification script" + podSuffix(key),
                                     source: host.networkSource(resource.source), template: resource.scriptURL, url: resource.scriptURL,
                                     isScript: true)
        let entryID = monitor.dispatch(request, userAgent: host.device.userAgent)
        // Offline switches the monitor to Simulated tracking, so Real mode means online too.
        guard monitor.mode == .real else {
            log(.info, "\(resource.displayName): recorded, not loaded — verification scripts load only in Real mode; the events below are what it would get")
            return
        }
        guard scriptsStarted < Self.maxScripts else {
            monitor.finishRendererLoad(entryID, error: "Not loaded: more than \(Self.maxScripts) verification scripts")
            if case let .vast(adIndex, verificationIndex) = resource.origin {
                log(.warning, "\(resource.displayName): not loaded (more than \(Self.maxScripts) verification scripts) — its verificationNotExecuted fires with reason 1")
                host.verificationScriptFailed(adIndex: adIndex, verificationIndex: verificationIndex, reason: .rejected)
            }
            return
        }
        scriptsStarted += 1
        log(.info, "Loading \(resource.displayName)'s verification script: \(resource.scriptURL.prefix(300))")
        activeRunner().start(OMScript(resource: resource, entryID: entryID, key: key, injectionID: UUID().uuidString.lowercased()),
                             past: replayBatch(of: key))
    }

    private func scriptReported(_ report: OMScriptReport) {
        guard let host else { return }
        switch report {
        case let .loaded(script):
            host.monitor.finishRendererLoad(script.entryID, status: 200)
            log(.info, "\(script.resource.displayName)'s verification script loaded")
            let id = script.injectionID
            let grace = registrationGrace
            Task { [weak self] in
                try? await Task.sleep(for: grace)
                guard let self, !self.isEnded, !self.registered.contains(id) else { return }
                self.log(.warning, "\(script.resource.displayName)'s script loaded but registered no session observer within "
                    + "\(grace.formatted(.units(allowed: [.seconds, .milliseconds]))): is it an OM verification script?")
            }
        case let .failed(script, detail):
            host.monitor.finishRendererLoad(script.entryID, error: detail)
            if case let .vast(adIndex, verificationIndex) = script.resource.origin {
                log(.warning, "\(script.resource.displayName): \(detail) — its verificationNotExecuted fires with reason 3")
                host.verificationScriptFailed(adIndex: adIndex, verificationIndex: verificationIndex, reason: .loadFailed)
            } else {
                log(.warning, "\(script.resource.displayName): \(detail)")
            }
        case let .removed(script, reason):
            host.monitor.finishRendererLoad(script.entryID, error: reason)
        case let .service(script, .observer(vendorKey, _)):
            registered.insert(script.injectionID)
            let declared = vendorKey.map { $0 == script.resource.vendorKey || script.resource.vendorKey == nil ? "" : " as \($0)" } ?? ""
            log(.info, "\(script.resource.displayName) registered a session observer\(declared)")
        case let .service(script, .listeners(types, _)):
            log(.info, "\(script.resource.displayName) listens to " + types.joined(separator: ", "))
        case let .service(script, .note(text)):
            log(.warning, "\(script.resource.displayName): \(text)")
        case .service(_, .ready), .service(_, .resource):
            break
        }
    }

    // MARK: Wire and log

    /// `{adSessionId, timestamp, type, data}`, what a verification script's callback gets.
    private func wire(_ event: OMEvent, key: Int) -> String? {
        guard let id = sessionIDs[key] else { return nil }
        let milliseconds = (now().timeIntervalSince1970 * 1000).rounded()
        var members: [String: JSONValue] = ["adSessionId": .string(id), "timestamp": .double(milliseconds.isFinite ? milliseconds : 0),
                                            "type": .string(event.type.rawValue)]
        if let data = event.data { members["data"] = data }
        return JSONValue.object(members).serialized()
    }

    private func logEvent(_ event: OMEvent, key: Int) {
        let summary = OMEventSummary.text(event)
        if event.type == .geometryChange {
            guard lastLoggedGeometry[key] != summary else { return }
            lastLoggedGeometry[key] = summary
        }
        log(.info, "\(label(key)) → \(summary)")
    }

    private func label(_ key: Int) -> String {
        if case let .vast(_, ads) = sessions.kind, ads.count > 1 { return "Session · ad \(key &+ 1) of \(ads.count)" }
        return "Session"
    }

    private func podSuffix(_ key: Int) -> String {
        if case let .vast(_, ads) = sessions.kind, ads.count > 1 { return " (ad \(key &+ 1) of \(ads.count))" }
        return ""
    }

    private func log(_ level: RendererLogEntry.Level, _ message: String) {
        host?.rendererLog(RendererLogEntry(.openMeasurement, level, message))
    }
}

/// What a late script or creative gets of one session (pure): `sessionStart` (never dropped), the other events in order
/// (the latest `capacity`; geometry is only the latest), then `sessionError` / `sessionFinish`.
struct OMReplay {
    static let capacity = 500

    private var start: String?
    private var middle: [String] = []
    private var geometry: String?
    private var end: [String] = []

    mutating func record(_ wire: String, type: OMEventType) {
        switch type {
        case .sessionStart: start = wire
        case .sessionError, .sessionFinish: end.append(wire)
        case .geometryChange: geometry = wire
        default:
            middle.append(wire)
            if middle.count > Self.capacity { middle.removeFirst(middle.count - Self.capacity) }
        }
    }

    var events: [String] {
        [start].compactMap { $0 } + middle + [geometry].compactMap { $0 } + end
    }
}

/// One line for an OM event in the console (pure).
enum OMEventSummary {
    static func text(_ event: OMEvent) -> String {
        guard case let .object(data)? = event.data else { return event.type.rawValue }
        func number(_ value: JSONValue?) -> String? {
            switch value {
            case let .int(number)?: String(number)
            case let .double(number)?: OMNumberText.text(number)
            default: nil
            }
        }
        func string(_ value: JSONValue?) -> String? { if case let .string(text)? = value { text } else { nil } }
        switch event.type {
        case .sessionStart:
            return "sessionStart (\(string(data["creativeType"]) ?? "?"))"
        case .geometryChange:
            guard case let .object(adView)? = data["adView"] else { return "geometryChange" }
            var reasons: [String] = []
            if case let .array(list)? = adView["reasons"] { reasons = list.compactMap { string($0) } }
            return "geometryChange: \(number(adView["percentageInView"]) ?? "?")% in view" + (reasons.isEmpty ? "" : " (\(reasons.joined(separator: ", ")))")
        case .loaded:
            guard data["skippable"] != nil else { return "loaded" }
            let skip: String = if data["skippable"] == .bool(true) {
                number(data["skipOffset"]).map { "skippable after \($0) s" } ?? "skippable"
            } else {
                "not skippable"
            }
            return "loaded (\(skip), \(data["autoPlay"] == .bool(true) ? "autoplay" : "click to play"), \(string(data["position"]) ?? "?"))"
        case .start:
            return "start (\(number(data["duration"]) ?? "?") s, volume \(number(data["mediaPlayerVolume"]) ?? "?"))"
        case .volumeChange:
            return "volumeChange (volume \(number(data["mediaPlayerVolume"]) ?? "?"))"
        case .playerStateChange:
            return "playerStateChange (\(string(data["state"]) ?? "?"))"
        case .adUserInteraction:
            return "adUserInteraction (\(string(data["interactionType"]) ?? "?"))"
        case .sessionError:
            return "sessionError (\(string(data["message"]) ?? "?"))"
        default:
            return event.type.rawValue
        }
    }
}

/// Seconds and volumes as written in the console: whole numbers without a fraction, others with up to two digits.
enum OMNumberText {
    static func text(_ value: Double) -> String {
        guard value.isFinite else { return "?" }
        if value == value.rounded(), abs(value) < 1e12 { return String(Int64(value)) }
        return value.formatted(.number.precision(.fractionLength(0...2)))
    }
}
