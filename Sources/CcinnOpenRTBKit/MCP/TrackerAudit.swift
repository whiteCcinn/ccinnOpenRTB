import Foundation
import RTBKit

/// Every tracker a delivery declares, and what can be said about it without sending it (pure): "can the tracking of this
/// delivery report?".
public struct TrackerAudit: Sendable, Hashable {
    /// What became of a tracker in a play.
    public enum State: Sendable, Hashable {
        /// Its event fired: what the recorded request came to, and its Network entry.
        case fired(outcome: String, entry: Int?)
        /// It happens later, by itself or when the user acts: when.
        case notYet(String)
        /// It does not happen in this play, and why.
        case cannot(String)
        /// Nothing was rendered.
        case notRendered

        public var name: String {
            switch self {
            case .fired: "fired"
            case .notYet: "not_yet"
            case .cannot: "cannot_fire_here"
            case .notRendered: "not_rendered"
            }
        }
    }

    public struct Tracker: Sendable, Hashable, Identifiable {
        public var id: Int
        /// Of the event that fires it.
        public var event: String
        public var category: TrackerCategory
        public var template: String
        public var url: String
        /// Where the plan read it ("bid 0.0 › burl").
        public var source: String
        /// Where it is in the pasted response.
        public var path: String
        public var isScript: Bool
        public var state: State
        public var findings: [TrackerFinding]

        public var worst: TrackerFinding.Severity? { findings.map(\.severity).max() }
    }

    /// A request of an event, with the URL as it would be sent.
    public struct Request: Sendable, Hashable {
        public var category: TrackerCategory
        public var template: String
        public var url: String
        public var source: String
        public var isScript: Bool
        public var unknownMacros: [String]

        public init(_ request: TrackerRequest) {
            (category, template, url, source) = (request.category, request.template, request.url, request.source)
            (isScript, unknownMacros) = (request.isScript, request.unknownMacros)
        }

        /// Without its expanded URL: an ended play's.
        public init(_ request: ExpectedEvent.Request) {
            (category, template, url, source) = (request.category, request.template, request.template, request.source)
            (isScript, unknownMacros) = (request.isScript, request.unknownMacros)
        }
    }

    /// A request recorded in the play.
    public struct Fired: Sendable, Hashable {
        public var event: AdLifecycleEvent?
        public var template: String
        public var url: String
        public var outcome: String
        public var entry: Int

        public init(event: AdLifecycleEvent?, template: String, url: String, outcome: String, entry: Int) {
            self.event = event
            self.template = template
            self.url = url
            self.outcome = outcome
            self.entry = entry
        }
    }

    public struct Delivery: Sendable {
        public var catalogue: ExpectedEvents.Catalogue
        /// What an event would send; `nil`: what the catalogue kept.
        public var plan: (@Sendable (AdLifecycleEvent) -> [TrackerRequest])?
        /// What happened; `nil`: nothing was rendered.
        public var progress: ExpectedEvents.Progress?
        public var fired: [Fired]
        public var isSecure: Bool?
        public var titles: @Sendable (ExpectedEvent) -> String
        public var candidate: AdCandidate?
        public var kind: InputKind

        public init(catalogue: ExpectedEvents.Catalogue, plan: (@Sendable (AdLifecycleEvent) -> [TrackerRequest])?, progress: ExpectedEvents.Progress?,
                    fired: [Fired] = [], isSecure: Bool? = nil, candidate: AdCandidate?, kind: InputKind,
                    titles: @escaping @Sendable (ExpectedEvent) -> String) {
            self.catalogue = catalogue
            self.plan = plan
            self.progress = progress
            self.fired = fired
            self.isSecure = isSecure
            self.candidate = candidate
            self.kind = kind
            self.titles = titles
        }
    }

    /// Declared trackers and click-through destinations, in the order their events happen.
    public var trackers: [Tracker] = []
    /// About the delivery as a whole.
    public var notes: [TrackerFinding] = []
    /// Trackers not listed (`limit`).
    public var omitted = 0

    static let limit = 1_000

    public init(_ delivery: Delivery) {
        var fired = delivery.fired
        var seen: [String: [Int]] = [:]
        for event in delivery.catalogue.events {
            let planned = event.event.flatMap { delivery.plan?($0) }.map { $0.map(Request.init) }
            let requests = planned ?? event.requests.map(Request.init)
            for request in requests {
                guard trackers.count < Self.limit else {
                    omitted += 1
                    continue
                }
                trackers.append(tracker(request, of: event, in: delivery, fired: &fired))
                let key = delivery.titles(event) + "\n" + request.template
                if request.category != .navigation { seen[key, default: []].append(trackers.count - 1) }
            }
        }
        omitted += delivery.catalogue.omitted
        for indices in seen.values where indices.count > 1 {
            let ids = indices.map { "T\(trackers[$0].id)" }.joined(separator: ", ")
            for index in indices {
                trackers[index].findings.append(TrackerFinding(.warning, "duplicate", "Declared \(indices.count) times for this event (\(ids)): it is counted \(indices.count) times."))
            }
        }
        notes = Self.notes(trackers, delivery)
    }

