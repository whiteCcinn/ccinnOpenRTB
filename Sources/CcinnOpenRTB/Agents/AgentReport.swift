import CcinnOpenRTBKit
import Foundation
import RTBKit

/// What a session shows, as text and data for an agent: every claim with its evidence (an offset, a Network entry #n, a path).
@MainActor
struct AgentReport {
    enum Part: String, CaseIterable {
        case all, summary, timeline, notFired = "not_fired", issues, navigation, console
    }

    static let rowLimit = 120
    static let requestsPerRow = 16
    /// Problems looked for; the first are the cause of the rest.
    static let problemLimit = 120
    static let listLimit = AgentWriter.listLimit
    static let lineCharacters = AgentWriter.lineCharacters

    let entry: AgentSessions.Entry
    let session: AdSession
    let writer: AgentWriter
    var mayUse = false
    var isFront = false

    // MARK: The session

    var phaseText: String {
        switch session.phase {
        case .idle: "nothing is rendered"
        case let .preparing(step): "being prepared: \(step)"
        case .ready: session.isDismissed ? "the ad was closed" : "an ad is on the device"
        case let .noBid(reason): "no bid" + (reason.map { " (nbr \($0), \(NoBidReason.title(for: $0)))" } ?? "")
        case let .needsRealMode(text): "waits for the user: \(text)"
        case let .failed(text): "not rendered: \(text)"
        case let .lost(reason): "the bid lost (\(reason.code), \(reason.title))"
        }
    }

    private var phaseName: String {
        switch session.phase {
        case .idle: "idle"
        case .preparing: "preparing"
        case .ready: session.isDismissed ? "closed" : "on_device"
        case .noBid: "no_bid"
        case .needsRealMode: "waiting_for_user"
        case .failed: "not_rendered"
        case .lost: "lost"
        }
    }

    var staleText: String? {
        if session.isParsing { return "the pasted text is still being read" }
        return session.renderIsStale ? "the response was edited, or another bid picked, since this render: what is on the device is out of date" : nil
    }

    /// One line for list_sessions.
    var line: String {
        var parts = [entry.id, session.device.name + (session.landscape ? ", landscape" : ""), session.placement.rawValue, session.sessionMode.title, phaseText]
        if let bid = session.prepared?.candidate ?? session.selectedCandidate { parts.append("bid \(bid.id) (\(bid.format.rawValue)\(bid.size.map { " \($0.width)×\($0.height)" } ?? ""))") }
        if isFront { parts.append("the one the user looks at, or used last") }
        parts.append(mayUse ? "agents may use it" : "reading only")
        return parts.joined(separator: " · ")
    }

    var json: JSONValue {
        [
            "id": .string(entry.id), "front": .bool(isFront), "agents_may_use": .bool(mayUse), "agent_window": .bool(entry.isAgentWindow),
            "device": ["id": .string(session.device.id), "name": .string(session.device.name), "landscape": .bool(session.landscape),
                       "screen": .array([.double(session.layout.contentFrame.width), .double(session.layout.contentFrame.height)])],
            "placement": .string(session.placement.rawValue), "mode": .string(session.sessionMode.rawValue), "phase": .string(phaseName),
            "phase_text": .string(phaseText), "rendered_bid": JSONValue(session.prepared?.candidate.id), "selected_bid": JSONValue(session.selectedCandidateID),
            "out_of_date": JSONValue(staleText), "issues": .int(Int64(session.issues.count)), "play": JSONValue(session.timeline.plays.last?.id),
        ]
    }

    /// get_session.
    var detail: MCPToolResult {
        var lines = ["# Session \(entry.id)", line, ""]
        lines.append("Device: \(session.device.name) (\(session.device.id)), \(session.device.os) \(session.device.osVersion), screen \(Int(session.layout.contentFrame.width))×\(Int(session.layout.contentFrame.height)) pt")
        lines.append("Mode: \(session.sessionMode.help)")
        if let foreground = session.foreground { lines.append("On top of the app: \(foreground.name) (a click opened it); interact `back` returns") }
        if let staleText { lines.append("Out of date: \(staleText)") }
        lines.append("In view: \(Int((session.exposedFraction * 100).rounded())) % of the ad")
        lines.append("")
        lines += writer.bids(session.parsed)
        lines.append("")
        lines.append(writer.issueSummary(session.issues))
        var data = json.objectValue ?? [:]
        data["bids"] = .array(session.parsed.candidates.prefix(Self.listLimit).map { writer.json($0) })
        return MCPToolResult(lines.joined(separator: "\n"), structured: .object(data))
    }

    // MARK: A play

