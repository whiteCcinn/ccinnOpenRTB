import Foundation
import RTBKit

/// What the assistant is told of a session, as text, within a byte budget: the most useful first, and what did not fit is
/// said (pure). The identifiers of the pasted request are replaced (`IdentifierRedactor`) unless the user includes them.
public struct AssistantContext: Sendable, Hashable {
    public static let defaultBudget = 64 << 10

    public struct Section: Sendable, Hashable {
        public var title: String
        public var lines: [String]
        /// Lines that did not fit.
        public var omitted: Int
    }

    public var sections: [Section]
    /// What does not fit, for the user and the assistant.
    public var cuts: [String]
    public var text: String

    public init(_ snapshot: AssistantSnapshot, includesIdentifiers: Bool = false, budget: Int = AssistantContext.defaultBudget) {
        let redactor = IdentifierRedactor(includesIdentifiers ? nil : snapshot.identifiers)
        let writer = AssistantContextWriter(snapshot: snapshot, redactor: redactor)
        var remaining = max(0, budget)
        var sections: [Section] = []
        for part in writer.parts {
            var section = Section(title: part.title, lines: [], omitted: 0)
            // A part never takes the room of everything after it.
            var room = min(part.limit, remaining)
            for write in part.lines() {
                // After the first that does not fit, none is written: a play can have thousands of requests.
                guard section.omitted == 0 else {
                    section.omitted += 1
                    continue
                }
                let line = redactor.redact(Self.clean(write()))
                let cost = line.utf8.count + 1
                guard cost <= room else {
                    section.omitted += 1
                    continue
                }
                section.lines.append(line)
                room -= cost
                remaining -= cost
            }
            if !section.lines.isEmpty || section.omitted > 0 { sections.append(section) }
        }
        self.sections = sections
        cuts = sections.filter { $0.omitted > 0 }.map { "\($0.title): \($0.omitted) more \($0.omitted == 1 ? "line" : "lines")" }
        text = Self.text(sections, cuts: cuts, isRedacted: !includesIdentifiers)
    }

    private static func text(_ sections: [Section], cuts: [String], isRedacted: Bool) -> String {
        var parts = sections.map { section in
            ([ "## " + section.title] + section.lines + (section.omitted > 0 ? ["(\(section.omitted) more lines were left out for space)"] : [])).joined(separator: "\n")
        }
        var notes = cuts.isEmpty ? [] : ["Left out for space: " + cuts.joined(separator: "; ") + "."]
        if isRedacted { notes.append("The request's identifiers (user, device, address, location, consent) are replaced by [redacted:name].") }
        if !notes.isEmpty { parts.append("## About this data\n" + notes.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    /// One line, without characters that are not seen: they hide text from the reader that the assistant would read.
    static func clean(_ line: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in line.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x0D, 0x09, 0x0B, 0x0C, 0x85, 0x2028, 0x2029: result.append(" ")
            // Controls, zero-width and directional marks, the byte order mark, variation selectors' supplement, tags, interlinear marks.
            case 0x00...0x1F, 0x7F...0x9F, 0xAD, 0x61C, 0x180E, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x206F, 0xFEFF, 0xFFF9...0xFFFB, 0xE0000...0xE0FFF: continue
            default: result.append(scalar)
            }
        }
        return String(result)
    }
}

/// Writes a snapshot's parts, the most useful first.
struct AssistantContextWriter {
    struct Part {
        var title: String
        /// The most bytes it takes.
        var limit: Int
        /// Each written when its turn comes.
        var lines: () -> [() -> String]

        init(title: String, limit: Int, lines: @escaping () -> [() -> String]) {
            self.title = title
            self.limit = limit
            self.lines = lines
        }

        init(title: String, limit: Int, text: @escaping () -> [String]) {
            self.init(title: title, limit: limit) { text().map(AssistantContextWriter.ready) }
        }
    }

    let snapshot: AssistantSnapshot
    let redactor: IdentifierRedactor

    static let urlLimit = 700
    static let excerptLine = 240

