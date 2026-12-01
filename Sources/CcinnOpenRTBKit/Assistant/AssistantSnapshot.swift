import Foundation
import RTBKit

/// What a session holds when a question is asked: plain values, taken on the main actor, read off it.
public struct AssistantSnapshot: Sendable {
    public struct Fact: Sendable, Hashable {
        public var name: String
        public var value: String

        public init(_ name: String, _ value: String) {
            self.name = name
            self.value = value
        }
    }

    /// One row of the play's timeline.
    public struct Row: Sendable, Hashable {
        /// `+0.18 s`, or the time of day before any play.
        public var time: String
        public var text: String
        /// The Network entries it produced, by number.
        public var entries: [Int]

        public init(time: String, text: String, entries: [Int] = []) {
            self.time = time
            self.text = text
            self.entries = entries
        }
    }

    /// Events that have not fired, by why.
    public struct Expected: Sendable, Hashable {
        public var title: String
        public var items: [String]

        public init(title: String, items: [String]) {
            self.title = title
            self.items = items
        }
    }

    public struct ConsoleLine: Sendable, Hashable {
        public var level: String
        public var origin: String
        public var message: String

        public init(level: String, origin: String, message: String) {
            self.level = level
            self.origin = origin
            self.message = message
        }
    }

    /// The device, the placement, the mode, the play.
    public var setup: [Fact]
    public var candidate: AdCandidate?
    public var issues: [ValidationIssue]
    public var timeline: [Row]
    /// `5 of 9 expected events fired · …`.
    public var summary: String?
    public var expected: [Expected]
    /// The plays before this one, a line each.
    public var earlierPlays: [String]
    /// The play's requests, in order.
    public var entries: [NetworkEntry]
    public var playStartedAt: Date?
    /// What a click opened on the device, and where it is now.
    public var foreground: [String]
    public var console: [ConsoleLine]
    public var response: String
    public var request: String
    /// The requests of earlier plays, and of this one if it was edited since: their identifiers may be in what was recorded.
    public var earlierRequests: [String] = []
    /// The VAST documents the resolution went through, outermost first.
    public var vastChain: [String]
    /// The macro values in use (some identify a person).
    public var macros: MacroContext?

    public init(setup: [Fact] = [], candidate: AdCandidate? = nil, issues: [ValidationIssue] = [], timeline: [Row] = [], summary: String? = nil,
                expected: [Expected] = [], earlierPlays: [String] = [], entries: [NetworkEntry] = [], playStartedAt: Date? = nil, foreground: [String] = [],
                console: [ConsoleLine] = [], response: String = "", request: String = "", vastChain: [String] = [], macros: MacroContext? = nil) {
        self.setup = setup
        self.candidate = candidate
        self.issues = issues
        self.timeline = timeline
        self.summary = summary
        self.expected = expected
        self.earlierPlays = earlierPlays
        self.entries = entries
        self.playStartedAt = playStartedAt
        self.foreground = foreground
        self.console = console
        self.response = response
        self.request = request
        self.vastChain = vastChain
        self.macros = macros
    }

    /// The identifiers of the request it holds.
    public var identifiers: [RequestIdentifier] {
        let read = RequestIdentifiers.read([request] + earlierRequests)
        return macros.map { RequestIdentifiers.adding(macros: $0, to: read) } ?? read
    }

    /// There is something to ask about.
    public var isEmpty: Bool { candidate == nil && timeline.isEmpty && response.isEmpty && issues.isEmpty }
}
