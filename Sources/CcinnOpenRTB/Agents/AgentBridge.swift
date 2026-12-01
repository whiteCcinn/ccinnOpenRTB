import CcinnOpenRTBKit
import Foundation
import Observation
import os
import RTBKit

/// What the bridge tells about the app's sessions: the protocol other parts of the app use, without knowing the bridge.
@MainActor
protocol SessionReporting: AnyObject {
    /// The evidence of the session's latest play, as an agent gets it.
    func evidence(of session: AdSession) async -> String?
}

/// Lets coding agents on this Mac connect, while the user allows it: it listens, checks every call against the consent and the
/// bounds, and passes it on to the tools.
@MainActor
@Observable
final class AgentBridge: SessionReporting {
    static let shared = AgentBridge()

    /// A connected agent.
    @MainActor
    @Observable
    final class Client: Identifiable {
        let id = UUID()
        fileprivate(set) var label: AgentClientLabel
        /// As the system knows it; the name is the client's own word.
        var processID: Int? { connection.peerProcess.map { Int($0) } }
        let since: Date
        fileprivate(set) var lastTool: String?
        fileprivate(set) var lastUsed: Date?
        @ObservationIgnored let connection: BridgeConnection
        @ObservationIgnored fileprivate var hasIntroducedItself = false
        @ObservationIgnored fileprivate var calls = RateLimiter(limit: AgentLimits.callsPerMinute)
        @ObservationIgnored fileprivate var actions = RateLimiter(limit: AgentLimits.actionsPerMinute)
        @ObservationIgnored fileprivate var running: [JSONRPCID: Task<Void, Never>] = [:]

        /// Calls being answered.
        var callCount: Int { running.count }

        fileprivate init(connection: BridgeConnection, since: Date) {
            self.connection = connection
            self.since = since
            label = AgentClientLabel(name: "an agent", version: "")
        }
    }

    /// Set by the real app before it starts: views in tests and previews never listen.
    static var servesAgents = false

    /// Agents that introduced themselves.
    var clients: [Client] { connections.filter(\.hasIntroducedItself) }
    private(set) var access: AgentAccess
    /// Why agents cannot connect although they may.
    private(set) var problem: String?
    /// The user includes the pasted request's identifiers, for this run of the app only.
    var includesIdentifiers = false

    private var connections: [Client] = []
    @ObservationIgnored private let files: BridgeFiles
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let sessions: AgentSessions
    @ObservationIgnored let board: AgentBoard
    @ObservationIgnored private var listener: BridgeListener?
    @ObservationIgnored private var appLock: FileLock?
    @ObservationIgnored private let allowsUser: @Sendable (uid_t) -> Bool
    @ObservationIgnored private let openCount = OSAllocatedUnfairLock(initialState: 0)
    @ObservationIgnored private lazy var toolbox = AgentToolbox(sessions: sessions, board: board, access: { [weak self] in self?.access ?? .off },
                                                                includesIdentifiers: { [weak self] in self?.includesIdentifiers ?? false })

    init(files: BridgeFiles = .standard, defaults: UserDefaults = .standard, sessions: AgentSessions = .shared, board: AgentBoard = .shared,
         allowsUser: @escaping @Sendable (uid_t) -> Bool = { $0 == geteuid() }) {
        self.files = files
        self.defaults = defaults
        self.sessions = sessions
        self.board = board
        self.allowsUser = allowsUser
        access = AgentSettings.access(in: defaults)
        board.announce = { [weak self] text in self?.tell(text, about: "ccinn://questions") }
    }

    // MARK: On and off

    /// The app is up: proxies can tell it runs, and connect when they may.
    func startIfAllowed() {
        guard Self.servesAgents else { return }
        start()
    }

    func start() {
        if appLock == nil, (try? files.prepare()) != nil { appLock = FileLock(files.appLock, isShared: true) }
        settingsChanged()
    }

    /// The consent changed: what it no longer allows ends now.
    func settingsChanged() {
        let before = access
        access = AgentSettings.access(in: defaults)
        if access == .off {
            stopListening()
        } else if listener == nil, appLock != nil {
            listen()
        }
        // Rendering was turned off: what still acts stops.
        if before == .render, access < .render { connections.forEach(cancelAll) }
    }

    private func listen() {
        let count = openCount
        do {
            listener = try BridgeListener(files: files, allowsUser: allowsUser) { [weak self] descriptor in
                let isFull = count.withLock { count in
                    if count >= AgentLimits.clients { return true }
                    count += 1
                    return false
                }
                guard !isFull else {
                    close(descriptor)
                    return
                }
                Task { @MainActor in
                    guard let self, self.listener != nil else {
                        close(descriptor)
                        count.withLock { $0 -= 1 }
                        return
                    }
                    self.accept(descriptor)
                }
            }
            problem = nil
        } catch {
            problem = error.errorDescription
        }
    }

    /// Ends listening and every connection; proxies see an app that quit.
    func stop() {
        stopListening()
        appLock = nil
    }

    private func stopListening() {
        listener?.stop()
        listener = nil
        problem = nil
        for client in connections { end(client, reason: "off") }
    }

    func disconnect(_ client: Client) { end(client, reason: "user") }

    private func end(_ client: Client, reason: String) {
        cancelAll(client)
        client.connection.send(JSONRPCMessage.notification(BridgeProtocol.goodbye, ["reason": .string(reason)]))
        client.connection.closeAfterSending()
        remove(client)
    }

    private func cancelAll(_ client: Client) {
        for task in client.running.values { task.cancel() }
    }

    private func remove(_ client: Client) {
        connections.removeAll { $0.id == client.id }
    }

