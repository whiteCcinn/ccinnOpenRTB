import CcinnOpenRTBKit
import Foundation
import RTBKit

/// check_trackers: what a delivery declares, from a play or from a response, and the audit of it as text.
@MainActor
enum AgentTrackers {
    /// Refuses every fetch: a response that is only checked loads nothing.
    private struct NoFetcher: VASTFetcher {
        struct NotLoaded: Error, LocalizedError {
            var errorDescription: String? { "Not loaded: check_trackers on a response loads nothing. Render it to resolve its wrappers." }
        }

        func fetchVAST(_ url: String, parentRequestID: UUID?) async throws -> (body: String, requestID: UUID?) { throw NotLoaded() }
    }

    /// Of a play in the app: its own plan and what it fired.
    static func delivery(of play: TimelinePlay, in session: AdSession) async -> TrackerAudit.Delivery? {
        // What an ad can produce is found out off the main actor: a moment after it is ready.
        for _ in 0..<40 where session.timeline.plays.first(where: { $0.id == play.id })?.catalogue == nil && session.timeline.currentPlay?.id == play.id {
            guard (try? await Task.sleep(for: .milliseconds(25))) != nil else { return nil }
        }
        guard let play = session.timeline.plays.first(where: { $0.id == play.id }), let catalogue = play.catalogue else { return nil }
        let isCurrent = session.timeline.currentPlay?.id == play.id
        let prepared = isCurrent ? session.prepared : nil
        let candidate = prepared?.candidate ?? session.parsed.candidates.first { $0.id == play.candidateID }
        var plan: (@Sendable (AdLifecycleEvent) -> [TrackerRequest])?
        if let prepared {
            let context = session.macroContext(for: prepared.candidate, input: session.renderInput, adIndex: nil)
            let vast = prepared.native != nil ? session.nativeVideoVAST : prepared.vast
            let options = TrackingPlanOptions(exchangeSendsWinNotice: true, markupRequestID: prepared.markupEntryID, runsOMIDVerifications: session.openMeasurement)
            let requests = session.services.trackingRequests
            plan = { requests($0, prepared.candidate, prepared.native, vast, context, options) }
        }
        let fired = session.timeline.entries.filter { $0.playID == play.id }.flatMap { row in
            session.current(row.requests).map {
                TrackerAudit.Fired(event: row.event, template: $0.template, url: $0.url, outcome: RequestOutcome($0).text, entry: $0.sequence)
            }
        }
        return TrackerAudit.Delivery(catalogue: catalogue, plan: plan, progress: session.timelineProgress(of: play), fired: fired,
                                     isSecure: isSecure(candidate, (isCurrent ? session.renderInput : session.parsed).request), candidate: candidate,
                                     kind: (isCurrent ? session.renderInput : session.parsed).kind) { $0.title(podSize: catalogue.adCount) }
    }

    /// Of a bid of a response, as a phone would show it; nothing is loaded.
    static func delivery(of candidate: AdCandidate, in parsed: ParsedInput, services: AdKitServices) async -> TrackerAudit.Delivery {
        let device = DeviceCatalog.defaultDevice
        let impression = parsed.request?.impressions.first { $0.id == candidate.impID } ?? (parsed.request?.impressions.count == 1 ? parsed.request?.impressions.first : nil)
        let context = MacroSettings().context(candidate: candidate, input: parsed, device: device, playerSize: CGSize(width: device.screenWidth, height: device.screenHeight),
                                              transactionID: UUID().uuidString, openMeasurement: true)
        return await Task.detached(priority: .userInitiated) {
            // What the device receives: `adm` with the exchange's macros substituted.
            var native: NativeAd?
            var vast: ResolvedVAST?
            switch candidate.markup {
            case let .native(json):
                native = services.parseNative(services.expandMarkup(json, context).url, impression?.nativeHints).ad
                if case let .xml(xml)? = native?.assets.lazy.compactMap(\.vastSource).first {
                    vast = await services.resolveVAST(.xml(xml), NoFetcher(), nil, context.withoutRequestIdentifiers())
                }
            case let .vast(.xml(xml)):
                vast = await services.resolveVAST(.xml(services.expandMarkup(xml, context).url), NoFetcher(), nil, context.withoutRequestIdentifiers())
            default: break
            }
            let ad = ExpectedEvents.Ad(candidate: candidate, native: native, vast: vast, surface: ExpectedEvents.Surface(runsOpenMeasurement: true))
            let options = TrackingPlanOptions(exchangeSendsWinNotice: true, markupRequestID: nil, runsOMIDVerifications: true)
            let (ready, drawnVAST) = (native, vast)
            let catalogue = services.expectedEvents(ad, context, options)
            return TrackerAudit.Delivery(catalogue: catalogue, plan: { services.trackingRequests($0, candidate, ready, drawnVAST, context, options) }, progress: nil,
                                         isSecure: parsed.request == nil ? nil : impression?.secure ?? false, candidate: candidate, kind: parsed.kind) {
                $0.title(podSize: catalogue.adCount)
            }
        }.value
    }

