import Foundation
import RTBKit

/// Splits bytes into lines, whatever pieces they come in: a line ends at LF (a CR before it is dropped), so a UTF-8
/// character cut between two pieces is whole again in its line. A line longer than `maxBytes` is dropped, and counted.
public struct CLILineSplitter: Sendable {
    private let maxBytes: Int
    private var pending = Data()
    private var isSkipping = false
    public private(set) var droppedLines = 0

    public init(maxBytes: Int = 4 << 20) {
        self.maxBytes = max(1, maxBytes)
    }

    public mutating func append(_ data: Data) -> [Data] {
        var lines: [Data] = []
        var start = data.startIndex
        while start < data.endIndex {
            guard let end = data[start...].firstIndex(of: 0x0A) else {
                keep(data[start...])
                break
            }
            keep(data[start..<end])
            take(into: &lines)
            start = data.index(after: end)
        }
        return lines
    }

    /// The last line, when the output does not end with LF.
    public mutating func finish() -> [Data] {
        var lines: [Data] = []
        take(into: &lines)
        return lines
    }

    private mutating func keep(_ part: Data) {
        guard !isSkipping else { return }
        if pending.count + part.count > maxBytes {
            pending = Data()
            isSkipping = true
        } else {
            pending.append(part)
        }
    }

    private mutating func take(into lines: inout [Data]) {
        defer {
            pending = Data()
            isSkipping = false
        }
        if isSkipping {
            droppedLines += 1
            return
        }
        if pending.last == 0x0D { pending.removeLast() }
        if !pending.isEmpty { lines.append(pending) }
    }
}

/// Reads a command's machine output, line by line (pure). A line that is not JSON, or is of a kind it does not know, is no
/// error: versions differ. An attempt to use a tool always is one (`AssistantFailure.triedTool`).
public struct AssistantStreamParser: Sendable {
    /// More answer than anyone reads.
    public static let maxAnswerBytes = 400_000

    private let provider: AssistantProvider
    /// Tools the question may use (`AssistantProjectFolder`).
    private let allowedTools: Set<String>
    private var answerBytes = 0
    private var isFull = false
    /// Claude: the messages whose text came in pieces (the whole message follows).
    private var streamed: Set<String> = []
    private var currentMessage = ""
    /// Codex: what came of each message item.
    private var itemText: [String: String] = [:]
    /// What the command said went wrong on its way, for an end without an answer.
    public private(set) var lastError: String?
    public private(set) var hasAnswer = false
    /// The command said it was done.
    public private(set) var isDone = false

    public init(_ provider: AssistantProvider, allowedTools: Set<String> = []) {
        self.provider = provider
        self.allowedTools = allowedTools
    }

    public mutating func consume(_ line: Data) -> [AssistantEvent] {
        guard case let .object(object)? = try? JSONValue.parse(line) else {
            let text = CLIText.plain(String(decoding: line, as: UTF8.self), limit: 300)
            if !text.isEmpty { lastError = text }
            return []
        }
        switch provider {
        case .claude: return claude(object)
        case .codex: return codex(object)
        }
    }

    // MARK: Claude (`--output-format stream-json --include-partial-messages`)

    private mutating func claude(_ object: [String: JSONValue]) -> [AssistantEvent] {
        switch object.text("type") {
        case "system": return claudeSystem(object)
        case "stream_event": return object.object("event").map { claudeEvent($0) } ?? []
        case "assistant": return object.object("message").map { claudeMessage($0) } ?? []
        case "result": return claudeResult(object)
        default: return []
        }
    }

    private mutating func claudeSystem(_ object: [String: JSONValue]) -> [AssistantEvent] {
        switch object.text("subtype") {
        case "init":
            // The command says what it has before it asks its service: with any tool, it was not run as the app meant.
            if let tool = object.array("tools").first(where: { !allowedTools.contains($0.stringValue ?? "") }) { return tried(tool.stringValue ?? "a tool") }
            if let server = object.array("mcp_servers").first { return tried("the MCP server " + (server.member("name")?.stringValue ?? "")) }
            return object.text("model").map { [.model($0)] } ?? []
        case "api_retry":
            lastError = object.text("error") ?? lastError
            return [.status("Trying again…")]
        default: return []
        }
    }

    private mutating func claudeEvent(_ event: [String: JSONValue]) -> [AssistantEvent] {
        switch event.text("type") {
        case "message_start":
            currentMessage = event.object("message")?.text("id") ?? ""
            return separator()
        case "content_block_start":
            guard let block = event.object("content_block"), let type = block.text("type") else { return [] }
            if Self.isTool(type) { return used(block.text("name") ?? type) }
            return type.contains("thinking") ? [.status("Thinking…")] : []
        case "content_block_delta":
            guard let delta = event.object("delta") else { return [] }
            if delta.text("type") == "input_json_delta", allowedTools.isEmpty { return tried("a tool") }
            guard delta.text("type") == "text_delta", let text = delta.text("text") else { return [] }
            streamed.insert(currentMessage)
            return answer(text)
        default: return []
        }
    }

    private mutating func claudeMessage(_ message: [String: JSONValue]) -> [AssistantEvent] {
        var events: [AssistantEvent] = []
        for case let .object(block) in message.array("content") {
            guard let type = block.text("type") else { continue }
            if Self.isTool(type) {
                let events = used(block.text("name") ?? type)
                if isDone { return events }
            }
            // A version that does not stream says it only here.
            if type == "text", let text = block.text("text"), !streamed.contains(message.text("id") ?? "") { events += separator() + answer(text) }
        }
        return events
    }