    // MARK: Connections

    private func accept(_ descriptor: Int32) {
        let (stream, continuation) = AsyncStream.makeStream(of: BridgeConnection.Event.self, bufferingPolicy: .bufferingOldest(AgentLimits.queuedMessages))
        let box = OSAllocatedUnfairLock<BridgeConnection?>(initialState: nil)
        let count = openCount
        let connection = BridgeConnection(descriptor: descriptor) { event in
            if case .dropped = continuation.yield(event) { box.withLock { $0 }?.close() }
            if event == .closed {
                // The connection holds this closure: it would never be released. Not inside the lock, where its end would run.
                _ = box.withLock { $0.take() }
                count.withLock { $0 -= 1 }
                continuation.finish()
            }
        }
        box.withLock { $0 = connection }
        let client = Client(connection: connection, since: Date())
        connections.append(client)
        connection.start()
        Task { [weak self, weak client] in
            for await event in stream {
                guard let self, let client else { break }
                self.handle(event, of: client)
            }
            guard let self, let client else { return }
            self.cancelAll(client)
            self.remove(client)
        }
        Task { [weak client] in
            try? await Task.sleep(for: .seconds(AgentLimits.helloSeconds))
            guard let client, !client.hasIntroducedItself else { return }
            client.connection.close()
        }
    }

    private func handle(_ event: BridgeConnection.Event, of client: Client) {
        guard case let .message(value) = event else {
            if case .unreadable = event { client.connection.send(JSONRPCMessage.failure(nil, .parse("Not a message."))) }
            return
        }
        switch JSONRPCMessage(value) {
        case let .request(id, BridgeProtocol.hello, params):
            introduce(client, params)
            client.connection.send(JSONRPCMessage.result(id, ["app": .string(AppInfo.productName), "version": .string(AppInfo.version), "protocol": .int(BridgeProtocol.version)]))
        case let .request(id, BridgeProtocol.call, params):
            call(id, params, client)
        case let .notification(BridgeProtocol.cancel, params):
            JSONRPCID(params["id"]).flatMap { client.running[$0] }?.cancel()
        case let .request(id, method, _):
            client.connection.send(JSONRPCMessage.failure(id, .methodNotFound(method.label(60))))
        case let .invalid(id, error):
            client.connection.send(JSONRPCMessage.failure(id, error))
        case .notification, .response:
            break
        }
    }

    private func introduce(_ client: Client, _ params: JSONValue) {
        client.label = AgentClientLabel(name: (params["name"]?.stringValue ?? "").label(AgentLimits.nameCharacters), version: (params["version"]?.stringValue ?? "").label(AgentLimits.nameCharacters))
        if client.label.name.isEmpty { client.label.name = "an agent" }
        client.hasIntroducedItself = true
        // `clients` is of what introduced itself.
        connections = connections
    }

    // MARK: Calls

    /// Why a call is not made; `nil`: it is. Consent and bounds are checked here, whatever the proxy checked.
    func refusal(of tool: MCPTool?, name: String, arguments: JSONValue, client: Client, at now: Double = ProcessInfo.processInfo.systemUptime) -> MCPToolResult? {
        guard client.hasIntroducedItself else { return .failure("Say hello first.", code: "not_introduced") }
        guard let tool else { return .failure("There is no tool \(name.label(60)).", code: "unknown_tool") }
        guard access > .off else { return .failure("The user turned coding agents off.", code: "bridge_off") }
        guard access.allows(tool.kind) else { return .failure(AgentRefusal.rendersOff.text, code: AgentRefusal.rendersOff.code) }
        if let problem = tool.problem(with: arguments) { return .failure(problem, code: "invalid_arguments") }
        guard client.running.count < AgentLimits.concurrentCalls else { return .failure("At most \(AgentLimits.concurrentCalls) calls at once.", code: "busy") }
        guard client.calls.allow(at: now), tool.kind != .acting || client.actions.allow(at: now) else {
            return .failure("Too many calls: at most \(AgentLimits.callsPerMinute) a minute, and \(AgentLimits.actionsPerMinute) that render or touch an ad.", code: "rate_limited")
        }
        return nil
    }

    private func call(_ id: JSONRPCID, _ params: JSONValue, _ client: Client) {
        let name = params["tool"]?.stringValue ?? ""
        let arguments = params["arguments"].flatMap { $0 == .null ? nil : $0 } ?? .object([:])
        if client.running[id] != nil {
            client.connection.send(JSONRPCMessage.failure(id, .invalidRequest("A call with this id is running.")))
            return
        }
        if let refusal = refusal(of: MCPTools.tool(named: name), name: name, arguments: arguments, client: client) {
            client.connection.send(JSONRPCMessage.result(id, refusal.wire))
            return
        }
        client.lastTool = name
        client.lastUsed = Date()
        let label = client.label
        let connection = client.connection
        client.running[id] = Task { [weak self, weak client] in
            guard let self else { return }
            let result = await self.toolbox.call(name, arguments, client: label)
            client?.running[id] = nil
            // Off the main actor: a picture is megabytes.
            await Task.detached { connection.send(JSONRPCMessage.result(id, result.wire)) }.value
        }
    }

    /// Tells every connected agent.
    private func tell(_ text: String, about resource: String) {
        for client in clients { client.connection.send(JSONRPCMessage.notification(BridgeProtocol.event, ["resource": .string(resource), "text": .string(text)])) }
    }

    // MARK: Evidence for the board

    func evidence(of session: AdSession) async -> String? {
        guard let entry = sessions.entry(of: session) else { return nil }
        return await toolbox.evidence(of: entry)
    }
}
