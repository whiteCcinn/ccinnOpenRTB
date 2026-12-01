import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit

/// The tools, on the app's windows. It decides nothing about consent (`AgentBridge`) and acts only through `AgentActor`.
@MainActor
final class AgentToolbox {
    let sessions: AgentSessions
    let board: AgentBoard
    private let access: @MainActor () -> AgentAccess
    private let includesIdentifiers: @MainActor () -> Bool
    private let services: AdKitServices
    /// The identifiers of the requests seen in this run, newest last: a play keeps its request's values after the request is
    /// edited or cleared.
    private var seenRequests: [(text: String, identifiers: [RequestIdentifier])] = []
    private static let seenRequestLimit = 32

    init(sessions: AgentSessions, board: AgentBoard, services: AdKitServices = .live, access: @escaping @MainActor () -> AgentAccess,
         includesIdentifiers: @escaping @MainActor () -> Bool) {
        self.sessions = sessions
        self.board = board
        self.services = services
        self.access = access
        self.includesIdentifiers = includesIdentifiers
    }

    // MARK: Calling

    /// - Parameter client: who calls, as it is shown.
    func call(_ name: String, _ arguments: JSONValue, client: AgentClientLabel) async -> MCPToolResult {
        // The pasted requests, and the one that came along: read again afterwards, a render changes them.
        let sent = Self.document(arguments["request"]).map { [$0] } ?? []
        let writer = AgentWriter(redactor: await redactor(also: sent))
        let result: MCPToolResult
        do {
            result = try await run(name, arguments, client: client, writer: writer)
        } catch let refusal as AgentRefusal {
            result = .failure(refusal.text, code: refusal.code)
        } catch {
            result = .failure("Cancelled.", code: "cancelled")
        }
        return await Self.bounded(result, redactor: await redactor(also: sent))
    }

    private func run(_ name: String, _ arguments: JSONValue, client: AgentClientLabel, writer: AgentWriter) async throws -> MCPToolResult {
        switch name {
        case "list_sessions": return listSessions(writer)
        case "get_session": return try report(arguments, writer).detail
        case "get_report":
            return try report(arguments, writer).report(play: arguments["play"]?.intValue.flatMap { Int(exactly: $0) },
                                                        part: arguments["part"]?.stringValue.flatMap(AgentReport.Part.init) ?? .all)
        case "validate": return try await validate(arguments, writer)
        case "render": return try await render(arguments, client: client, writer: writer)
        case "check_trackers": return try await checkTrackers(arguments, writer)
        case "get_network": return try network(arguments, writer)
        case "get_markup": return try await markup(arguments, writer)
        case "get_screenshot": return try await screenshot(arguments, writer)
        case "explain_issue": return explainIssue(arguments, writer)
        case "interact": return try await interact(arguments, client: client, writer: writer)
        case "list_questions": return board.list(arguments["state"]?.stringValue)
        case "claim_question": return board.claim(arguments["id"]?.stringValue ?? "", by: client)
        case "answer_question": return board.answer(arguments, by: client)
        case "ask_user": return try await board.askUser(arguments["question"]?.stringValue ?? "", by: client, seconds: seconds(arguments, default: 30))
        default: return .failure("There is no tool \(name.label(60)).", code: "unknown_tool")
        }
    }

    // MARK: Redaction

    /// Replaces the identifiers of every request in the app, and of `documents`; nothing when the user includes them.
    private func redactor(also documents: [String]) async -> IdentifierRedactor {
        guard !includesIdentifiers() else { return IdentifierRedactor(nil) }
        let texts = Set(sessions.entries.compactMap { $0.session?.requestText } + documents).filter { !$0.isEmpty }
        let unread = texts.filter { text in !seenRequests.contains { $0.text == text } }
        if !unread.isEmpty {
            // Off the main actor: a request is as large as it was pasted.
            let found = await Task.detached(priority: .userInitiated) { unread.map { ($0, RequestIdentifiers.read($0)) } }.value
            seenRequests += found.map { (text: $0.0, identifiers: $0.1) }
            let excess = seenRequests.count - Self.seenRequestLimit
            // What is pasted now always stays.
            if excess > 0 { seenRequests = seenRequests.enumerated().filter { $0.offset >= excess || texts.contains($0.element.text) }.map(\.element) }
        }
        var identifiers = seenRequests.flatMap(\.identifiers)
        for entry in sessions.entries {
            guard let session = entry.session else { continue }
            if let candidate = session.prepared?.candidate ?? session.selectedCandidate {
                identifiers = RequestIdentifiers.adding(macros: session.macroContext(for: candidate, input: session.prepared == nil ? session.parsed : session.renderInput, adIndex: nil),
                                                        to: identifiers)
            }
        }
        let all = identifiers
        return await Task.detached(priority: .userInitiated) { IdentifierRedactor(all) }.value
    }