    /// get_report. - Parameter playID: `nil`: the latest.
    func report(play playID: Int?, part: Part = .all) -> MCPToolResult {
        let sections = session.timelineSections()
        let plays = sections.filter { $0.play != nil }
        guard let section = playID.map({ id in plays.first { $0.play?.id == id } }) ?? plays.last, let play = section.play else {
            let known = plays.compactMap { $0.play?.id }.map(String.init)
            let text = playID.map { "There is no play \($0) in \(entry.id)" + (known.isEmpty ? "." : "; it has \(known.joined(separator: ", ")).") }
                ?? "Nothing was rendered in \(entry.id) yet. \(phaseText). " + writer.issueSummary(session.issues)
            return MCPToolResult(text, structured: ["session": .string(entry.id), "play": .null, "phase": .string(phaseName)], isError: playID != nil)
        }
        let isLatest = play.id == plays.last?.play?.id
        let problems = self.problems(section, isLatest: isLatest)
        var lines = ["# Session \(entry.id), play \(play.id): \(play.title) · \(play.subtitle)"]
        if part == .all || part == .summary {
            lines.append(isLatest ? "Now: \(phaseText)." : "This play ended.")
            if isLatest, let staleText { lines.append("Out of date: \(staleText).") }
            if section.summary.expected > 0 { lines.append(TimelineText.summary(section.summary, hasEnded: play.endedAfter != nil) + ".") }
            lines.append(tallyText(section))
            lines.append("")
            lines.append("## What went wrong")
            lines += problems.isEmpty ? ["Nothing that the simulator sees."] : problems.map(\.text)
        }
        if part == .all || part == .timeline { lines += ["", "## Timeline (offset since the render; #n is a Network entry)"] + timeline(section) }
        if part == .all || part == .notFired { lines += ["", "## Not fired"] + notFired(section) }
        if part == .all || part == .navigation { lines += ["", "## Clicks, navigations and redirects"] + navigation(section, isLatest: isLatest) }
        if part == .issues || part == .all, isLatest {
            let issues = session.issues
            lines += ["", "## Issues of the input and the render"] + (issues.isEmpty ? ["None."] : issues.prefix(Self.listLimit).map { writer.line($0) })
            if issues.count > Self.listLimit { lines.append("… \(issues.count - Self.listLimit) more") }
        }
        if part == .console || part == .all, isLatest { lines += ["", "## Console"] + console(all: part == .console) }
        let data: JSONValue = [
            "session": .string(entry.id), "play": .int(Int64(play.id)), "phase": .string(isLatest ? phaseName : "ended"), "device": .string(play.deviceName),
            "placement": .string(play.placement.rawValue), "mode": .string(play.mode.rawValue), "out_of_date": JSONValue(isLatest ? staleText : nil),
            "events": ["fired": .int(Int64(section.summary.fired)), "expected": .int(Int64(section.summary.expected)), "not_yet": .int(Int64(section.summary.notYet)),
                       "held_back": .int(Int64(section.summary.blocked))],
            "problems": .array(problems.prefix(Self.listLimit).map(\.json)),
        ]
        return MCPToolResult(lines.joined(separator: "\n"), structured: data)
    }

    private struct Problem {
        var offset: Double?
        var text: String
        var entry: Int?
        var path: String?

        var json: JSONValue { ["offset": JSONValue(offset), "text": .string(text), "entry": JSONValue(entry), "path": JSONValue(path)] }
    }

    private func problems(_ section: TimelineSection, isLatest: Bool) -> [Problem] {
        var problems: [Problem] = []
        for row in section.rows where problems.count < Self.problemLimit {
            let requests = session.current(row.requests)
            let time = row.offset.map(TimelineFormat.offset) ?? ""
            let title = writer.cut(row.event?.title(podSize: section.podSize) ?? row.label, Self.lineCharacters)
            switch row.outcome {
            case .notRendered, .waiting, .ignored:
                problems.append(Problem(offset: row.offset, text: "- \(time) \(title): \(writer.cut(row.reason ?? "", Self.lineCharacters))"))
            case .alreadyFired, .contradictsOutcome, .note: break
            case .fired:
                if case .error? = row.event { problems.append(Problem(offset: row.offset, text: "- \(time) \(title): \(writer.cut(row.why ?? "", Self.lineCharacters))")) }
            }
            for request in requests where RequestOutcome(request).kind >= .withheld || !request.unknownMacros.isEmpty {
                let macros = request.unknownMacros.isEmpty ? "" : "; macros left: \(writer.cut(request.unknownMacros.prefix(6).joined(separator: ", "), 200))"
                problems.append(Problem(offset: row.offset, text: "- \(time) #\(request.sequence) \(request.category.rawValue) \(RequestOutcome(request).text)\(macros): \(writer.url(request.url))",
                                        entry: request.sequence))
            }
        }
        guard isLatest else { return problems }
        for entry in playEntries where problems.count < Self.problemLimit && !problems.contains(where: { $0.entry == entry.sequence }) {
            guard entry.findings.contains(.failed) || Self.isAutomatic(entry) || entry.delivery == .blocked else { continue }
            problems.append(Problem(text: "- #\(entry.sequence) \(entry.category.rawValue) \(RequestOutcome(entry).text) (\(writer.cut(entry.trigger, 80))): \(writer.url(entry.url))", entry: entry.sequence))
        }
        for issue in session.issues.prefix(Self.problemLimit) where issue.severity == .error { problems.append(Problem(text: writer.line(issue), path: issue.path)) }
        return problems
    }