    private static func isSecure(_ candidate: AdCandidate?, _ request: BidRequestSummary?) -> Bool? {
        guard let request else { return nil }
        return (request.impressions.first { $0.id == candidate?.impID } ?? (request.impressions.count == 1 ? request.impressions.first : nil))?.secure ?? false
    }

    /// The audit as a tool answers it, off the main actor: a delivery may declare a thousand trackers.
    nonisolated static func result(of delivery: TrackerAudit.Delivery, title: String, writer: AgentWriter) async -> MCPToolResult {
        result(TrackerAudit(delivery), title: title, writer: writer)
    }

    // MARK: Text

    private nonisolated static let shownTrackers = 150
    private nonisolated static let listedTrackers = 60

    private nonisolated static func result(_ audit: TrackerAudit, title: String, writer: AgentWriter) -> MCPToolResult {
        let problems = audit.trackers.filter { $0.worst == .problem }, warnings = audit.trackers.filter { $0.worst == .warning }
        let trackers = audit.trackers.filter { $0.category != .navigation }
        let fired = audit.trackers.filter { if case .fired = $0.state { true } else { false } }
        let cannot = audit.trackers.filter { if case .cannot = $0.state { true } else { false } }
        var lines = ["# Trackers of \(title)"]
        lines.append("\(trackers.count) tracker URLs and \(audit.trackers.count - trackers.count) click destinations are declared: \(problems.count) with a problem, \(warnings.count) with a warning, \(audit.trackers.count - problems.count - warnings.count) fine as far as can be told without sending.")
        let isRendered = !audit.trackers.contains { $0.state == .notRendered }
        if isRendered, !audit.trackers.isEmpty { lines.append("In this play \(fired.count) fired; \(cannot.count) cannot fire in it; the rest happen later, if at all.") }
        lines += audit.notes.map { "\($0.severity.name): \($0.text)" }
        lines.append(TrackerAudit.unknowable)
        func list(_ title: String, _ trackers: [TrackerAudit.Tracker]) {
            guard !trackers.isEmpty else { return }
            lines += ["", "## \(title)"]
            for tracker in trackers.prefix(shownTrackers) { lines += Self.lines(tracker, writer) }
            if trackers.count > shownTrackers { lines.append("… \(trackers.count - shownTrackers) more") }
        }
        list("Problems", problems)
        list("Warnings", warnings)
        list("Fine as far as can be told", audit.trackers.filter { ($0.worst ?? .note) < .warning })
        if audit.omitted > 0 { lines.append("… \(audit.omitted) more are not listed") }
        return MCPToolResult(lines.joined(separator: "\n"), structured: [
            "declared": .int(Int64(audit.trackers.count)), "problems": .int(Int64(problems.count)), "warnings": .int(Int64(warnings.count)),
            "fired": .int(Int64(fired.count)), "cannot_fire_here": .int(Int64(cannot.count)), "rendered": .bool(isRendered),
            "notes": .array(audit.notes.map { ["severity": .string($0.severity.name), "code": .string($0.code), "text": .string($0.text)] }),
            "trackers": .array(audit.trackers.prefix(listedTrackers).map { json($0, writer) }),
        ])
    }

    private nonisolated static func lines(_ tracker: TrackerAudit.Tracker, _ writer: AgentWriter) -> [String] {
        var head = "T\(tracker.id) \(tracker.category.rawValue) · fired by: \(tracker.event.label(120)) · \(text(tracker.state, writer))"
        if tracker.isScript { head += " · script" }
        var lines = [head, "    url: \(writer.url(tracker.url))"]
        if tracker.template != tracker.url { lines.append("    as written: \(writer.url(tracker.template))") }
        lines.append("    from: \(writer.cut(tracker.source, 200))" + (tracker.path.isEmpty ? "" : " · path \(tracker.path.label(120))"))
        lines += tracker.findings.map { "    \($0.severity.name) `\($0.code)`: \(writer.cut($0.text, 400))" }
        return lines
    }

    private nonisolated static func text(_ state: TrackerAudit.State, _ writer: AgentWriter) -> String {
        switch state {
        case let .fired(outcome, entry): "fired: \(writer.cut(outcome, 200))" + (entry.map { " (entry #\($0))" } ?? "")
        case let .notYet(when): "not fired yet: \(writer.cut(when, 200))"
        case let .cannot(why): "does not fire here: \(writer.cut(why, 200))"
        case .notRendered: "not rendered"
        }
    }

    private nonisolated static func json(_ tracker: TrackerAudit.Tracker, _ writer: AgentWriter) -> JSONValue {
        var entry: Int?
        var why: String?
        switch tracker.state {
        case let .fired(outcome, number): (entry, why) = (number, outcome)
        case let .notYet(text), let .cannot(text): why = text
        case .notRendered: break
        }
        return [
            "id": .string("T\(tracker.id)"), "event": .string(tracker.event), "category": .string(tracker.category.rawValue), "url": .string(writer.url(tracker.url)),
            "path": .string(tracker.path), "source": .string(writer.cut(tracker.source, 200)), "state": .string(tracker.state.name), "why": JSONValue(why.map { writer.cut($0, 200) }),
            "entry": JSONValue(entry),
            "findings": .array(tracker.findings.map { ["severity": .string($0.severity.name), "code": .string($0.code)] }),
        ]
    }
}
