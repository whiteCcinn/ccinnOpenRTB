import Foundation

/// The bounds of the coding-agent bridge: nothing a client sends or asks for is unbounded.
public enum AgentLimits {
    /// One message from a client: a tool's two documents, escaped.
    public static let messageBytes = 12 << 20
    /// The response and the request a tool takes, each.
    public static let documentBytes = 4 << 20
    /// One message to a client: a picture is the largest.
    public static let answerBytes = 24 << 20
    /// Text of one result; what is left out is said. An agent's own limit for a tool is around 25,000 tokens.
    public static let resultCharacters = 40_000
    /// Data of one result besides its text.
    public static let structuredBytes = 24_000
    /// What a client that does not read may have waiting before it is disconnected.
    public static let pendingOutputBytes = 64 << 20
    public static let clients = 8
    /// Calls of one client at once.
    public static let concurrentCalls = 4
    /// Requests a proxy runs at once.
    public static let concurrentRequests = 16
    /// Messages of one client waiting to be read.
    public static let queuedMessages = 40
    public static let callsPerMinute = 240
    /// Renders and interactions of one client.
    public static let actionsPerMinute = 60
    public static let helloSeconds = 15.0
    /// The longest a tool may wait for something to happen.
    public static let waitSeconds = 45.0
    /// The proxy gives up on an answer.
    public static let answerSeconds = 90.0
    /// Windows opened for agents.
    public static let agentWindows = 3
    /// Client names and versions are shown in the app.
    public static let nameCharacters = 60
    public static let pictureBytes = 12 << 20
    public static let questionCharacters = 4_000
    public static let answerCharacters = 40_000
    public static let references = 50
}

/// At most `limit` uses in any `window` seconds (a sliding log, bounded by `limit`).
public struct RateLimiter: Sendable {
    public let limit: Int
    public let window: Double
    private var uses: [Double] = []

    public init(limit: Int, window: Double = 60) {
        self.limit = max(1, limit)
        self.window = window
    }

    /// Whether another use at `now` (monotonic seconds) is allowed; counts it when it is.
    public mutating func allow(at now: Double) -> Bool {
        uses.removeAll { now - $0 >= window }
        guard uses.count < limit else { return false }
        uses.append(now)
        return true
    }
}

extension String {
    /// The first `count` characters, saying how many were left out.
    public func bounded(to count: Int) -> String {
        guard let end = index(startIndex, offsetBy: max(0, count), limitedBy: endIndex), end < endIndex else { return self }
        return self[..<end] + "\n… \(distance(from: end, to: endIndex)) more characters were left out"
    }

    /// One line of at most `count` characters without control or formatting characters: what a client may put into the
    /// app's windows.
    public func label(_ count: Int) -> String {
        let plain = unicodeScalars.map { scalar -> Character in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: " "
            default: Character(scalar)
            }
        }
        let text = String(plain).trimmingCharacters(in: .whitespaces)
        return text.count > count ? String(text.prefix(count)) + "…" : text
    }
}