    private func tallyText(_ section: TimelineSection) -> String {
        let requests = session.current(section.requests)
        return requests.isEmpty ? "It produced no request." : "Requests: \(requests.count) (" + RequestTally(requests).text + ")."
    }

    private func timeline(_ section: TimelineSection) -> [String] {
        var lines: [String] = []
        if let dropped = section.play?.droppedRows, dropped > 0 { lines.append(TimelineText.droppedInPlay(dropped)) }
        for row in section.rows.prefix(Self.rowLimit) { lines += self.lines(of: row, podSize: section.podSize) }
        if section.rows.count > Self.rowLimit { lines.append("… \(section.rows.count - Self.rowLimit) more rows") }
        return lines.isEmpty ? ["Empty."] : lines
    }

    /// A row of the timeline and the requests it produced.
    func lines(of row: LifecycleLogEntry, podSize: Int? = nil) -> [String] {
        let time = row.offset.map(TimelineFormat.offset) ?? TimelineFormat.timeOfDay(row.time)
        guard !row.isSeparator else { return ["\(time) -- \(writer.cut(row.label, Self.lineCharacters)) --"] }
        let podSize = podSize ?? session.timeline.plays.first { $0.id == row.playID }?.catalogue?.adCount ?? 0
        let requests = session.current(row.requests)
        let parts = [row.event?.title(podSize: podSize) ?? row.label, row.why, TimelineText.outcome(row, requests: requests), "by \(row.origin)"]
        var lines = ["\(time) " + parts.compactMap { part in part.map { writer.cut($0, Self.lineCharacters) } }.joined(separator: " — ")]
        lines += requests.prefix(Self.requestsPerRow).map { "    " + writer.line($0) }
        if requests.count > Self.requestsPerRow { lines.append("    … \(requests.count - Self.requestsPerRow) more requests (get_network)") }
        return lines
    }

    private func notFired(_ section: TimelineSection) -> [String] {
        var lines: [String] = []
        for group in ExpectedList.Group.allCases {
            let items = section.expected.items(group)
            guard !items.isEmpty else { continue }
            lines.append("\(section.expected.title(of: group)):")
            lines += items.prefix(Self.listLimit).map { item in
                let sends = item.event.requestCount > 0 ? " (would send \(TimelineFormat.requests(item.event.requestCount)))" : ""
                return writer.cut("- \(item.title): \(item.text)\(sends)", Self.lineCharacters)
            }
            if items.count > Self.listLimit { lines.append("- … \(items.count - Self.listLimit) more") }
        }
        if section.expected.omitted > 0 { lines.append("… \(section.expected.omitted) more expected events are not listed") }
        return lines.isEmpty ? [section.play?.catalogue == nil ? "Not known yet." : "Every expected event fired."] : lines
    }

    private func navigation(_ section: TimelineSection, isLatest: Bool) -> [String] {
        let entries = isLatest ? playEntries : session.current(section.requests)
        let automatic = entries.filter(Self.isAutomatic)
        var lines = entries.filter { $0.category == .navigation || ($0.isRedirectHop && $0.category == .click) }.prefix(Self.listLimit).map {
            (Self.isAutomatic($0) ? "AUTOMATIC, not a tap: " : "") + writer.line($0) + ($0.note.map { " — " + writer.cut($0, Self.lineCharacters) } ?? "")
        }
        if !automatic.isEmpty { lines.insert("\(automatic.count) automatic click\(automatic.count == 1 ? "" : "s") without a tap (blocked).", at: 0) }
        if isLatest, let foreground = session.foreground { lines.append("On the device now: \(foreground.name)") }
        return lines.isEmpty ? ["None."] : lines
    }

    private func console(all: Bool) -> [String] {
        let lines = session.console.filter { all || $0.entry.level != .info }.suffix(Self.listLimit)
        guard !lines.isEmpty else { return [all ? "Empty." : "No errors or warnings."] }
        return AgentText.data(lines.map { "\($0.entry.level.rawValue) \($0.entry.origin): \(writer.cut($0.entry.message, Self.lineCharacters))" })
    }

    // MARK: Network

    /// The ad's requests since the current play started (nothing of the Client, Sync and Prebid tabs).
    var playEntries: [NetworkEntry] {
        let start = session.timeline.plays.last?.startedAt ?? .distantPast
        return session.monitor.liveEntries.filter { $0.feature == .ad && $0.startedAt >= start }
    }

    private static let automaticTrigger = "auto-redirect blocked"

    static func isAutomatic(_ entry: NetworkEntry) -> Bool { entry.trigger.hasPrefix(automaticTrigger) }
}
