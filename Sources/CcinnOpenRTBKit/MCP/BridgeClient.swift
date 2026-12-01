import Darwin
import Foundation
import os
import RTBKit

/// The messages between a proxy and the app: JSON-RPC 2.0 on the socket.
public enum BridgeProtocol {
    public static let version: Int64 = 1
    /// proxy → app: who connects.
    public static let hello = "hello"
    /// proxy → app: a tool call.
    public static let call = "call"
    /// proxy → app: a call nobody waits for any more.
    public static let cancel = "cancel"
    /// app → proxy: something the client may want to know.
    public static let event = "event"
    /// app → proxy: the connection ends, and why.
    public static let goodbye = "goodbye"
}

/// Why a tool did not reach the app.
public enum BridgeProblem: Error, Sendable, Hashable {
    case appNotRunning
    case bridgeOff
    case disconnectedByUser
    case refused(String)
    case appQuit
    case noAnswer

    static let howToTurnOn = "Settings ▸ Coding agents ▸ “Let local coding agents connect”"

    public var code: String {
        switch self {
        case .appNotRunning: "app_not_running"
        case .bridgeOff: "bridge_off"
        case .disconnectedByUser: "disconnected_by_user"
        case .refused: "refused"
        case .appQuit: "app_quit"
        case .noAnswer: "no_answer"
        }
    }

    public var text: String {
        switch self {
        case .appNotRunning:
            "\(AppInfo.productName) is not running. Ask the user to open the app, and to turn on \(Self.howToTurnOn) if it is off. This server never opens it."
        case .bridgeOff:
            "\(AppInfo.productName) is running, but it lets no coding agent connect. Ask the user to turn on \(Self.howToTurnOn)."
        case .disconnectedByUser:
            "The user disconnected this agent in \(AppInfo.productName). Ask them before connecting again (restart this MCP server to do so)."
        case let .refused(reason): reason
        case .appQuit: "\(AppInfo.productName) quit, or stopped letting agents connect, before it answered."
        case .noAnswer: "\(AppInfo.productName) did not answer in \(Int(AgentLimits.answerSeconds)) seconds."
        }
    }

    var result: MCPToolResult { .failure(text, code: code) }
}

/// The proxy's side of the socket: connects when there is something to ask, and again while the app is there. It never opens
/// the app.
public final class BridgeClient: MCPBackend {
    private enum Phase {
        case idle
        case connected(BridgeConnection, Link)
    }

    /// The calls of one connection.
    private final class Link: Sendable {
        struct State {
            var waiting: [JSONRPCID: CheckedContinuation<Result<JSONValue, BridgeProblem>, Never>] = [:]
            var nextID: Int64 = 1
            var end: BridgeProblem?
            /// Why the app ends it, when it says so.
            var goodbye: BridgeProblem?
        }

        let state = OSAllocatedUnfairLock(initialState: State())

        func end(_ problem: BridgeProblem) {
            let waiting = state.withLock { state in
                if state.end == nil { state.end = state.goodbye ?? problem }
                defer { state.waiting = [:] }
                return state.waiting
            }
            let reason = state.withLock { $0.end ?? problem }
            for continuation in waiting.values { continuation.resume(returning: .failure(reason)) }
        }
    }

    private struct State {
        var phase = Phase.idle
        var client: MCPClientInfo?
        /// The user disconnected this agent: it stays away.
        var isBanned = false
    }

    private let files: BridgeFiles
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let connecting = AsyncMutex()
    private let onEvent: @Sendable (String, String) -> Void
    private let answerSeconds: Double
    private let helloSeconds: Double

    /// - Parameter onEvent: something happened in the app: the resource it is about, and what.
    public init(files: BridgeFiles, answerSeconds: Double = AgentLimits.answerSeconds, helloSeconds: Double = AgentLimits.helloSeconds,
                onEvent: @escaping @Sendable (String, String) -> Void = { _, _ in }) {
        self.files = files
        self.answerSeconds = answerSeconds
        self.helloSeconds = helloSeconds
        self.onEvent = onEvent
    }

    public func clientConnected(_ client: MCPClientInfo) {
        state.withLockUnchecked { $0.client = client }
        // So the app lists it, and can tell it of a question.
        Task { _ = try? await link() }
    }