    /// The one way out: redacted, then bounded.
    private nonisolated static func bounded(_ result: MCPToolResult, redactor: IdentifierRedactor) async -> MCPToolResult {
        var result = result
        result.text = redactor.redact(result.text).bounded(to: AgentLimits.resultCharacters)
        result.structured = result.structured.map { Self.redacting($0, redactor, depth: 0) }
        if let structured = result.structured, structured.serialized().utf8.count > AgentLimits.structuredBytes, let members = structured.objectValue {
            // The lists go; the text has them.
            result.structured = .object(members.filter { $0.value.arrayValue == nil }.merging(["lists_omitted": true]) { first, _ in first })
        }
        result.pictures = result.pictures.filter { $0.count <= AgentLimits.pictureBytes }
        return result
    }

    private nonisolated static func redacting(_ value: JSONValue, _ redactor: IdentifierRedactor, depth: Int) -> JSONValue {
        guard depth <= JSONValue.maxNestingDepth else { return .null }
        return switch value {
        case let .string(text): .string(redactor.redact(text))
        case let .array(values): .array(values.map { redacting($0, redactor, depth: depth + 1) })
        case let .object(members): .object(members.mapValues { redacting($0, redactor, depth: depth + 1) })
        default: value
        }
    }

    // MARK: Arguments

    private func entry(_ arguments: JSONValue) throws(AgentRefusal) -> AgentSessions.Entry {
        if let id = arguments["session"]?.stringValue {
            guard let entry = sessions.entry(id: id) else { throw Self.unknownSession(id) }
            return entry
        }
        guard let front = sessions.front else { throw AgentRefusal(code: "no_window", text: "No window of the simulator is open. Ask the user to open one (File ▸ New Window).") }
        return front
    }

    private static func unknownSession(_ id: String) -> AgentRefusal {
        AgentRefusal(code: "unknown_session", text: "There is no session \(id.label(40)) (any more). list_sessions says which there are.")
    }

    private func report(_ arguments: JSONValue, _ writer: AgentWriter) throws(AgentRefusal) -> AgentReport { try report(of: try entry(arguments), writer) }

    func report(of entry: AgentSessions.Entry, _ writer: AgentWriter) throws(AgentRefusal) -> AgentReport {
        guard let session = entry.session else { throw .closed }
        return AgentReport(entry: entry, session: session, writer: writer, mayUse: sessions.agentsMayUse(entry) && access() >= .render,
                           isFront: sessions.front === entry)
    }

    /// A document argument's text.
    static func document(_ value: JSONValue?) -> String? {
        switch value {
        case let .string(text)?: text
        case .object?: value?.serialized()
        default: nil
        }
    }

    private static func boundedDocument(_ arguments: JSONValue, _ name: String) throws(AgentRefusal) -> String {
        let text = document(arguments[name]) ?? ""
        guard text.utf8.count <= AgentLimits.documentBytes else {
            throw AgentRefusal(code: "too_large", text: "`\(name)` is \(text.utf8.count) bytes; at most \(AgentLimits.documentBytes >> 20) MB are read.")
        }
        return text
    }

    private func seconds(_ arguments: JSONValue, default seconds: Double) -> Double {
        guard let value = arguments["seconds"]?.doubleValue, value.isFinite else { return seconds }
        return min(AgentLimits.waitSeconds, max(0, value))
    }

    // MARK: Sessions