    private mutating func claudeResult(_ object: [String: JSONValue]) -> [AssistantEvent] {
        isDone = true
        var events: [AssistantEvent] = []
        let usage = object.object("usage")
        let spent = AssistantUsage(inputTokens: usage.flatMap(Self.claudeInput), outputTokens: usage?.integer("output_tokens"),
                                   costUSD: object.number("total_cost_usd"))
        if !spent.isEmpty { events.append(.usage(spent)) }
        let isError = object["is_error"] == .bool(true) || object.text("subtype")?.hasPrefix("error") == true
        if isError {
            let messages = object.array("errors").compactMap(\.stringValue)
            let message = object.text("result") ?? messages.first ?? lastError ?? object.text("subtype") ?? ""
            return events + [.failed(AssistantFailure.classify(message))]
        }
        if !hasAnswer, let text = object.text("result") { events += answer(text) }
        return events + [hasAnswer ? .finished : .failed(.noAnswer)]
    }

    /// What was read from a cache was read.
    private static func claudeInput(_ usage: [String: JSONValue]) -> Int? {
        let parts = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].compactMap { usage.integer($0) }
        return parts.isEmpty ? nil : parts.reduce(0) { $0.addingReportingOverflow($1).partialValue }
    }

    private static func isTool(_ type: String) -> Bool { type.contains("tool_use") || type.contains("tool_result") }

    // MARK: Codex (`exec --json`)

    private mutating func codex(_ object: [String: JSONValue]) -> [AssistantEvent] {
        switch object.text("type") {
        case "turn.started": return [.status("Thinking…")]
        case "item.started", "item.updated", "item.completed": return object.object("item").map { codexItem($0) } ?? []
        case "turn.completed":
            isDone = true
            let usage = object.object("usage")
            let spent = AssistantUsage(inputTokens: usage?.integer("input_tokens"), outputTokens: usage?.integer("output_tokens"))
            return (spent.isEmpty ? [] : [.usage(spent)]) + [hasAnswer ? .finished : .failed(lastError.map(AssistantFailure.classify) ?? .noAnswer)]
        case "turn.failed":
            isDone = true
            return [.failed(AssistantFailure.classify(object.object("error")?.text("message") ?? lastError ?? ""))]
        case "error":
            // Also what it says while it tries again.
            lastError = object.text("message") ?? lastError
            return [.status("Trying again…")]
        default: return []
        }
    }

    private mutating func codexItem(_ item: [String: JSONValue]) -> [AssistantEvent] {
        guard let type = item.text("type") ?? item.text("item_type") else { return [] }
        switch type {
        case "agent_message", "assistant_message":
            let id = item.text("id") ?? ""
            let text = item.text("text") ?? ""
            let before = itemText[id]
            itemText[id] = text
            guard let before else { return (text.isEmpty ? [] : separator()) + answer(text) }
            return text.hasPrefix(before) ? answer(String(text.dropFirst(before.count))) : []
        case "reasoning": return [.status("Thinking…")]
        case "error":
            // The reason of a failed turn, or a warning: the app turned Code Mode off itself.
            if let message = item.text("message"), !message.hasPrefix("Code Mode") { lastError = message }
            return []
        case "todo_list", "plan", "plan_update", "user_message": return []
        default:
            // Commands, patches, MCP calls, searches, sub-agents, and whatever comes next: the model was to do none of it.
            return tried(type.replacingOccurrences(of: "_", with: " "))
        }
    }

    // MARK: Answer

    private mutating func tried(_ tool: String) -> [AssistantEvent] {
        isDone = true
        return [.failed(.triedTool(CLIText.plain(tool, limit: 60)))]
    }

    /// One it may use is only said to be used.
    private mutating func used(_ tool: String) -> [AssistantEvent] {
        allowedTools.contains(tool) ? [.status("Reading the project folder…")] : tried(tool)
    }

    /// Between two messages of one answer.
    private mutating func separator() -> [AssistantEvent] { hasAnswer ? answer("\n\n") : [] }

    private mutating func answer(_ text: String) -> [AssistantEvent] {
        guard !text.isEmpty, !isFull else { return [] }
        answerBytes += text.utf8.count
        hasAnswer = true
        guard answerBytes > Self.maxAnswerBytes else { return [.text(text)] }
        isFull = true
        return [.text("\n\n… (the rest of the answer is too long to show)")]
    }
}

extension JSONValue {
    var stringValue: String? {
        if case let .string(text) = self { return text }
        return nil
    }

    func member(_ key: String) -> JSONValue? {
        if case let .object(members) = self { return members[key] }
        return nil
    }
}

extension [String: JSONValue] {
    func text(_ key: String) -> String? { self[key]?.stringValue }

    func object(_ key: String) -> [String: JSONValue]? {
        if case let .object(members)? = self[key] { return members }
        return nil
    }

    func array(_ key: String) -> [JSONValue] {
        if case let .array(values)? = self[key] { return values }
        return []
    }

    func integer(_ key: String) -> Int? {
        if case let .int(value)? = self[key] { return Int(exactly: value) }
        return nil
    }

    func number(_ key: String) -> Double? {
        switch self[key] {
        case let .double(value)?: value.isFinite ? value : nil
        case let .int(value)?: Double(value)
        default: nil
        }
    }
}