    private func tracker(_ request: Request, of event: ExpectedEvent, in delivery: Delivery, fired: inout [Fired]) -> Tracker {
        var state = State.notRendered
        var url = request.url
        if let progress = delivery.progress {
            let events = Set([event.event].compactMap { $0 } + event.aliases)
            let match = fired.firstIndex { recorded in
                recorded.template == request.template && (recorded.event.map { events.contains($0) || Self.isSameKind($0, event) } ?? false)
            }
            if let match {
                let recorded = fired.remove(at: match)
                state = .fired(outcome: recorded.outcome, entry: recorded.entry)
                url = recorded.url
            } else {
                switch ExpectedEvents.state(of: event, in: progress) {
                case .fired: state = .fired(outcome: "recorded (its Network entry is gone)", entry: nil)
                case let .notYet(text): state = progress.hasEnded ? .cannot("the play ended before: " + text) : .notYet(text)
                case let .notApplicable(text), let .blocked(text): state = .cannot(text)
                }
            }
        } else if case let .never(text) = event.moment {
            state = .cannot(text)
        }
        var findings: [TrackerFinding] = []
        if request.isScript {
            findings.append(TrackerFinding(.note, "script", "A script tracker: it runs in Real mode only, so what it sends cannot be known here."))
        }
        if !request.isScript || URLText.scheme(request.url) != nil {
            findings += TrackerURLCheck.findings(template: request.template, url: url, unknownMacros: request.unknownMacros, isSecure: delivery.isSecure,
                                                 isNavigation: request.category == .navigation)
        }
        return Tracker(id: trackers.count + 1, event: delivery.titles(event), category: request.category, template: request.template, url: url,
                       source: request.source, path: Self.path(of: request, delivery), isScript: request.isScript, state: state, findings: findings)
    }

    /// One expected error, loss or verification stands for every code (`ExpectedEvent`).
    private static func isSameKind(_ event: AdLifecycleEvent, _ expected: ExpectedEvent) -> Bool {
        switch (event, expected.event) {
        case let (.error(_, lhs), .error(_, rhs)?): lhs == rhs
        case (.loss, .loss?): true
        case let (.verificationNotExecuted(lhsAd, lhs, _), .verificationNotExecuted(rhsAd, rhs, _)?): lhsAd == rhsAd && lhs == rhs
        default: false
        }
    }

    /// A JSON pointer into the pasted response: exact for the notices, the markup's for what is inside it.
    static func path(of request: Request, _ delivery: Delivery) -> String {
        let root: String
        let isThree: Bool
        switch delivery.kind {
        case .bidResponse(.v2): (root, isThree) = ("", false)
        case .bidResponse(.v3): (root, isThree) = ("/openrtb/response", true)
        default: return ""
        }
        guard let candidate = delivery.candidate else { return "" }
        let indices = candidate.id.split(separator: ".").compactMap { Int($0) }
        guard indices.count == 2 else { return "" }
        let bid = root + "/seatbid/\(indices[0])/bid/\(indices[1])"
        let parts = request.source.components(separatedBy: " › ")
        switch parts.count > 1 ? parts[1] : "" {
        case "win notice": return bid + (isThree ? "/purl" : "/nurl")
        case "burl": return bid + "/burl"
        case "lurl": return bid + "/lurl"
        case "display" where isThree:
            let rest = parts.dropFirst().map { $0.replacingOccurrences(of: "[", with: "/").replacingOccurrences(of: "]", with: "") }
            return bid + "/media/ad/" + rest.joined(separator: "/")
        default: return bid + (isThree ? "/media/ad" : "/adm")
        }
    }

    private static func notes(_ trackers: [Tracker], _ delivery: Delivery) -> [TrackerFinding] {
        var notes: [TrackerFinding] = []
        let categories = Set(trackers.map(\.category))
        let isResponse: Bool
        if case .bidResponse = delivery.kind { isResponse = true } else { isResponse = false }
        if isResponse, !categories.contains(.billing) {
            notes.append(TrackerFinding(.note, "no_burl", "The bid has no billing notice (burl): who bills, and on what, must be agreed otherwise."))
        }
        if isResponse, !categories.contains(.win) { notes.append(TrackerFinding(.note, "no_nurl", "The bid has no win notice (nurl).")) }
        if !categories.contains(.impression) {
            if case .html? = delivery.candidate?.markup {
                notes.append(TrackerFinding(.note, "html_trackers", "HTML markup declares no trackers: its pixels and scripts load as the page runs. Simulated mode blocks or records them as the creative's own requests (get_network)."))
            } else {
                notes.append(TrackerFinding(.warning, "no_impression", "No impression tracker is declared."))
            }
        }
        switch delivery.candidate?.markup {
        case .vast(.url)? where delivery.progress == nil:
            notes.append(TrackerFinding(.warning, "vast_by_url", "The VAST is at a URL that was not loaded: its trackers are known once it is rendered."))
        case .none?:
            notes.append(TrackerFinding(.warning, "markup_elsewhere", "The markup is delivered by the win notice or curl: its trackers are known once that is loaded."))
        default: break
        }
        return notes
    }

    // MARK: Conclusions

    public func count(_ severity: TrackerFinding.Severity) -> Int { trackers.count { $0.worst == severity } }
    public var clean: Int { trackers.count { ($0.worst ?? .note) < .warning } }

    /// What no check without sending can tell.
    public static let unknowable = """
    Not known without sending: whether a server answers (status, redirects, TLS), whether it accepts these values, and what a script tracker sends. Simulated and \
    Offline never send a tracker; only Real mode, which the user alone can enter and confirm in the app, gets a status.
    """
}
