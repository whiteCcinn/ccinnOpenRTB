import Darwin
import Foundation
import os
import RTBKit
import Testing
@testable import CcinnOpenRTBKit

/// The app's end, as a test plays it: answers `hello`, and calls as it is told.
final class FakeApp: Sendable {
    private struct State {
        var connections: [BridgeConnection] = []
        var hellos: [JSONValue] = []
        var calls: [String] = []
        var cancels = 0
        var listener: BridgeListener?
        var lock: FileLock?
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let answer: @Sendable (String, JSONValue) -> MCPToolResult?

    /// - Parameter answer: `nil` never answers.
    init(_ files: BridgeFiles,
         _ answer: @escaping @Sendable (String, JSONValue) -> MCPToolResult? = { name, _ in MCPToolResult("app: \(name)", structured: ["ok": true]) },
         allowsUser: @escaping @Sendable (uid_t) -> Bool = { $0 == geteuid() }) throws {
        self.answer = answer
        try files.prepare()
        let lock = FileLock(files.appLock, isShared: true)
        let listener = try BridgeListener(files: files, allowsUser: allowsUser) { [weak self] descriptor in self?.accept(descriptor) }
        state.withLockUnchecked { ($0.listener, $0.lock) = (listener, lock) }
    }

    var hellos: [JSONValue] { state.withLockUnchecked { $0.hellos } }
    var calls: [String] { state.withLockUnchecked { $0.calls } }
    var cancels: Int { state.withLockUnchecked { $0.cancels } }
    var connectionCount: Int { state.withLockUnchecked { $0.connections.count } }

    /// Turned off, or quit.
    func stop(quits: Bool = true) {
        let (listener, connections) = state.withLockUnchecked { state in
            defer { (state.listener, state.connections) = (nil, []) }
            if quits { state.lock = nil }
            return (state.listener, state.connections)
        }
        listener?.stop()
        connections.forEach { $0.close() }
    }

    func tell(_ method: String, _ params: JSONValue) {
        for connection in state.withLockUnchecked({ $0.connections }) { connection.send(JSONRPCMessage.notification(method, params)) }
    }

    private func accept(_ descriptor: Int32) {
        let box = OSAllocatedUnfairLock<BridgeConnection?>(initialState: nil)
        let connection = BridgeConnection(descriptor: descriptor) { [weak self] event in
            guard let self, case let .message(value) = event, let connection = box.withLock({ $0 }) else { return }
            switch JSONRPCMessage(value) {
            case let .request(id, "hello", params):
                state.withLockUnchecked { $0.hellos.append(params) }
                connection.send(JSONRPCMessage.result(id, ["app": "test"]))
            case let .request(id, "call", params):
                let name = params["tool"]?.stringValue ?? ""
                state.withLockUnchecked { $0.calls.append(name) }
                if let result = answer(name, params["arguments"] ?? .null) { connection.send(JSONRPCMessage.result(id, result.wire)) }
            case .notification("cancel", _):
                state.withLockUnchecked { $0.cancels += 1 }
            default: break
            }
        }
        box.withLock { $0 = connection }
        state.withLockUnchecked { $0.connections.append(connection) }
        connection.start()
    }
}

@Suite("Agent bridge transport")
struct BridgeTests {
    private static let client = MCPClientInfo(name: "codex", version: "1")

    private func connectedClient(_ files: BridgeFiles, seconds: Double = 60, onEvent: @escaping @Sendable (String, String) -> Void = { _, _ in }) -> BridgeClient {
        let client = BridgeClient(files: files, answerSeconds: seconds, onEvent: onEvent)
        client.clientConnected(Self.client)
        return client
    }

    // MARK: Files

    @Test func theFolderAndTheSocketAreTheUsersAlone() throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        // It existed with other permissions.
        try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let app = try FakeApp(files)
        defer { app.stop() }
        func mode(_ url: URL) -> Int? { (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue }
        #expect(mode(files.directory) == 0o700)
        #expect(mode(files.socket) == 0o600)
        #expect(mode(files.appLock) == 0o600)
        #expect(mode(files.listenerLock) == 0o600)
    }

    @Test func aFolderThatIsALinkOrAFileIsRefused() throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let elsewhere = BridgeFiles.temporary()
        defer { elsewhere.remove() }
        try FileManager.default.createDirectory(at: elsewhere.directory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: files.directory, withDestinationURL: elsewhere.directory)
        #expect(throws: BridgeFiles.Problem.self) { try files.prepare() }
        try FileManager.default.removeItem(at: files.directory)
        try Data().write(to: files.directory)
        #expect(throws: BridgeFiles.Problem.self) { try files.prepare() }
    }