    var parts: [Part] {
        [
            Part(title: "Setup", limit: 4 << 10, text: { snapshot.setup.map { "\($0.name): \($0.value)" } }),
            Part(title: "The bid", limit: 4 << 10, text: { candidateLines }),
            Part(title: "Clicks, navigations and redirects", limit: 10 << 10, lines: { navigationLines }),
            Part(title: "Issues found in the input and while rendering", limit: 8 << 10, lines: { issueLines }),
            Part(title: "Timeline of this play (offset since its render, what, why, what it produced)", limit: 14 << 10, lines: { timelineLines }),
            Part(title: "Events that have not fired, and why", limit: 8 << 10, text: { expectedLines }),
            Part(title: "Hosts", limit: 10 << 10, text: { HostTally.lines(snapshot.entries) }),
            Part(title: "Console of the creative and the players", limit: 6 << 10, text: { consoleLines }),
            Part(title: "Network entries of this play", limit: 26 << 10, lines: { networkLines }),
            Part(title: "Earlier plays", limit: 2 << 10, text: { snapshot.earlierPlays }),
            Part(title: "VAST documents", limit: 2 << 10, text: { snapshot.vastChain }),
            Part(title: "The bid request (excerpt)", limit: 8 << 10, text: { requestLines }),
            Part(title: "The ad's markup (excerpt)", limit: 10 << 10, text: { markupLines }),
            Part(title: "The bid response (excerpt)", limit: 8 << 10, text: { responseLines }),
        ]
    }

    private var candidateLines: [String] {
        guard let bid = snapshot.candidate else { return [] }
        var lines = ["bid id: \(bid.bidID) (\(bid.id) of the response)", "format: \(bid.format.rawValue)" + (bid.size.map { ", \($0.width)×\($0.height)" } ?? ""),
                     "markup: \(Self.kind(of: bid.markup))", "price: \(bid.price) \(bid.currency)"]
        func add(_ name: String, _ value: String?) { if let value, !value.isEmpty { lines.append("\(name): \(value)") } }
        add("seat", bid.seat)
        add("impid", bid.impID)
        add("adid", bid.adID)
        add("crid (creative)", bid.creativeID)
        add("cid (campaign)", bid.campaignID)
        add("dealid", bid.dealID)
        add("adomain (advertiser)", bid.advertiserDomains.isEmpty ? nil : bid.advertiserDomains.joined(separator: ", "))
        add("bundle (advertised app)", bid.bundle)
        add("nurl (win notice) host", bid.winURL.flatMap(URLText.host))
        add("burl (billing notice) host", bid.billingURL.flatMap(URLText.host))
        add("lurl (loss notice) host", bid.lossURL.flatMap(URLText.host))
        if let ext = bid.ext { add("ext", cut(ext.serialized(), 1_500)) }
        return lines
    }

    private static func kind(of markup: AdMarkup) -> String {
        switch markup {
        case .html: "HTML"
        case .image: "image banner"
        case .native: "Native"
        case .vast(.xml): "VAST, inline"
        case let .vast(.url(url)): "VAST, by URL (\(URLText.host(url) ?? "no host"))"
        case .none: "none in the bid (the win notice or curl delivers it)"
        }
    }

    static func ready(_ line: String) -> () -> String {
        return { line }
    }

    private var issueLines: [() -> String] {
        snapshot.issues.map { issue -> () -> String in
            return { "\(issue.severity.rawValue): \(issue.code) at \(issue.path): \(cut(issue.message, 400))" }
        }
    }

    private var timelineLines: [() -> String] {
        var lines: [() -> String] = []
        if let summary = snapshot.summary { lines.append(Self.ready(summary)) }
        lines += snapshot.timeline.map { row -> () -> String in
            return { "\(row.time) \(cut(row.text, 500))" + (row.entries.isEmpty ? "" : " [entries " + row.entries.prefix(20).map { "#\($0)" }.joined(separator: " ") + "]") }
        }
        return lines
    }