    private func listSessions(_ writer: AgentWriter) -> MCPToolResult {
        let reports = sessions.entries.compactMap { try? report(of: $0, writer) }
        var lines = reports.isEmpty ? ["No window of the simulator is open."] : reports.map(\.line)
        lines.append("")
        lines.append(access() >= .render ? "You may render in a window of the agents' own, and in the ones marked “agents may use it”."
            : "Reading only: the user has not turned on “Also render what they send”.")
        let devices = DeviceCatalog.groups.map { group in "\(group.family.rawValue): " + group.devices.map(\.id).joined(separator: ", ") }
        lines.append("Devices — " + devices.joined(separator: "; "))
        return MCPToolResult(lines.joined(separator: "\n"), structured: ["sessions": .array(reports.map(\.json)), "may_render": .bool(access() >= .render)])
    }

    /// What an agent gets with a question about the session's latest play.
    func evidence(of entry: AgentSessions.Entry) async -> String? {
        guard let session = entry.session else { return nil }
        let redactor = await redactor(also: [])
        let writer = AgentWriter(redactor: redactor)
        guard let report = try? report(of: entry, writer) else { return nil }
        var parts = [report.report(play: nil).text]
        if let play = session.timeline.plays.last, let delivery = await AgentTrackers.delivery(of: play, in: session) {
            parts.append(AgentTrackers.result(await AgentTrackers.audit(delivery), title: "this play", writer: writer).text)
        }
        // Redacted a second time as a whole, before it is cut.
        return parts.map { redactor.redact($0).bounded(to: AgentLimits.resultCharacters / 2) }.joined(separator: "\n\n")
    }

    // MARK: Validate

    private func validate(_ arguments: JSONValue, _ writer: AgentWriter) async throws -> MCPToolResult {
        let parsed = try await parse(arguments)
        var lines = writer.bids(parsed)
        for recovery in parsed.recoveries.prefix(10) { lines.append("Found inside the text: \(writer.cut(String(describing: recovery.content), 120))") }
        lines.append("")
        lines.append(writer.issueSummary(parsed.issues))
        lines += parsed.issues.prefix(200).map { writer.line($0) }
        if parsed.issues.count > 200 { lines.append("… \(parsed.issues.count - 200) more issues") }
        lines.append("Nothing was rendered, loaded or sent. Native and VAST markup is checked when it is rendered.")
        let isInvalid: Bool
        if case .invalid = parsed.kind { isInvalid = true } else { isInvalid = false }
        let errors = parsed.issues.count { $0.severity == .error }
        return MCPToolResult(lines.joined(separator: "\n"), structured: [
            "valid": .bool(!isInvalid && errors == 0), "kind": .string(writer.kind(parsed)), "errors": .int(Int64(errors)),
            "warnings": .int(Int64(parsed.issues.count { $0.severity == .warning })), "bids": .array(parsed.candidates.prefix(AgentWriter.listLimit).map { writer.json($0) }),
            "issues": .array(parsed.issues.prefix(100).map { writer.json($0) }),
        ])
    }

    private func parse(_ arguments: JSONValue) async throws(AgentRefusal) -> ParsedInput {
        let response = try Self.boundedDocument(arguments, "response"), request = try Self.boundedDocument(arguments, "request")
        let parse = services.parseInput
        return await Task.detached(priority: .userInitiated) { parse(response, request.isEmpty ? nil : request) }.value
    }

    // MARK: Render