    /// `sun_path` holds 103 bytes: a home whose path is longer uses the user's temporary directory, and what still does not
    /// fit is said.
    @Test func aLongPathIsHandled() throws {
        let long = URL(fileURLWithPath: "/Users/" + String(repeating: "a", count: 120), isDirectory: true)
        let short = URL(fileURLWithPath: "/var/folders/ab/cd/T", isDirectory: true)
        #expect(BridgeFiles.standard(support: long, temporary: short).directory.path == "/var/folders/ab/cd/T/CcinnOpenRTB-Agents")
        #expect(BridgeFiles.standard(support: short, temporary: long).directory.path == "/var/folders/ab/cd/T/CcinnOpenRTB/Agents")
        #expect(throws: BridgeFiles.Problem.self) { try BridgeFiles(directory: long).prepare() }
        #expect(throws: UnixSocket.Failure.self) { _ = try UnixSocket.connect(to: long.path) }
        #expect(BridgeFiles.standard.socket.path.utf8.count <= UnixSocket.maxPathBytes)
    }

    /// A copy that crashed leaves its socket behind; the next one takes its place, a running one is not disturbed.
    @Test func aStaleSocketIsReplacedAndARunningOneIsNot() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        try files.prepare()
        let stale = try UnixSocket.listen(at: files.socket.path)
        close(stale)
        #expect(FileManager.default.fileExists(atPath: files.socket.path))
        let app = try FakeApp(files)
        defer { app.stop() }
        #expect(throws: BridgeListener.Problem.taken) { _ = try BridgeListener(files: files) { close($0) } }
        // The running one still answers.
        #expect(await connectedClient(files).call("list_sessions", arguments: [:]).text == "app: list_sessions")
    }

    // MARK: Who may connect

    @Test func anotherUsersProcessIsRefused() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files, allowsUser: { $0 != geteuid() })
        defer { app.stop() }
        let result = await connectedClient(files).call("list_sessions", arguments: [:])
        #expect(result.isError)
        #expect(app.hellos.isEmpty && app.connectionCount == 0)
    }

    // MARK: Calls

    @Test func aCallIsPassedOnAndAnswered() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files) { name, arguments in
            MCPToolResult("\(name) \(arguments.serialized())", structured: ["n": 1], pictures: [Data([7])], isError: false)
        }
        defer { app.stop() }
        let result = await connectedClient(files).call("get_report", arguments: ["session": "S1"])
        #expect(result == MCPToolResult(#"get_report {"session":"S1"}"#, structured: ["n": 1], pictures: [Data([7])]))
        #expect(app.hellos.first?["name"]?.stringValue == "codex")
    }

    @Test func twoClientsAreServedAtOnce() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files)
        defer { app.stop() }
        let one = connectedClient(files), two = connectedClient(files)
        async let first = one.call("list_sessions", arguments: [:])
        async let second = two.call("list_questions", arguments: [:])
        #expect(await [first.text, second.text] == ["app: list_sessions", "app: list_questions"])
        #expect(app.connectionCount == 2)
    }

    @Test func aLargeDocumentGoesThrough() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files) { _, arguments in MCPToolResult("\(arguments["response"]?.stringValue?.utf8.count ?? 0)") }
        defer { app.stop() }
        let text = String(repeating: "é\n\"", count: 500_000)
        #expect(await connectedClient(files).call("validate", arguments: ["response": .string(text)]).text == "\(text.utf8.count)")
    }

    // MARK: No app

    @Test func withoutTheAppTheToolsSayHowToTurnItOn() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let client = connectedClient(files)
        let missing = await client.call("list_sessions", arguments: [:])
        #expect(missing.isError && missing.structured?["error"]?.stringValue == "app_not_running")
        #expect(missing.text.contains("not running") && missing.text.contains("Settings ▸ Coding agents"))
        // Nothing is made where there is no app.
        #expect(!FileManager.default.fileExists(atPath: files.directory.path))
        // Running, turned off.
        try files.prepare()
        let lock = try #require(FileLock(files.appLock, isShared: true))
        let off = await client.call("list_sessions", arguments: [:])
        #expect(off.structured?["error"]?.stringValue == "bridge_off")
        #expect(off.text.contains("is running, but"))
        withExtendedLifetime(lock) {}
    }

    @Test func theAppQuittingMidCallIsAnAnswer() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files) { _, _ in nil }
        let client = connectedClient(files)
        async let result = client.call("render", arguments: ["response": "{}"])
        try #require(await MCPWait.until { app.calls == ["render"] })
        app.stop()
        #expect(await result.structured?["error"]?.stringValue == "app_quit")
        // And again, when it is back.
        let again = try FakeApp(files)
        defer { again.stop() }
        #expect(await client.call("list_sessions", arguments: [:]).text == "app: list_sessions")
    }

    @Test func anAppThatDoesNotAnswerIsGivenUpOn() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files) { _, _ in nil }
        defer { app.stop() }
        let client = connectedClient(files, seconds: 0.2)
        #expect(await client.call("get_report", arguments: [:]).structured?["error"]?.stringValue == "no_answer")
        #expect(await MCPWait.until { app.cancels == 1 })
    }

    @Test func aCancelledCallIsCancelledInTheApp() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files) { _, _ in nil }
        defer { app.stop() }
        let client = connectedClient(files)
        let call = Task { await client.call("render", arguments: [:]) }
        try #require(await MCPWait.until { app.calls == ["render"] })
        call.cancel()
        _ = await call.value
        #expect(await MCPWait.until { app.cancels == 1 })
    }

    /// Disconnected by the user: it stays away.
    @Test func aDisconnectedAgentDoesNotComeBackByItself() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files)
        defer { app.stop() }
        let client = connectedClient(files)
        _ = await client.call("list_sessions", arguments: [:])
        app.tell("goodbye", ["reason": "user"])
        #expect(await MCPWait.until { await client.call("list_sessions", arguments: [:]).structured?["error"]?.stringValue == "disconnected_by_user" })
        let staying = Task { await client.stayConnected(every: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))
        staying.cancel()
        #expect(app.hellos.count == 1)
    }

    @Test func eventsReachTheClient() async throws {
        let files = BridgeFiles.temporary()
        defer { files.remove() }
        let app = try FakeApp(files)
        defer { app.stop() }
        let events = MCPOutput()
        let client = connectedClient(files) { resource, text in events.write("\(resource) \(text)") }
        _ = await client.call("list_sessions", arguments: [:])
        app.tell("event", ["resource": "ccinn://questions", "text": "The user asked"])
        #expect(await MCPWait.until { events.all == ["ccinn://questions The user asked"] })
    }

    // MARK: Hostile peers

    private static func pair() throws -> (Int32, Int32) {
        var descriptors: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0)
        return (descriptors[0], descriptors[1])
    }

    @Test func noiseAndLongLinesAreEventsNotFailures() async throws {
        let (near, far) = try Self.pair()
        let events = OSAllocatedUnfairLock<[BridgeConnection.Event]>(initialState: [])
        let connection = BridgeConnection(descriptor: near, messageLimit: 1_000) { event in events.withLock { $0.append(event) } }
        connection.start()
        var bytes = Array("{\"a\":1}\n\n\u{0}garbage\n".utf8) + [0xFF, 0xFE, 0x0A]
        bytes += Array(repeating: UInt8(ascii: "x"), count: 5_000) + [0x0A] + Array("{\"b\":2}\n".utf8)
        // A message in pieces, and several in one.
        for piece in stride(from: 0, to: bytes.count, by: 333) {
            let part = Array(bytes[piece..<min(bytes.count, piece + 333)])
            _ = part.withUnsafeBytes { Darwin.write(far, $0.baseAddress, $0.count) }
        }
        close(far)
        try #require(await MCPWait.until { events.withLock { $0.last == .closed } })
        let messages = events.withLock { $0.compactMap { event -> JSONValue? in if case let .message(value) = event { value } else { nil } } }
        #expect(messages == [["a": 1], ["b": 2]])
        #expect(events.withLock { $0.filter { if case .unreadable = $0 { true } else { false } }.count } == 3)
    }

    /// The last words are written, then it closes: both ends see it.
    @Test func aConnectionClosesAfterItsLastWords() async throws {
        let (near, far) = try Self.pair()
        let heard = OSAllocatedUnfairLock<[BridgeConnection.Event]>(initialState: [])
        let ended = OSAllocatedUnfairLock(initialState: false)
        let one = BridgeConnection(descriptor: near) { if $0 == .closed { ended.withLock { $0 = true } } }
        let other = BridgeConnection(descriptor: far) { event in heard.withLock { $0.append(event) } }
        one.start()
        other.start()
        // More than a socket takes at once; not more than a starved machine moves before the connection gives up on it.
        one.send(["words": .string(String(repeating: "w", count: 40_000))])
        one.closeAfterSending()
        try #require(await MCPWait.until { heard.withLock { $0.last == .closed } && ended.withLock { $0 } })
        #expect(heard.withLock { $0.count } == 2)
        one.send("too late")
    }

    /// A client that asks and never reads cannot grow the app's memory, nor hang it.
    @Test func aPeerThatDoesNotReadIsDisconnected() async throws {
        let (near, far) = try Self.pair()
        defer { close(far) }
        let isClosed = OSAllocatedUnfairLock(initialState: false)
        let connection = BridgeConnection(descriptor: near, outputLimit: 1 << 20) { event in if event == .closed { isClosed.withLock { $0 = true } } }
        connection.start()
        let message = JSONValue.string(String(repeating: "x", count: 100_000))
        for _ in 0..<40 { connection.send(message) }
        #expect(await MCPWait.until { isClosed.withLock { $0 } })
        // Sending on is harmless.
        connection.send(message)
    }
}