    private var expectedLines: [String] {
        snapshot.expected.flatMap { group in group.items.isEmpty ? [] : ["\(group.title) (\(group.items.count))"] + group.items.map { "- " + cut($0, 300) } }
    }

    private var consoleLines: [String] {
        // Errors first; then the newest.
        let errors = snapshot.console.filter { $0.level != "info" }
        let others = snapshot.console.filter { $0.level == "info" }.suffix(40)
        return (errors.suffix(60) + others).map { "\($0.level) \($0.origin): \(cut($0.message, 400))" }
    }

    // MARK: Network

    /// More entries than a part shows: the ones that went wrong first, then the rest, each in order.
    private static let manyEntries = 120

    private var networkLines: [() -> String] {
        let numbers = Dictionary(snapshot.entries.map { ($0.id, $0.sequence) }, uniquingKeysWith: { first, _ in first })
        func wentWrong(_ entry: NetworkEntry) -> Bool { entry.isFailure || !entry.unknownMacros.isEmpty }
        let entries = snapshot.entries.count > Self.manyEntries
            ? snapshot.entries.filter(wentWrong) + snapshot.entries.filter { !wentWrong($0) } : snapshot.entries
        return entries.map { entry -> () -> String in return { line(entry, numbers: numbers) } }
    }

    private func line(_ entry: NetworkEntry, numbers: [UUID: Int]) -> String {
        var parts = ["#\(entry.sequence)"]
        if let start = snapshot.playStartedAt { parts.append(String(format: "%+.2f s", locale: Locale(identifier: "en_US_POSIX"), entry.startedAt.timeIntervalSince(start))) }
        parts.append(entry.category.rawValue)
        parts.append(Self.outcome(entry))
        parts.append("trigger: " + cut(entry.trigger, 120))
        parts.append("from: " + cut(entry.source, 120))
        if let parent = entry.parentID, let number = numbers[parent] { parts.append((entry.isRedirectHop ? "redirected from #" : "caused by #") + String(number)) }
        parts.append(entry.method + " " + url(entry.url))
        if !entry.unknownMacros.isEmpty { parts.append("macros left unreplaced: " + entry.unknownMacros.prefix(8).joined(separator: " ")) }
        if !entry.replacedMacros.isEmpty { parts.append("macros replaced: " + entry.replacedMacros.prefix(8).joined(separator: " ")) }
        if let note = entry.note, !note.isEmpty { parts.append("note: " + cut(note, 300)) }
        return parts.joined(separator: " | ")
    }

    /// What became of it.
    static func outcome(_ entry: NetworkEntry) -> String {
        let took = entry.duration.map { String(format: " in %.0f ms", locale: Locale(identifier: "en_US_POSIX"), min(1e9, $0 * 1_000)) } ?? ""
        switch entry.state {
        case .pending: return "in flight"
        case let .completed(status):
            let size = entry.responseBytes.map { ", \($0) bytes" } ?? ""
            return (entry.delivery == .local ? "loaded on this Mac" : status > 0 ? "HTTP \(status)" : "loaded") + took + size + (entry.mimeType.map { ", \($0)" } ?? "")
        case let .failed(message): return "failed: " + short(message, 400) + took
        case .blocked: return entry.delivery == .offline ? "recorded, not sent (Offline)" : "blocked by the simulator, not sent"
        case .simulated:
            if entry.delivery == .browser { return "opened in the Mac's browser" }
            return "recorded, NOT sent (\(entry.sessionMode == .real ? "Real mode" : "Simulated mode"))"
        }
    }

    /// Host and path, then every parameter by name with its value as far as it may be shown.
    private func url(_ url: String) -> String {
        guard url.contains("://") else { return cut(url, Self.urlLimit) }
        var text = (URLText.scheme(url) ?? "") + "://" + URLText.hostAndPath(url)
        let items = URLText.queryItems(url)
        if !items.isEmpty {
            text += " ? " + items.prefix(40).map { item in
                item.value.isEmpty ? item.name : item.name + "=" + Self.short(redactor.value(item.value, ofParameter: item.name), 100)
            }.joined(separator: " & ")
            if items.count > 40 { text += " & … \(items.count - 40) more parameters" }
        }
        return cut(text, Self.urlLimit)
    }

