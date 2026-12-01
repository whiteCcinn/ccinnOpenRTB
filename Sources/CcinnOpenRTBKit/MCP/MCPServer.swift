import Foundation
import os
import RTBKit

/// Who connected, as the client says.
public struct MCPClientInfo: Sendable, Hashable {
    public var name: String
    public var version: String

    public init(name: String, version: String) {
        self.name = name.label(AgentLimits.nameCharacters)
        self.version = version.label(AgentLimits.nameCharacters)
    }
}

/// What answers the tools.
public protocol MCPBackend: Sendable {
    /// The client introduced itself.
    func clientConnected(_ client: MCPClientInfo)
    /// Cancelling the task cancels the call.
    func call(_ tool: String, arguments: JSONValue) async -> MCPToolResult
}

/// An MCP server's side of one client (pure: lines in, lines out). Every line gets its answer, whatever it is; tool calls run
/// at once and are answered as they finish; a cancelled one is not answered (MCP "Cancellation").
public final class MCPServer: Sendable {
    private struct State {
        var version: MCPVersion?
        var isInitialized = false
        var running: [JSONRPCID: Task<Void, Never>] = [:]
        var subscriptions: Set<String> = []
        var hasEnded = false
    }

    private let backend: any MCPBackend
    private let serverVersion: String
    private let output: @Sendable (String) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// - Parameter output: one message, without its newline; called from any thread, in turn.
    public init(backend: any MCPBackend, serverVersion: String = AppInfo.version, output: @escaping @Sendable (String) -> Void) {
        self.backend = backend
        self.serverVersion = serverVersion
        self.output = output
    }

    // MARK: Input

    /// One line of input.
    public func receive(_ line: String) {
        let value: JSONValue
        do {
            value = try JSONValue.parse(line)
        } catch {
            send(JSONRPCMessage.failure(nil, .parse(error.description)))
            return
        }
        if case let .array(messages) = value {
            receiveBatch(messages)
            return
        }
        if let answer = handle(JSONRPCMessage(value), respond: { [weak self] in self?.send($0) }) { send(answer) }
    }

    /// A line that was too long to read.
    public func receiveOversized() {
        send(JSONRPCMessage.failure(nil, .invalidRequest("The message is larger than \(AgentLimits.messageBytes >> 20) MB and was not read.")))
    }

    /// No request is being answered.
    public var isIdle: Bool { state.withLock { $0.running.isEmpty } }

    /// The client is gone: nothing is answered any more.
    public func end() {
        let running = state.withLock { state in
            state.hasEnded = true
            defer { state.running = [:] }
            return Array(state.running.values)
        }
        for task in running { task.cancel() }
    }

    /// Something changed that the client may want to know: to subscribers of `uri`, and as a log message.
    public func notify(resource uri: String, text: String) {
        let (isSubscribed, isReady) = state.withLock { ($0.subscriptions.contains(uri), $0.isInitialized && !$0.hasEnded) }
        guard isReady else { return }
        if isSubscribed { send(JSONRPCMessage.notification("notifications/resources/updated", ["uri": .string(uri)])) }
        send(JSONRPCMessage.notification("notifications/message", ["level": "info", "logger": .string(AppInfo.productName), "data": .string(text)]))
    }

    private func receiveBatch(_ messages: [JSONValue]) {
        let version = state.withLock { $0.version }
        guard !messages.isEmpty else {
            send(JSONRPCMessage.failure(nil, .invalidRequest("An empty batch.")))
            return
        }
        // `initialize` is never part of a batch (MCP 2025-03-26 "Initialization").
        guard let version, version.allowsBatches else {
            send(JSONRPCMessage.failure(nil, .invalidRequest(version == nil ? "Initialize before sending a batch." : "This MCP version has no batches.")))
            return
        }
        guard messages.count <= AgentLimits.concurrentRequests else {
            send(JSONRPCMessage.failure(nil, .busy("A batch of at most \(AgentLimits.concurrentRequests) messages.")))
            return
        }
        // Answered one by one: a batch's answers may come in any order, and "MAY" be a batch themselves (JSON-RPC 2.0 §6).
        for message in messages {
            if let answer = handle(JSONRPCMessage(message), respond: { [weak self] in self?.send($0) }) { send(answer) }
        }
    }

