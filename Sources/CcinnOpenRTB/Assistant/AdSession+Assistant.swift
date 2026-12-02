import CcinnOpenRTBKit
import Foundation
import RTBKit

/// What the assistant is told of a session: read here, written as text off the main actor (`AssistantContext`).
extension AdSession {
    static let assistantOrigin = "assistant"
    /// More requests than a play's evidence can hold.
    private static let assistantEntryLimit = 4_000
    private static let assistantExcerptLimit = 400_000

    /// The play on the device, or the last one.
    private var assistantPlay: TimelinePlay? { timeline.plays.last }

    /// The session as it is now: the play on the device (or the last one), its rows, requests and console.
    func assistantSnapshot() -> AssistantSnapshot {
        let play = assistantPlay
        // A request is recorded after its play began.
        let entries = monitor.liveEntries.filter { entry in play.map { entry.startedAt >= $0.startedAt } ?? true }.suffix(Self.assistantEntryLimit)
        let section = timelineSections { $0.id == play?.id }.last { $0.play?.id == play?.id }
        let candidate = prepared?.candidate ?? selectedCandidate
        var snapshot = AssistantSnapshot(
            setup: assistantSetup(play: play), candidate: candidate, issues: issues,
            timeline: (section?.rows ?? timeline.entries.filter { $0.playID == play?.id }).map { assistantRow($0, podSize: section?.podSize ?? 0) },
            summary: section.flatMap { $0.summary.expected > 0 ? TimelineText.summary($0.summary, hasEnded: play?.endedAfter != nil) : nil },
            expected: section.map { assistantExpected($0.expected) } ?? [],
            earlierPlays: timeline.plays.dropLast().suffix(10).map { "\($0.title) · \($0.subtitle) · \(TimelineFormat.timeOfDay($0.startedAt))" },
            entries: Array(entries), playStartedAt: play?.startedAt, foreground: assistantForeground,
            console: console.suffix(400).map { AssistantSnapshot.ConsoleLine(level: $0.entry.level.rawValue, origin: $0.entry.origin, message: String($0.entry.message.prefix(2_000))) },
            response: String(responseText.prefix(Self.assistantExcerptLimit)), request: requestText, vastChain: assistantVAST,
            macros: candidate.map { macroContext(for: $0, input: prepared == nil ? parsed : renderInput, adIndex: nil) })
        snapshot.earlierRequests = requestTexts.filter { $0 != requestText }
        return snapshot
    }

    /// What a conversation is about: this play. `key` tells this session's plays from any other's.
    func assistantSubject(key: UUID) -> AssistantConversation.Subject {
        guard let play = assistantPlay else {
            return AssistantConversation.Subject(playKey: "\(key.uuidString)/0", title: selectedCandidate.map { "Bid \($0.id), not rendered" } ?? "Nothing rendered")
        }
        return AssistantConversation.Subject(playKey: "\(key.uuidString)/\(play.id)", title: "\(play.title) · \(play.subtitle)", startedAt: play.startedAt)
    }

    /// A row in the log: that a question was asked, never what.
    func noteAssistantQuestion(_ provider: AssistantProvider, bytes: Int, includesIdentifiers: Bool) {
        log("asked \(provider.title): \(Format.bytes(bytes)) of this session, " + (includesIdentifiers ? "with the request's identifiers" : "identifiers redacted"),
            origin: Self.assistantOrigin, outcome: .note)
    }

    private func assistantSetup(play: TimelinePlay?) -> [AssistantSnapshot.Fact] {
        typealias Fact = AssistantSnapshot.Fact
        var facts = [Fact("Device", "\(device.name) (\(device.family.rawValue), \(device.os) \(device.osVersion))"), Fact("Placement", placement.rawValue),
                     Fact("Orientation", landscape ? "landscape" : "portrait"), Fact("Mode now", sessionMode.help),
                     Fact("Render", Self.phaseText(phase)), Fact("Input", InputSummary.status(of: parsed, issues: issues, isParsing: isParsing)),
                     Fact("In view now", String(format: "%.0f %%", locale: Locale(identifier: "en_US_POSIX"), visibleFraction * 100)),
                     Fact("Open Measurement", openMeasurement ? "on" : "off"), Fact("Exchange sends the win notice", macros.exchangeSendsWinNotice ? "yes" : "no")]
        if let play { facts.insert(Fact("Play", "\(play.title) · \(play.subtitle) · began \(TimelineFormat.timeOfDay(play.startedAt))" + (play.endedAfter.map { " · ended \(TimelineFormat.offset($0))" } ?? "")), at: 0) }
        if replay > 0 { facts.append(Fact("Replay", "number \(replay) of this auction")) }
        if isDismissed { facts.append(Fact("Ad", "closed by the user")) }
        if renderIsStale { facts.append(Fact("Note", "the bid selected in the editor is not the one on the device")) }
        if candidatesCount > 1 { facts.append(Fact("Bids in the response", "\(candidatesCount)")) }
        return facts
    }