    /// The click-through chain: what started it (a press in the ad, or the page by itself), and where it went.
    private var navigationLines: [() -> String] {
        let automatic = snapshot.entries.filter { $0.trigger.hasPrefix(Self.automaticTrigger) }
        let clicks = snapshot.entries.filter { $0.category == .click }
        let navigations = snapshot.entries.filter { $0.category == .navigation && !$0.trigger.hasPrefix(Self.automaticTrigger) }
        let numbers = Dictionary(snapshot.entries.map { ($0.id, $0.sequence) }, uniquingKeysWith: { first, _ in first })
        let counted = "Counted: \(clicks.count) click trackers, \(navigations.count) navigations not blocked, \(automatic.count) automatic redirects the ad tried "
            + "without a press (blocked)."
        var lines = ([counted] + snapshot.foreground).map(Self.ready)
        lines += automatic.map { entry -> () -> String in return { "AUTOMATIC " + line(entry, numbers: numbers) } }
        lines += (navigations + clicks).map { entry -> () -> String in return { line(entry, numbers: numbers) } }
        return snapshot.entries.isEmpty && snapshot.foreground.isEmpty ? [] : lines
    }

    /// The monitor's trigger of a navigation the creative tried by itself.
    static let automaticTrigger = "auto-redirect blocked"

    // MARK: Excerpts

    private var requestLines: [String] {
        guard !snapshot.request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let text = redactor.isActive ? RequestIdentifiers.redacted(snapshot.request) : RequestIdentifiers.parse(snapshot.request)?.serialized()
        return text.map { wrapped($0) } ?? ["The pasted request is not JSON: it is left out."]
    }

    private var markupLines: [String] {
        guard let bid = snapshot.candidate else { return [] }
        return switch bid.markup {
        case let .html(text), let .native(text), let .vast(.xml(text)): wrapped(text)
        case let .image(image): ["image: " + image.imageURL, "link: " + (image.link?.url ?? "none")]
        case let .vast(.url(url)): [url]
        case .none: []
        }
    }

    /// Without the markup, which is shown above.
    private var responseLines: [String] {
        guard case let .object(members)? = try? JSONValue.parse(JSONEscapedText.unescaped(snapshot.response)?.text ?? snapshot.response) else { return [] }
        return wrapped(withoutMarkup(.object(members), depth: 0).serialized())
    }

    private func withoutMarkup(_ value: JSONValue, depth: Int) -> JSONValue {
        guard depth <= JSONValue.maxNestingDepth else { return .null }
        switch value {
        case let .object(members):
            return .object(members.reduce(into: [:]) { result, member in
                let isMarkup = ["adm", "admn", "admobject"].contains(member.key.lowercased())
                result[member.key] = isMarkup ? .string("(see the ad's markup)") : withoutMarkup(member.value, depth: depth + 1)
            })
        case let .array(values): return .array(values.prefix(50).map { withoutMarkup($0, depth: depth + 1) })
        case let .string(text): return .string(cut(text, 1_000))
        default: return value
        }
    }

    /// Long text as lines, so a cut falls between lines — and never inside an identifier: those go first.
    private func wrapped(_ text: String) -> [String] {
        // More than any limit keeps.
        let text = redactor.redact(text.utf8.count > 200_000 ? String(decoding: text.utf8.prefix(200_000), as: UTF8.self) : text)
        var lines: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            var rest = line.drop { $0 == " " || $0 == "\t" }
            while !rest.isEmpty {
                lines.append(String(rest.prefix(Self.excerptLine)))
                rest = rest.dropFirst(Self.excerptLine)
            }
        }
        return lines
    }

    /// Redacted, then cut: half an identifier is not left over.
    private func cut(_ text: String, _ limit: Int) -> String { Self.short(redactor.redact(text), limit) }