    /// - Returns: the answer, when it is known at once.
    private func handle(_ message: JSONRPCMessage, respond: @escaping @Sendable (JSONValue) -> Void) -> JSONValue? {
        switch message {
        case let .invalid(id, error):
            return JSONRPCMessage.failure(id, error)
        case .response:
            // This server asks clients nothing.
            return nil
        case let .notification(method, params):
            notified(method, params)
            return nil
        case let .request(id, method, params):
            do {
                return try answer(id, method, params, respond: respond).map { JSONRPCMessage.result(id, $0) }
            } catch {
                return JSONRPCMessage.failure(id, error)
            }
        }
    }

    private func notified(_ method: String, _ params: JSONValue) {
        switch method {
        case "notifications/initialized":
            state.withLock { if $0.version != nil { $0.isInitialized = true } }
        case "notifications/cancelled":
            guard let id = JSONRPCID(params["requestId"]) else { return }
            state.withLock { $0.running.removeValue(forKey: id) }?.cancel()
        default:
            break
        }
    }

    // MARK: Requests

    /// - Returns: the result; `nil`: it follows.
    private func answer(_ id: JSONRPCID, _ method: String, _ params: JSONValue, respond: @escaping @Sendable (JSONValue) -> Void) throws(JSONRPCError) -> JSONValue? {
        if method == "ping" { return .object([:]) }
        if method == "initialize" { return try initialize(params) }
        guard let version = state.withLock({ $0.version }) else { throw .invalidRequest("Not initialized: send `initialize` first.") }
        switch method {
        case "tools/list": return ["tools": .array(MCPTools.all.map { $0.json(for: version) })]
        case "tools/call":
            try call(id, params, version: version, respond: respond)
            return nil
        case "prompts/list": return ["prompts": .array(MCPGuides.prompts.map { Self.json($0, version) })]
        case "prompts/get": return try prompt(params)
        case "resources/list": return ["resources": .array(MCPGuides.resources.map(Self.json))]
        case "resources/templates/list": return ["resourceTemplates": [Self.reportTemplate]]
        case "resources/read":
            return try read(id, params, respond: respond)
        case "resources/subscribe", "resources/unsubscribe":
            return try subscribe(params, isOn: method == "resources/subscribe")
        case "logging/setLevel":
            guard params["level"]?.stringValue != nil else { throw .invalidParams("`level` is required.") }
            return .object([:])
        default: throw .methodNotFound(method.label(100))
        }
    }

    private func initialize(_ params: JSONValue) throws(JSONRPCError) -> JSONValue {
        let version = MCPVersion.negotiated(params["protocolVersion"]?.stringValue)
        let isFirst = state.withLock { state in
            guard state.version == nil else { return false }
            state.version = version
            return true
        }
        guard isFirst else { throw .invalidRequest("Already initialized.") }
        let client = params["clientInfo"]
        backend.clientConnected(MCPClientInfo(name: client?["name"]?.stringValue ?? "unnamed client", version: client?["version"]?.stringValue ?? ""))
        var info: [String: JSONValue] = ["name": "ccinnopenrtb", "version": .string(serverVersion)]
        if version.hasStructuredContent { info["title"] = .string(AppInfo.productName) }
        return [
            "protocolVersion": .string(version.rawValue),
            "capabilities": ["tools": ["listChanged": false], "resources": ["subscribe": true, "listChanged": false], "prompts": ["listChanged": false], "logging": [:]],
            "serverInfo": .object(info),
            "instructions": .string(MCPGuides.instructions),
        ]
    }

    private func call(_ id: JSONRPCID, _ params: JSONValue, version: MCPVersion, respond: @escaping @Sendable (JSONValue) -> Void) throws(JSONRPCError) {
        guard let name = params["name"]?.stringValue else { throw .invalidParams("`name` is required.") }
        guard let tool = MCPTools.tool(named: name) else { throw .invalidParams("Unknown tool: \(name.label(60))") }
        let arguments = params["arguments"].flatMap { $0 == .null ? nil : $0 } ?? .object([:])
        // The agent corrects its call: a tool error it reads, not a protocol error (MCP "Error Handling").
        if let problem = tool.problem(with: arguments) {
            respond(JSONRPCMessage.result(id, MCPToolResult.failure(problem, code: "invalid_arguments").json(for: version)))
            return
        }
        let backend = backend
        try run(id, respond: respond) { JSONRPCMessage.result(id, await backend.call(name, arguments: arguments).json(for: version)) }
    }