    private func render(_ arguments: JSONValue, client: AgentClientLabel, writer: AgentWriter) async throws -> MCPToolResult {
        guard access() >= .render else { throw AgentRefusal.rendersOff }
        var order = AgentActor.RenderOrder(response: try Self.boundedDocument(arguments, "response"), request: try Self.boundedDocument(arguments, "request"))
        order.device = try device(arguments["device"]?.stringValue)
        order.placement = arguments["placement"]?.stringValue.flatMap(LaunchOptions.placement(named:))
        order.bid = arguments["bid"]?.stringValue
        order.offline = arguments["offline"]?.boolValue ?? false
        let entry = try await entryToRender(arguments)
        if arguments["offline"]?.boolValue == false, entry.session?.monitor.offline == true { throw AgentRefusal.offline }
        let actor = actor(entry, client)
        let session = try await actor.render(order)
        let play = session.timeline.plays.last?.id
        let limit = seconds(arguments, default: 10)
        let isDone: @MainActor () -> Bool = switch arguments["wait_for"]?.stringValue {
        case "seconds"?: { false }
        case "finished"?: { Self.hasFinished(session, play: play) }
        default: { Self.hasRendered(session, play: play) }
        }
        let waited = try await wait(limit, until: isDone)
        let report = try report(of: entry, AgentWriter(redactor: await redactor(also: [order.request])))
        // The player and the timeline settle a moment after the phase.
        var result = report.report(play: play)
        if arguments["wait_for"]?.stringValue != "seconds", !waited {
            result.text = "(Not \(arguments["wait_for"]?.stringValue ?? "rendered") after \(ExpectedEventText.seconds(limit)); get_report has what follows.)\n" + result.text
        }
        return result
    }

