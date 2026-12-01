import CcinnOpenRTBKit
import Foundation
import RTBKit

/// What one render of one ad came to, for somebody who was not there: one page with everything in it (pure).
struct SessionReport: Equatable {
    struct Fact: Equatable {
        var name: String
        var value: String
    }

    struct Row: Equatable {
        var time: String
        var title: String
        /// Why, and what it produced or why nothing.
        var detail: String
        var requests: [String] = []
        var isSeparator = false
        var isProblem = false
    }

    struct Group: Equatable {
        var title: String
        var rows: [Row]
    }

    struct Issue: Equatable {
        var severity: String
        var code: String
        var message: String
        var path: String
    }

    struct Request: Equatable {
        var number: Int
        var time: String
        var category: String
        var trigger: String
        var url: String
        var outcome: String
    }

    /// "Rewarded video".
    var title: String
    var summary: String
    var createdAt: Date
    var appVersion: String
    var facts: [Fact]
    /// `6 of 11 expected events fired · 5 not yet`.
    var headline: String
    var steps: [String] = []
    var evidence: [Fact] = []
    var timeline: [Row] = []
    /// What has not happened, and why.
    var expected: [Group] = []
    var issues: [Issue] = []
    var requests: [Request] = []
    /// Requests left out of a long list.
    var omittedRequests = 0
    /// The device, as a PNG.
    var picture: Data?
    /// The pasted request's identifiers are in it.
    var includesIdentifiers = false

    static let requestLimit = 500

    /// Every text through `redact`.
    func redacted(_ redact: (String) -> String) -> SessionReport {
        var copy = self
        func fact(_ fact: Fact) -> Fact { Fact(name: fact.name, value: redact(fact.value)) }
        func row(_ row: Row) -> Row {
            var row = row
            row.title = redact(row.title)
            row.detail = redact(row.detail)
            row.requests = row.requests.map(redact)
            return row
        }
        copy.title = redact(title)
        copy.summary = redact(summary)
        copy.headline = redact(headline)
        copy.facts = facts.map(fact)
        copy.steps = steps.map(redact)
        // A quote is the pasted text's.
        copy.evidence = evidence.map { Fact(name: redact($0.name), value: redact($0.value)) }
        copy.timeline = timeline.map(row)
        copy.expected = expected.map { Group(title: $0.title, rows: $0.rows.map(row)) }
        copy.issues = issues.map { Issue(severity: $0.severity, code: $0.code, message: redact($0.message), path: redact($0.path)) }
        copy.requests = requests.map {
            Request(number: $0.number, time: $0.time, category: $0.category, trigger: redact($0.trigger), url: redact($0.url), outcome: redact($0.outcome))
        }
        return copy
    }
}

/// The requests a session's plays were made with, and the macro values in use: what a report leaves out.
struct WithheldIdentifiers: Sendable {
    var requests: [String]
    var macros: MacroContext?

    /// Not on the main thread: a request is as large as it was pasted.
    func replaced(in report: SessionReport) -> SessionReport {
        var identifiers = RequestIdentifiers.read(requests)
        if let macros { identifiers = RequestIdentifiers.adding(macros: macros, to: identifiers) }
        var copy = report.redacted(IdentifierRedactor(identifiers).redact)
        copy.includesIdentifiers = false
        return copy
    }
}