    /// Runs `work` and answers with it, unless it was cancelled meanwhile.
    private func run(_ id: JSONRPCID, respond: @escaping @Sendable (JSONValue) -> Void, _ work: @escaping @Sendable () async -> JSONValue) throws(JSONRPCError) {
        let lock = state
        let refusal = lock.withLock { state -> JSONRPCError? in
            if state.hasEnded { return .busy("The server is shutting down.") }
            if state.running[id] != nil { return .invalidRequest("A request with this id is running.") }
            if state.running.count >= AgentLimits.concurrentRequests { return .busy("More than \(AgentLimits.concurrentRequests) requests at once.") }
            state.running[id] = Task {
                let answer = await work()
                // Whoever removes it answers: a cancelled request is gone.
                guard lock.withLock({ $0.running.removeValue(forKey: id) }) != nil else { return }
                respond(answer)
            }
            return nil
        }
        if let refusal { throw refusal }
    }

    private func prompt(_ params: JSONValue) throws(JSONRPCError) -> JSONValue {
        guard let name = params["name"]?.stringValue, let prompt = MCPGuides.prompts.first(where: { $0.name == name }) else {
            throw .invalidParams("Unknown prompt: \(params["name"]?.stringValue?.label(60) ?? "none")")
        }
        var arguments: [String: String] = [:]
        for (key, value) in params["arguments"]?.objectValue ?? [:] {
            if let text = value.stringValue, !text.isEmpty { arguments[key] = text }
        }
        return ["description": .string(prompt.description),
                "messages": [["role": "user", "content": ["type": "text", "text": .string(prompt.text(arguments))]]]]
    }

    private func read(_ id: JSONRPCID, _ params: JSONValue, respond: @escaping @Sendable (JSONValue) -> Void) throws(JSONRPCError) -> JSONValue? {
        guard let uri = params["uri"]?.stringValue else { throw .invalidParams("`uri` is required.") }
        if uri == MCPGuides.helpURI { return Self.contents(uri, MCPGuides.instructions) }
        let tool: String
        var arguments: [String: JSONValue] = [:]
        switch uri {
        case MCPGuides.sessionsURI: tool = "list_sessions"
        case MCPGuides.questionsURI: tool = "list_questions"
        default:
            guard let session = MCPGuides.session(ofReport: uri) else { throw .resourceNotFound(uri.label(200)) }
            tool = "get_report"
            arguments["session"] = .string(session)
        }
        let backend = backend, sent = JSONValue.object(arguments)
        try run(id, respond: respond) { JSONRPCMessage.result(id, Self.contents(uri, await backend.call(tool, arguments: sent).text)) }
        return nil
    }

    private func subscribe(_ params: JSONValue, isOn: Bool) throws(JSONRPCError) -> JSONValue {
        guard let uri = params["uri"]?.stringValue else { throw .invalidParams("`uri` is required.") }
        guard MCPGuides.resources.contains(where: { $0.uri == uri }) else { throw .resourceNotFound(uri.label(200)) }
        state.withLock { state in
            if isOn { state.subscriptions.insert(uri) } else { state.subscriptions.remove(uri) }
        }
        return .object([:])
    }

    // MARK: JSON

    private func send(_ message: JSONValue) {
        guard !state.withLock({ $0.hasEnded }) else { return }
        output(message.serialized())
    }

    private static func contents(_ uri: String, _ text: String) -> JSONValue {
        ["contents": [["uri": .string(uri), "mimeType": "text/markdown", "text": .string(text)]]]
    }

    private static func json(_ prompt: MCPGuides.Prompt, _ version: MCPVersion) -> JSONValue {
        var members: [String: JSONValue] = [
            "name": .string(prompt.name), "description": .string(prompt.description),
            "arguments": .array(prompt.arguments.map { ["name": .string($0.name), "description": .string($0.description), "required": false] }),
        ]
        if version.hasStructuredContent { members["title"] = .string(prompt.title) }
        return .object(members)
    }

    private static func json(_ resource: (uri: String, name: String, description: String)) -> JSONValue {
        ["uri": .string(resource.uri), "name": .string(resource.name), "description": .string(resource.description), "mimeType": "text/markdown"]
    }

    private static let reportTemplate: JSONValue = [
        "uriTemplate": .string(MCPGuides.reportPrefix + "{id}" + MCPGuides.reportSuffix), "name": "Report of a session",
        "description": "get_report of the session with this id.", "mimeType": "text/markdown",
    ]
}