    private var candidatesCount: Int { parsed.candidates.count }

    private static func phaseText(_ phase: RenderPhase) -> String {
        switch phase {
        case .idle: "nothing rendered"
        case let .preparing(step): "preparing: \(step)"
        case .ready: "the ad is on the device"
        case let .noBid(reason): "no bid" + (reason.map { " (nbr \($0))" } ?? "")
        case let .needsRealMode(reason): "waiting: \(reason)"
        case let .failed(reason): "failed: \(reason)"
        case let .lost(reason): "the bid lost: \(reason.title)"
        }
    }

    private func assistantRow(_ entry: LifecycleLogEntry, podSize: Int) -> AssistantSnapshot.Row {
        let requests = current(entry.requests)
        let title = entry.event?.title(podSize: podSize) ?? entry.label
        let text = [title, entry.why, TimelineText.outcome(entry, requests: requests)].compactMap { $0 }.joined(separator: " — ")
        return AssistantSnapshot.Row(time: entry.offset.map(TimelineFormat.offset) ?? TimelineFormat.timeOfDay(entry.time), text: "[\(entry.origin)] \(text)",
                                     entries: requests.map(\.sequence))
    }

    private func assistantExpected(_ list: ExpectedList) -> [AssistantSnapshot.Expected] {
        ExpectedList.Group.allCases.compactMap { kind in
            let items = list.items(kind)
            guard !items.isEmpty else { return nil }
            return AssistantSnapshot.Expected(title: list.title(of: kind), items: items.map { item in
                let hosts = Set(item.event.requests.compactMap { URLText.host($0.template) }).sorted().prefix(5).joined(separator: ", ")
                let sends = item.event.requestCount > 0 ? " — would send \(TimelineFormat.requests(item.event.requestCount))" + (hosts.isEmpty ? "" : " to \(hosts)") : ""
                return "\(item.title) — \(item.text)\(sends)"
            })
        }
    }

    private var assistantForeground: [String] {
        var lines: [String] = []
        if let notice = clickThroughNotice { lines.append("A click opened nothing: \(notice.text)") }
        guard let foreground else { return lines }
        let target: String
        switch foreground.screen {
        case let .browser(page): target = "the in-app browser, at \(page.url)"
        case let .store(page): target = "\(page.store.rawValue), at \(page.url)"
        case let .app(app): target = "the app \(app.name)"
        case let .system(app, number): target = "\(app.rawValue), for \(number)"
        }
        lines.append("On the device now, over the publisher's app: \(target)" + (foreground.usedFallback ? " (the bid's fallback)" : "")
            + (foreground.openedOnMac ? ", opened in the Mac's browser too" : ""))
        if let clicked = foreground.clickedURL { lines.append("The link that was clicked: \(clicked)") }
        switch foreground.load {
        case nil: lines.append("Its page was not requested.")
        case .following?: lines.append("Its redirects are being followed.")
        case let .running(status, redirects)?: lines.append("The page answered HTTP \(status) after \(redirects) redirects and runs: it may redirect itself.")
        case let .page(status, redirects)?: lines.append("The page answered HTTP \(status) after \(redirects) redirects and stays.")
        case let .shown(status, redirects)?:
            lines.append("The page answered HTTP \(status) after \(redirects) redirects; the in-app browser shows it live (Network: source \"landing page\").")
        case let .stopped(reason, redirects)?: lines.append("Stopped after \(redirects) redirects: \(reason)")
        }
        return lines
    }

    private var assistantVAST: [String] {
        guard let vast = prepared?.vast ?? nativeVideoVAST else { return [] }
        var lines = vast.chain.enumerated().map { index, hop in
            "document \(index + 1): \(hop.url ?? "inline in the bid")" + (hop.error.map { ", error \($0.rawValue) (\($0.title))" } ?? "")
        }
        lines.append("\(vast.ads.count) ads" + (vast.failure.map { ", failed with error \($0.rawValue) (\($0.title))" } ?? ""))
        lines += vast.ads.prefix(10).enumerated().compactMap { index, ad in ad.inline.adSystem.map { "ad \(index + 1): AdSystem \($0)" } }
        return lines
    }
}