    private func device(_ name: String?) throws(AgentRefusal) -> DeviceProfile? {
        guard let name, !name.isEmpty else { return nil }
        if let exact = DeviceCatalog.device(id: name.lowercased()) { return exact }
        let matches = DeviceCatalog.all.filter { $0.name.localizedCaseInsensitiveContains(name) || $0.id.localizedCaseInsensitiveContains(name) }
        if let match = matches.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) ?? matches.first { return match }
        throw AgentRefusal(code: "unknown_device", text: "There is no device \(name.label(60)); list_sessions lists them.")
    }

    /// The session named, else a window of the agents' own: the one there is, or a new one.
    private func entryToRender(_ arguments: JSONValue) async throws(AgentRefusal) -> AgentSessions.Entry {
        if arguments["session"]?.stringValue != nil { return try entry(arguments) }
        let own = sessions.entries.filter { entry in
            entry.isAgentWindow && sessions.agentsMayUse(entry) && entry.session.map { $0.mode != .real && $0.realModeConfirmation == nil } ?? false
        }
        if arguments["new_window"]?.boolValue != true, let entry = own.max(by: { $0.lastUsed < $1.lastUsed }) { return entry }
        guard let opened = await sessions.openAgentWindow() else {
            throw AgentRefusal(code: "no_window", text: "No window could be opened: at most \(AgentLimits.agentWindows) are opened for agents, and the app needs one of its own open. Use `session` with one of them.")
        }
        return opened
    }

    private func actor(_ entry: AgentSessions.Entry, _ client: AgentClientLabel) -> AgentActor {
        AgentActor(entry, in: sessions, access: access, agentName: client.name)
    }

    /// Waits until `isDone` or the time is over; a cancelled call stops waiting.
    /// - Returns: whether it is done.
    @discardableResult
    private func wait(_ seconds: Double, until isDone: @MainActor () -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while clock.now < deadline {
            if isDone() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return isDone()
    }

    /// Nothing more happens for the play `play` before the ad is on the screen.
    static func hasRendered(_ session: AdSession, play: Int?) -> Bool {
        if session.timeline.plays.last?.id != play { return true }
        switch session.phase {
        case .idle, .noBid, .needsRealMode, .failed, .lost: return true
        case .preparing: return false
        case .ready:
            if session.hasFired(.rendered) || session.isDismissed { return true }
            switch session.timeline.currentPlay?.progress.stage {
            case .notRendered?: return true
            default: return false
            }
        }
    }

    /// The ad is over: closed, every ad of a pod complete, skipped or failed, or a display ad was viewable.
    static func hasFinished(_ session: AdSession, play: Int?) -> Bool {
        guard session.timeline.plays.last?.id == play, case .ready = session.phase, !session.isDismissed else { return hasRendered(session, play: play) }
        guard let vast = session.prepared?.vast else {
            return session.hasFired(.viewable(.mrc50)) || (hasRendered(session, play: play) && !session.hasFired(.rendered))
        }
        guard !vast.ads.isEmpty, let fired = session.timeline.currentPlay?.progress.fired else { return hasRendered(session, play: play) }
        return vast.ads.indices.allSatisfy { index in
            fired.keys.contains { event in
                switch event {
                case .video(.complete, index), .video(.skip, index), .error(_, adIndex: index), .error(_, adIndex: nil): true
                default: false
                }
            }
        }
    }

    // MARK: Interact

    private func interact(_ arguments: JSONValue, client: AgentClientLabel, writer: AgentWriter) async throws -> MCPToolResult {
        let entry: AgentSessions.Entry
        if arguments["session"]?.stringValue != nil {
            entry = try self.entry(arguments)
        } else if let own = sessions.entries.filter({ $0.isAgentWindow && $0.session != nil }).max(by: { $0.lastUsed < $1.lastUsed }) {
            entry = own
        } else {
            throw AgentRefusal(code: "no_window", text: "No window was opened for agents yet: render first, or name a `session`.")
        }
        let actor = actor(entry, client)
        let session = try actor.check()
        let lastRow = session.timeline.entries.last?.id ?? 0
        let wait: Double
        switch arguments["action"]?.stringValue {
        case "tap"?:
            guard let x = arguments["x"]?.doubleValue, let y = arguments["y"]?.doubleValue else { throw AgentRefusal(code: "invalid_arguments", text: "tap needs `x` and `y`.") }
            if let problem = try actor.tap(x: x, y: y) { throw AgentRefusal(code: "nothing_to_tap", text: problem) }
            wait = seconds(arguments, default: 1)
        case "back"?:
            try actor.back()
            wait = seconds(arguments, default: 0.3)
        case "rotate"?:
            try actor.rotate()
            wait = seconds(arguments, default: 1)
        case "set_in_view"?:
            guard let fraction = arguments["fraction"]?.doubleValue else { throw AgentRefusal(code: "invalid_arguments", text: "set_in_view needs `fraction`.") }
            try actor.setInView(fraction)
            wait = seconds(arguments, default: 1)
        case "close"?:
            try actor.close()
            wait = seconds(arguments, default: 0.3)
        case "wait"?:
            wait = seconds(arguments, default: 1)
        default:
            throw AgentRefusal(code: "invalid_arguments", text: "`action` is one of tap, back, rotate, set_in_view, close, wait.")
        }
        try await self.wait(wait) { false }
        let report = try report(of: entry, AgentWriter(redactor: await redactor(also: [])))
        let rows = session.timeline.entries.filter { $0.id > lastRow }
        var lines = [report.line, "", "What it produced:"]
        lines += rows.isEmpty ? ["Nothing."] : rows.prefix(40).flatMap { row in report.lines(of: row) }
        return MCPToolResult(lines.joined(separator: "\n"), structured: report.json)
    }

    // MARK: Trackers

    private func checkTrackers(_ arguments: JSONValue, _ writer: AgentWriter) async throws -> MCPToolResult {
        if arguments["response"] != nil, arguments["response"] != .null {
            let parsed = try await parse(arguments)
            let bid = arguments["bid"]?.stringValue
            guard let candidate = bid.map({ bid in parsed.candidates.first { $0.id == bid || $0.bidID == bid } }) ?? parsed.candidates.first else {
                return .failure("There is no such bid.\n" + writer.bids(parsed).joined(separator: "\n"), code: "no_bid")
            }
            let delivery = await AgentTrackers.delivery(of: candidate, in: parsed, services: services)
            return AgentTrackers.result(await AgentTrackers.audit(delivery), title: "bid \(candidate.id) of the response given (nothing was rendered)", writer: writer)
        }
        let entry = try entry(arguments)
        guard let session = entry.session else { throw AgentRefusal.closed }
        let wanted = arguments["play"]?.intValue.flatMap { Int(exactly: $0) }
        guard let play = wanted.map({ id in session.timeline.plays.first { $0.id == id } }) ?? session.timeline.plays.last else {
            return .failure("\(entry.id) has no such play: render first, or give a `response`.", code: "no_play")
        }
        guard let delivery = await AgentTrackers.delivery(of: play, in: session) else {
            return .failure("What play \(play.id) of \(entry.id) declares is not known (yet): its ad was not prepared. get_report says why.", code: "not_prepared")
        }
        return AgentTrackers.result(await AgentTrackers.audit(delivery), title: "session \(entry.id), play \(play.id) (\(play.subtitle))", writer: writer)
    }

    // MARK: Network

    private func network(_ arguments: JSONValue, _ writer: AgentWriter) throws -> MCPToolResult {
        let report = try report(arguments, writer)
        let session = report.session
        if let number = arguments["entry"]?.stringValue {
            let sequence = Int(number.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))
            guard let entry = session.monitor.liveEntries.first(where: { $0.sequence == sequence && $0.feature == .ad }) else {
                return .failure("There is no entry \(number.label(20)) in \(report.entry.id) (it may have been cleared).", code: "unknown_entry")
            }
            return AgentNetwork.detail(entry, in: session.monitor, writer)
        }
        let all = session.monitor.liveEntries.filter { $0.feature == .ad }
        let filter = arguments["filter"]?.stringValue ?? "all"
        let text = arguments["contains"]?.stringValue ?? ""
        let matching = all.filter { AgentNetwork.matches($0, filter: filter, text: text) }
        let limit = arguments["limit"]?.intValue.flatMap { Int(exactly: $0) } ?? 60
        let shown = matching.suffix(limit)
        var lines = ["\(matching.count) of \(all.count) entries of \(report.entry.id)" + (shown.count < matching.count ? ", the newest \(shown.count)" : "")]
        lines += AgentNetwork.lines(Array(shown), all: all, start: session.timeline.plays.last?.startedAt, writer)
        return MCPToolResult(lines.joined(separator: "\n"), structured: ["total": .int(Int64(matching.count)), "entries": .array(shown.map { AgentNetwork.json($0, all: all, writer) })])
    }

    // MARK: Markup and pictures

    private func markup(_ arguments: JSONValue, _ writer: AgentWriter) async throws -> MCPToolResult {
        let report = try report(arguments, writer)
        let what = arguments["what"]?.stringValue ?? "adm"
        let documents = AgentMarkup.documents(what, report.session)
        guard !documents.isEmpty else { return .failure("\(report.entry.id) has no \(what) now.", code: "no_markup") }
        let redactor = writer.redactor
        // Off the main actor: markup is as large as it was pasted.
        return await Task.detached(priority: .userInitiated) { AgentMarkup.result(arguments, what: what, documents, redactor: redactor) }.value
    }

    private func screenshot(_ arguments: JSONValue, _ writer: AgentWriter) async throws -> MCPToolResult {
        let report = try report(arguments, writer)
        guard let window = report.entry.window else { return .failure("\(report.entry.id) has no window to take a picture of.", code: "no_window") }
        guard let data = await DevicePicture.png(of: window, layout: report.session.layout), data.count <= AgentLimits.pictureBytes else {
            return .failure("No picture could be taken: the window is hidden, or the device is scrolled out of it.", code: "no_picture")
        }
        let note = includesIdentifiers() ? "" : " A picture is not redacted: the ad may show what it received."
        return MCPToolResult("The device of \(report.line).\(note)", structured: report.json, pictures: [data])
    }

    // MARK: Issues

    private func explainIssue(_ arguments: JSONValue, _ writer: AgentWriter) -> MCPToolResult {
        let code = arguments["code"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
        let only = arguments["session"]?.stringValue
        var lines = ["`\(code.label(120))`: \(AgentIssues.about(code))"]
        var found = 0
        for entry in sessions.entries where only.map({ $0.caseInsensitiveCompare(entry.id) == .orderedSame }) ?? true {
            guard let session = entry.session else { continue }
            for issue in session.issues where issue.code == code {
                found += 1
                if found <= 20 { lines.append("\(entry.id) \(writer.line(issue))") }
            }
        }
        if found == 0 { lines.append("No open session has it now.") }
        return MCPToolResult(lines.joined(separator: "\n"), structured: ["code": .string(code), "found": .int(Int64(found))])
    }
}

/// Who an agent says it is.
struct AgentClientLabel: Hashable, Sendable {
    var name: String
    var version: String
}