/// Reads a session into a report.
@MainActor
enum SessionReportSource {
    /// - Parameters:
    ///   - explanation: what the ad is (`AdExplainer`).
    ///   - picture: the device, as a PNG.
    /// - Returns: the report with everything as it was recorded; it is to be handed on only through `WithheldIdentifiers`.
    static func draft(of session: AdSession, explanation: AdExplanation, picture: Data?, now: Date = Date(), appVersion: String = AppInfo.version) -> SessionReport {
        let section = session.timelineSections(opens: { _ in true }).last { $0.play != nil }
        var report = SessionReport(title: explanation.title, summary: explanation.summary, createdAt: now, appVersion: appVersion,
                                   facts: facts(of: session, play: section?.play),
                                   headline: section.map { TimelineText.summary($0.summary, hasEnded: $0.play?.endedAfter != nil) } ?? "Nothing was rendered")
        report.steps = explanation.steps
        report.evidence = explanation.evidence.map { .init(name: $0.quotes.map(\.code).joined(separator: "\n"), value: $0.meaning) }
        if let section {
            report.timeline = section.rows.map { row($0, podSize: section.podSize, session: session) }
            report.expected = ExpectedList.Group.allCases.compactMap { kind in
                let items = section.expected.items(kind)
                guard !items.isEmpty else { return nil }
                return .init(title: section.expected.title(of: kind), rows: items.map { .init(time: "", title: $0.title, detail: $0.text) })
            }
        }
        report.issues = session.issues.map { .init(severity: $0.severity.rawValue, code: $0.code, message: $0.message, path: $0.path) }
        let entries = requests(of: session, since: section?.play)
        report.requests = entries.prefix(SessionReport.requestLimit).map { entry in
            .init(number: entry.sequence, time: TimelineFormat.timeOfDay(entry.startedAt), category: Theme.label(for: entry.category),
                  trigger: entry.trigger, url: entry.url, outcome: RequestOutcome(entry).text)
        }
        report.omittedRequests = max(0, entries.count - SessionReport.requestLimit)
        report.picture = picture
        report.includesIdentifiers = true
        return report
    }

    /// - Parameter includesIdentifiers: leave the pasted request's identifiers as they are.
    static func report(of session: AdSession, explanation: AdExplanation, picture: Data?, includesIdentifiers: Bool, now: Date = Date(),
                       appVersion: String = AppInfo.version) -> SessionReport {
        let report = draft(of: session, explanation: explanation, picture: picture, now: now, appVersion: appVersion)
        return includesIdentifiers ? report : withheld(of: session).replaced(in: report)
    }

    /// What identifies a person in what `session` recorded.
    static func withheld(of session: AdSession) -> WithheldIdentifiers {
        let candidate = session.prepared?.candidate ?? session.selectedCandidate
        return WithheldIdentifiers(requests: session.requestTexts,
                                   macros: candidate.map { session.macroContext(for: $0, input: session.renderInput, adIndex: nil) })
    }

    private static func facts(of session: AdSession, play: TimelinePlay?) -> [SessionReport.Fact] {
        var facts: [SessionReport.Fact] = [.init(name: "Device", value: "\(session.device.name) · \(session.device.os) \(session.device.osVersion)"
                                                 + (session.landscape ? " · landscape" : "")),
                                           .init(name: "Placement", value: session.placement.rawValue),
                                           .init(name: "Mode", value: session.sessionMode.title)]
        if let candidate = session.prepared?.candidate ?? session.selectedCandidate {
            let size = candidate.size.map { " \($0.width)×\($0.height)" } ?? ""
            facts.append(.init(name: "Bid", value: [candidate.bidID, candidate.seat.map { "seat \($0)" }, "\(candidate.format.rawValue)\(size)"]
                .compactMap { $0 }.joined(separator: " · ")))
            facts.append(.init(name: "Price", value: "\(candidate.price.formatted()) \(candidate.currency) CPM"))
        }
        if let play { facts.append(.init(name: "Play", value: "\(play.title) · \(play.subtitle)")) }
        return facts
    }

    private static func row(_ entry: LifecycleLogEntry, podSize: Int, session: AdSession) -> SessionReport.Row {
        let requests = session.current(entry.requests)
        let detail = [entry.why, TimelineText.outcome(entry, requests: requests)].compactMap { $0 }.joined(separator: " — ")
        return .init(time: entry.offset.map(TimelineFormat.offset) ?? TimelineFormat.timeOfDay(entry.time),
                     title: entry.event?.title(podSize: podSize) ?? entry.label, detail: detail, requests: requests.map(TimelineText.request),
                     isSeparator: entry.isSeparator, isProblem: entry.reason != nil)
    }

    /// This play's requests: the ad's, after its start; none of what the Client, Sync and Prebid tabs send.
    private static func requests(of session: AdSession, since play: TimelinePlay?) -> [NetworkEntry] {
        guard let play else { return [] }
        return session.monitor.liveEntries.filter { $0.feature == .ad && $0.startedAt >= play.startedAt.addingTimeInterval(-0.05) }
    }
}
