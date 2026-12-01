import Foundation

/// What an answer cost, as the command says.
public struct AssistantUsage: Sendable, Hashable, Codable {
    public var inputTokens: Int?
    public var outputTokens: Int?
    /// As the command computed it; on a subscription nothing is billed per question.
    public var costUSD: Double?

    public init(inputTokens: Int? = nil, outputTokens: Int? = nil, costUSD: Double? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.costUSD = costUSD
    }

    public var isEmpty: Bool { inputTokens == nil && outputTokens == nil && costUSD == nil }
}

/// Why there is no (whole) answer.
public enum AssistantFailure: Error, Sendable, Hashable {
    case offline
    case notInstalled
    case notRunnable(String)
    /// The installed version cannot run safely: what it lacks.
    case tooOld(version: String?, missing: [String])
    case notSignedIn(String)
    case rateLimited(String)
    case noNetwork(String)
    case unknownFlag(String)
    case timedOut(seconds: Int)
    case stopped
    case tooMuchOutput
    case crashed(signal: Int32)
    /// The command tried to use a tool and was stopped.
    case triedTool(String)
    case noAnswer
    case other(String)

    public var title: String {
        switch self {
        case .offline: "Offline"
        case .notInstalled: "Not installed"
        case .notRunnable: "The command does not run"
        case .tooOld: "The command is too old"
        case .notSignedIn: "Not signed in"
        case .rateLimited: "Limit reached"
        case .noNetwork: "No connection"
        case .unknownFlag: "The command does not know an option"
        case .timedOut: "Out of time"
        case .stopped: "Stopped"
        case .tooMuchOutput: "Too much output"
        case .crashed: "The command crashed"
        case .triedTool: "Stopped: it tried to use a tool"
        case .noAnswer: "No answer"
        case .other: "The command failed"
        }
    }

    /// In plain words, with what to do about it.
    public func explanation(_ provider: AssistantProvider) -> String {
        switch self {
        case .offline:
            return "This window is Offline: nothing is loaded or sent, and the \(provider.title) command would talk to \(provider.company). "
                + "Switch to Simulated to ask."
        case .notInstalled:
            return "The \(provider.command) command was not found. Install it, or choose its path in Settings ▸ Assistant."
        case let .notRunnable(reason): return "The \(provider.command) command cannot be used: \(reason)" + (reason.hasSuffix(".") ? "" : ".")
        case let .tooOld(version, missing):
            return "\(provider.title) \(version ?? "of this version") has no \(missing.joined(separator: ", ")): without it the app cannot be sure "
                + "that it uses no tools. Update it, then use “Detect again” in Settings ▸ Assistant."
        case let .notSignedIn(detail): return "Sign in with “\(provider.signInCommand)” in Terminal, then ask again." + Self.said(provider, detail)
        case let .rateLimited(detail): return "\(provider.company) refuses more questions for now." + Self.said(provider, detail)
        case let .noNetwork(detail): return "The \(provider.command) command could not reach \(provider.company)." + Self.said(provider, detail)
        case let .unknownFlag(detail):
            return "This version of \(provider.title) does not know an option the app needs. Update it." + Self.said(provider, detail)
        case let .timedOut(seconds): return "No complete answer within \(seconds) s. The time limit is in Settings ▸ Assistant."
        case .stopped: return "You stopped it."
        case .tooMuchOutput: return "The command wrote more than the app reads, and was stopped."
        case let .crashed(signal): return "The \(provider.command) command ended by signal \(signal)."
        case let .triedTool(name): return "It was told to use no tools and tried “\(name)”, so the app ended it. Nothing it wanted to do was done by the app."
        case .noAnswer: return "The command ended without an answer."
        case let .other(detail): return detail.isEmpty ? "The command failed without saying why." : detail
        }
    }

    private static func said(_ provider: AssistantProvider, _ detail: String) -> String {
        detail.isEmpty ? "" : " It said: “\(detail)”"
    }

    /// What a command's own words mean.
    public static func classify(_ message: String) -> AssistantFailure {
        let detail = CLIText.plain(message, limit: 300)
        let text = detail.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if has(["unknown option", "unexpected argument", "unrecognized option", "unrecognized subcommand", "unknown feature flag",
                "unknown configuration field", "invalid value for", "argument missing"]) { return .unknownFlag(detail) }
        if has(["rate limit", "rate_limit", "usage limit", "limit reached", "too many requests", "429", "quota", "credit balance", "hit your limit",
                "overloaded", "529"]) { return .rateLimited(detail) }
        if has(["not logged in", "/login", "login required", "invalid api key", "invalid x-api-key", "authentication", "unauthorized", "401",
                "oauth token", "token has expired", "codex login", "sign in", "missing bearer", "refresh token", "api key"]) { return .notSignedIn(detail) }
        if has(["enotfound", "econnrefused", "econnreset", "etimedout", "could not resolve", "getaddrinfo", "connection error", "fetch failed",
                "error sending request", "network is unreachable", "network error", "stream disconnected", "dns error", "failed to lookup",
                "unable to connect", "connection refused"]) { return .noNetwork(detail) }
        return .other(detail)
    }
}

/// What a running question reports.
public enum AssistantEvent: Sendable, Equatable {
    /// The model that answers, when the command says so.
    case model(String)
    /// Something is going on before the answer (it thinks, it retries): a short word for it.
    case status(String)
    /// The next piece of the answer.
    case text(String)
    case usage(AssistantUsage)
    /// The last event: the answer is whole.
    case finished
    /// The last event: the answer is missing or incomplete.
    case failed(AssistantFailure)
}