    static func short(_ text: String, _ limit: Int) -> String {
        text.utf8.count <= limit ? text : String(text.prefix(limit)) + "…"
    }
}

/// Who was contacted, or would have been: per host, what for, how it went, how its paths look, and which parameters it
/// gets — what "who may be paying for this ad" is answered from.
enum HostTally {
    private struct Entry {
        var categories: [String: Int] = [:]
        var outcomes: [String: Int] = [:]
        var paths: [String] = []
        var parameters: [String] = []
        var macros: [String] = []
        var count = 0
        var first = 0
    }

    static let maxHosts = 60

    static func lines(_ entries: [NetworkEntry]) -> [String] {
        var tally: [String: Entry] = [:]
        for entry in entries {
            guard let host = URLText.host(entry.url), !host.isEmpty else { continue }
            var item = tally[host] ?? Entry(first: entry.sequence)
            item.count += 1
            item.categories[entry.category.rawValue, default: 0] += 1
            item.outcomes[outcome(entry), default: 0] += 1
            add(shape(entry.url), to: &item.paths, limit: 4)
            for parameter in URLText.queryItems(entry.url) { add(String(parameter.name.prefix(40)), to: &item.parameters, limit: 24) }
            for macro in entry.replacedMacros + entry.unknownMacros { add(String(macro.prefix(40)), to: &item.macros, limit: 8) }
            tally[host] = item
        }
        let hosts = tally.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.value.first < $1.value.first }
        var lines = hosts.prefix(maxHosts).map { host, item in
            var parts = ["\(host): \(item.count)", counts(item.categories), counts(item.outcomes), "paths " + item.paths.joined(separator: " ")]
            if !item.parameters.isEmpty { parts.append("parameters " + item.parameters.joined(separator: " ")) }
            if !item.macros.isEmpty { parts.append("macros " + item.macros.joined(separator: " ")) }
            return parts.joined(separator: " | ")
        }
        if hosts.count > maxHosts { lines.append("… \(hosts.count - maxHosts) more hosts") }
        return lines
    }

    private static func outcome(_ entry: NetworkEntry) -> String {
        switch entry.state {
        case .pending: "in flight"
        case let .completed(status): status >= 400 ? "HTTP \(status)" : entry.delivery == .local ? "local" : "answered"
        case .failed: "failed"
        case .blocked: "blocked"
        case .simulated: "recorded, not sent"
        }
    }

    private static func add(_ text: String, to list: inout [String], limit: Int) {
        if list.count < limit, !list.contains(text) { list.append(text) }
    }

    private static func counts(_ counts: [String: Int]) -> String {
        counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { $0.value > 1 ? "\($0.key) ×\($0.value)" : $0.key }.joined(separator: ", ")
    }

    /// `/v1/imp/{hex}/{n}.gif`: what is the same in every URL of its kind.
    static func shape(_ url: String) -> String {
        let hostAndPath = URLText.hostAndPath(url)
        guard let slash = hostAndPath.firstIndex(of: "/") else { return "/" }
        let segments = hostAndPath[slash...].split(separator: "/", omittingEmptySubsequences: true)
        return "/" + segments.prefix(6).map { shape(ofSegment: $0) }.joined(separator: "/") + (segments.count > 6 ? "/…" : "")
    }

    private static func shape(ofSegment segment: Substring) -> String {
        let stem = segment.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first ?? segment
        let end = stem.count < segment.count ? String(segment.dropFirst(stem.count).prefix(12)) : ""
        if !stem.isEmpty, stem.allSatisfy({ $0.isASCII && $0.isNumber }) { return "{n}" + end }
        if stem.wholeMatch(of: /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/) != nil { return "{uuid}" + end }
        if stem.count >= 16, stem.allSatisfy({ $0.isHexDigit }) { return "{hex}" + end }
        if stem.count > 28 { return "{…}" + end }
        return String(segment.prefix(40))
    }
}