    /// Connects again whenever the app is there, until the task is cancelled.
    public func stayConnected(every interval: Duration = .seconds(3)) async {
        while !Task.isCancelled {
            if state.withLockUnchecked({ $0.client != nil && !$0.isBanned }) { _ = try? await link() }
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }

    public func call(_ tool: String, arguments: JSONValue) async -> MCPToolResult {
        do {
            let (connection, link) = try await link()
            let answer = try await Self.ask(BridgeProtocol.call, ["tool": .string(tool), "arguments": arguments], connection, link, seconds: answerSeconds)
            return MCPToolResult(wire: answer) ?? .failure("\(AppInfo.productName) answered something else than a result.", code: "bad_answer")
        } catch let problem as BridgeProblem {
            return problem.result
        } catch {
            return BridgeProblem.appQuit.result
        }
    }

    public func close() {
        let connection = state.withLockUnchecked { state -> BridgeConnection? in
            defer { state.phase = .idle }
            if case let .connected(connection, _) = state.phase { return connection }
            return nil
        }
        connection?.close()
    }

    // MARK: Connecting

    private func link() async throws -> (BridgeConnection, Link) {
        try await connecting.run { [self] in
            if state.withLockUnchecked({ $0.isBanned }) { throw BridgeProblem.disconnectedByUser }
            if case let .connected(connection, link) = state.withLockUnchecked({ $0.phase }), link.state.withLock({ $0.end == nil }) { return (connection, link) }
            return try await connect()
        }
    }

    private func connect() async throws -> (BridgeConnection, Link) {
        let descriptor: Int32
        do {
            descriptor = try UnixSocket.connect(to: files.socket.path)
        } catch {
            throw files.isAppRunning ? BridgeProblem.bridgeOff : BridgeProblem.appNotRunning
        }
        // The app's end is this user's too: nobody else's program reads what the agent sends.
        guard UnixSocket.peerUser(of: descriptor) == geteuid() else {
            Darwin.close(descriptor)
            throw BridgeProblem.refused("The socket at \(files.socket.path) belongs to another user's program; nothing was sent to it.")
        }
        let link = Link()
        let connection = BridgeConnection(descriptor: descriptor, messageLimit: AgentLimits.answerBytes * 2) { [weak self] event in self?.handle(event, link) }
        connection.start()
        let client = state.withLockUnchecked { $0.client } ?? MCPClientInfo(name: "unnamed client", version: "")
        do {
            _ = try await Self.ask(BridgeProtocol.hello, ["protocol": .int(BridgeProtocol.version), "name": .string(client.name), "version": .string(client.version)], connection, link, seconds: helloSeconds)
        } catch {
            connection.close()
            throw error
        }
        state.withLockUnchecked { $0.phase = .connected(connection, link) }
        return (connection, link)
    }

    private func handle(_ event: BridgeConnection.Event, _ link: Link) {
        switch event {
        case let .message(value):
            switch JSONRPCMessage(value) {
            case let .response(id, result, error):
                let waiting = link.state.withLock { $0.waiting.removeValue(forKey: id) }
                waiting?.resume(returning: result.map { .success($0) } ?? .failure(.refused(error?.message ?? "Refused.")))
            case let .notification(BridgeProtocol.event, params):
                onEvent(params["resource"]?.stringValue ?? MCPGuides.questionsURI, (params["text"]?.stringValue ?? "").bounded(to: 2_000))
            case let .notification(BridgeProtocol.goodbye, params):
                let byUser = params["reason"]?.stringValue == "user"
                link.state.withLock { $0.goodbye = byUser ? .disconnectedByUser : .bridgeOff }
                if byUser { state.withLockUnchecked { $0.isBanned = true } }
            default:
                break
            }
        case .unreadable:
            break
        case .closed:
            link.end(.appQuit)
        }
    }

    /// Sends a request and waits for its answer: until it comes, the connection ends, the time is over or the task is cancelled.
    private static func ask(_ method: String, _ params: JSONValue, _ connection: BridgeConnection, _ link: Link, seconds: Double) async throws -> JSONValue {
        let id = link.state.withLock { state in
            defer { state.nextID &+= 1 }
            return JSONRPCID.number(state.nextID)
        }
        @Sendable func giveUp(_ problem: BridgeProblem) {
            guard let waiting = link.state.withLock({ $0.waiting.removeValue(forKey: id) }) else { return }
            connection.send(JSONRPCMessage.notification(BridgeProtocol.cancel, ["id": id.json]))
            waiting.resume(returning: .failure(problem))
        }
        let timer = Task {
            try await Task.sleep(for: .seconds(seconds))
            giveUp(.noAnswer)
        }
        defer { timer.cancel() }
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let end = link.state.withLock { state -> BridgeProblem? in
                    if let end = state.end { return end }
                    state.waiting[id] = continuation
                    return nil
                }
                if let end {
                    continuation.resume(returning: .failure(end))
                } else {
                    connection.send(JSONRPCMessage.request(id, method, params))
                    if Task.isCancelled { giveUp(.noAnswer) }
                }
            }
        } onCancel: {
            giveUp(.noAnswer)
        }
        return try result.get()
    }
}

/// Runs one thing at a time, in turn.
actor AsyncMutex {
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<Value: Sendable>(_ work: @Sendable () async throws -> Value) async rethrows -> Value {
        if isBusy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isBusy = true
        }
        defer {
            if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() }
        }
        return try await work()
    }
}
