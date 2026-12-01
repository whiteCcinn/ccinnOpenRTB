import AppKit
import Foundation
import os
import RTBKit
import Testing
@testable import CcinnOpenRTB
@testable import CcinnOpenRTBKit

/// The app's end of the bridge with real sockets: consent, clients, bounds, and the real proxy program.
@MainActor
@Suite("Coding agents: bridge", .serialized)
struct AgentBridgeTests {
    @MainActor
    private final class Stage {
        let files = BridgeFiles(directory: URL(fileURLWithPath: "/tmp/ccapp-\(UUID().uuidString.prefix(8))", isDirectory: true))
        let suite = "agents.tests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let tools = AgentStage()
        let bridge: AgentBridge

        init(_ access: AgentAccess = .render, allowsUser: @escaping @Sendable (uid_t) -> Bool = { $0 == geteuid() }) throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            bridge = AgentBridge(files: files, defaults: defaults, sessions: tools.sessions, board: tools.board, allowsUser: allowsUser)
            set(access)
            bridge.start()
        }

        func set(_ access: AgentAccess) {
            defaults.set(access > .off, forKey: AgentSettings.connectsKey)
            defaults.set(access == .render, forKey: AgentSettings.rendersKey)
            bridge.settingsChanged()
        }

        func client(_ name: String = "claude-code", seconds: Double = 60) -> BridgeClient {
            let client = BridgeClient(files: files, answerSeconds: seconds, helloSeconds: 60)
            client.clientConnected(MCPClientInfo(name: name, version: "2.1"))
            return client
        }

        func end() {
            set(.off)
            defaults.removePersistentDomain(forName: suite)
            files.remove()
        }
    }

    // MARK: Consent

    @Test func offIsTheDefaultAndOpensNothing() async throws {
        let defaults = try #require(UserDefaults(suiteName: "agents.tests.default"))
        defaults.removePersistentDomain(forName: "agents.tests.default")
        #expect(AgentSettings.access(in: defaults) == .off)
        defaults.set(true, forKey: AgentSettings.rendersKey)
        #expect(AgentSettings.access(in: defaults) == .off, "rendering alone is nothing")
        defaults.removePersistentDomain(forName: "agents.tests.default")

        let stage = try Stage(.off)
        defer { stage.end() }
        #expect(!FileManager.default.fileExists(atPath: stage.files.socket.path))
        let result = await stage.client().call("list_sessions", arguments: [:])
        #expect(result.structured?["error"]?.stringValue == "bridge_off")
        #expect(result.text.contains("is running, but it lets no coding agent connect"))
    }

    @Test func readingDoesNotAllowRendering() async throws {
        let stage = try Stage(.read)
        defer { stage.end() }
        let session = await stage.tools.userSession()
        let client = stage.client()
        #expect(await !client.call("get_report", arguments: [:]).isError)
        #expect(await client.call("render", arguments: ["response": .string(AgentStage.response())]).structured?["error"]?.stringValue == "reading_only")
        #expect(await client.call("interact", arguments: ["action": "rotate"]).structured?["error"]?.stringValue == "reading_only")
        #expect(stage.tools.sessions.entries.count == 1 && !session.landscape)
        stage.set(.render)
        #expect(await !client.call("render", arguments: ["response": .string(AgentStage.response()), "seconds": 0]).isError)
    }

    /// Each call's kind is checked by the bridge itself, before any tool.
    @Test func theBridgeChecksTheConsentOfEveryTool() async throws {
        let stage = try Stage(.read)
        defer { stage.end() }
        _ = await stage.tools.userSession()
        _ = await stage.client().call("list_sessions", arguments: [:])
        let client = try #require(stage.bridge.clients.first)
        for tool in MCPTools.all {
            let refusal = stage.bridge.refusal(of: tool, name: tool.name, arguments: ["response": "{}", "action": "back"], client: client)
            #expect((refusal?.structured?["error"]?.stringValue == "reading_only") == (tool.kind == .acting), "\(tool.name)")
        }
        stage.set(.off)
        #expect(stage.bridge.refusal(of: MCPTools.tool(named: "list_sessions"), name: "list_sessions", arguments: [:], client: client)?.structured?["error"]?.stringValue == "bridge_off")
    }

    @Test func turningItOffEndsEveryConnection() async throws {
        let stage = try Stage()
        defer { stage.end() }
        let session = await stage.tools.userSession()
        stage.tools.sessions.letAgentsUse(session, true)
        let client = stage.client()
        async let waiting = client.call("interact", arguments: ["session": "S1", "action": "wait", "seconds": 45])
        try #require(await Wait.until(timeout: .seconds(60)) { stage.bridge.clients.first?.lastTool == "interact" })
        stage.set(.off)
        #expect(await waiting.isError)
        #expect(stage.bridge.clients.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: stage.files.socket.path))
        #expect(await client.call("list_sessions", arguments: [:]).structured?["error"]?.stringValue == "bridge_off")
        stage.set(.read)
        #expect(await !client.call("list_sessions", arguments: [:]).isError, "and on again")
    }

    /// An agent may connect and go for days: nothing of a connection stays.
    @Test func aClosedConnectionIsReleased() async throws {
        let stage = try Stage()
        defer { stage.end() }
        _ = await stage.client().call("list_sessions", arguments: [:])
        weak let connection = try #require(stage.bridge.clients.first).connection
        stage.bridge.clients.first.map(stage.bridge.disconnect)
        #expect(await Wait.until(timeout: .seconds(60)) { connection == nil })
    }

    @Test func anotherUsersProcessIsRefused() async throws {
        let stage = try Stage(allowsUser: { $0 != geteuid() })
        defer { stage.end() }
        _ = await stage.tools.userSession()
        #expect(await stage.client().call("list_sessions", arguments: [:]).isError)
        #expect(stage.bridge.clients.isEmpty)
    }

    /// The bridge checks what the proxy checked: a program of its own may speak on the socket.
    @Test func aProgramThatSpeaksForItselfIsCheckedToo() async throws {
        let stage = try Stage()
        defer { stage.end() }
        _ = await stage.tools.userSession()
        let answers = OSAllocatedUnfairLock<[JSONValue]>(initialState: [])
        let raw = BridgeConnection(descriptor: try UnixSocket.connect(to: stage.files.socket.path)) { event in
            if case let .message(value) = event { answers.withLock { $0.append(value) } }
        }
        raw.start()
        func ask(_ id: Int64, _ method: String, _ params: JSONValue) async throws -> JSONValue {
            raw.send(JSONRPCMessage.request(.number(id), method, params))
            try #require(await Wait.until(timeout: .seconds(60)) { answers.withLock { $0.contains { $0["id"]?.intValue == id } } })
            return try #require(answers.withLock { $0.first { $0["id"]?.intValue == id } })
        }
        #expect(try await ask(1, "call", ["tool": "list_sessions", "arguments": [:]])["result"]?["structuredContent"]?["error"]?.stringValue == "not_introduced")
        _ = try await ask(2, "hello", ["name": .string("x\n" + String(repeating: "y", count: 1_000)), "version": 5])
        #expect((stage.bridge.clients.first?.label.name.count ?? 0) <= AgentLimits.nameCharacters + 1)
        #expect(try await ask(3, "call", ["tool": "confirm_real_mode", "arguments": [:]])["result"]?["structuredContent"]?["error"]?.stringValue == "unknown_tool")
        #expect(try await ask(4, "call", ["tool": "render", "arguments": ["response": "{}", "mode": "real"]])["result"]?["structuredContent"]?["error"]?.stringValue == "invalid_arguments")
        #expect(try await ask(5, "confirmRealMode", [:])["error"]?["code"]?.intValue == -32601)
        #expect(try await ask(6, "call", ["tool": "list_sessions", "arguments": 7])["result"]?["structuredContent"]?["error"]?.stringValue == "invalid_arguments")
        raw.close()
        #expect(await Wait.until(timeout: .seconds(60)) { stage.bridge.clients.isEmpty })
    }

    // MARK: Clients

    @Test func clientsAreListedAndDisconnected() async throws {
        let stage = try Stage()
        defer { stage.end() }
        _ = await stage.tools.userSession()
        let one = stage.client(), two = stage.client("codex")
        _ = await one.call("list_sessions", arguments: [:])
        _ = await two.call("get_session", arguments: [:])
        #expect(Set(stage.bridge.clients.map(\.label.name)) == ["claude-code", "codex"])
        let codex = try #require(stage.bridge.clients.first { $0.label.name == "codex" })
        #expect(codex.lastTool == "get_session" && codex.label.version == "2.1" && codex.lastUsed != nil && codex.processID == Int(getpid()))
        stage.bridge.disconnect(codex)
        #expect(stage.bridge.clients.map(\.label.name) == ["claude-code"])
        // The last words take their time on a starved machine.
        let refused = await Wait.until(timeout: .seconds(60)) {
            await two.call("list_sessions", arguments: [:]).structured?["error"]?.stringValue == "disconnected_by_user"
        }
        #expect(refused)
        #expect(await !one.call("list_sessions", arguments: [:]).isError)
    }

    @Test func clientsAreFew() async throws {
        let stage = try Stage()
        defer { stage.end() }
        _ = await stage.tools.userSession()
        var descriptors: [Int32] = []
        for _ in 0..<(AgentLimits.clients + 4) { descriptors.append(try UnixSocket.connect(to: stage.files.socket.path)) }
        // The ones over the limit are closed at once.
        #expect(await Wait.until(timeout: .seconds(60)) {
            descriptors.filter { descriptor in
                var poll = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                return Darwin.poll(&poll, 1, 0) > 0
            }.count >= 4
        })
        descriptors.forEach { close($0) }
        // And when they are gone there is room again.
        var isServed = false
        for _ in 0..<200 where !isServed {
            isServed = await !stage.client(seconds: 5).call("list_sessions", arguments: [:]).isError
            if !isServed { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(isServed)
    }

    // MARK: Bounds

    @Test func callsAreFewAtOnceAndPerMinute() async throws {
        let stage = try Stage()
        defer { stage.end() }
        let session = await stage.tools.userSession()
        stage.tools.sessions.letAgentsUse(session, true)
        let client = stage.client()
        let waiting = (0..<AgentLimits.concurrentCalls).map { _ in
            Task { await client.call("interact", arguments: ["session": "S1", "action": "wait", "seconds": 45]) }
        }
        try #require(await Wait.until(timeout: .seconds(60)) { stage.bridge.clients.first?.callCount == AgentLimits.concurrentCalls })
        #expect(await client.call("list_sessions", arguments: [:]).structured?["error"]?.stringValue == "busy")
        waiting.forEach { $0.cancel() }
        for task in waiting { _ = await task.value }
        try #require(await Wait.until(timeout: .seconds(60)) { stage.bridge.clients.first?.callCount == 0 })
        var limited = false
        for _ in 0..<(AgentLimits.callsPerMinute + 10) where !limited {
            limited = await client.call("list_sessions", arguments: [:]).structured?["error"]?.stringValue == "rate_limited"
        }
        #expect(limited)
        #expect(await !stage.client("codex").call("list_sessions", arguments: [:]).isError, "another client has its own count")
    }

    @Test func noiseOnTheSocketDoesNoHarm() async throws {
        let stage = try Stage()
        defer { stage.end() }
        _ = await stage.tools.userSession()
        var random = SystemRandomNumberGenerator()
        for _ in 0..<6 {
            let descriptor = try UnixSocket.connect(to: stage.files.socket.path)
            var bytes = (0..<4_000).map { _ in UInt8.random(in: 0...255, using: &random) }
            bytes += Array("\n{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"call\",\"params\":{\"tool\":[],\"arguments\":null}}\n[[[[\n".utf8)
            _ = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            close(descriptor)
        }
        var isServed = false
        for _ in 0..<200 where !isServed { isServed = await !stage.client(seconds: 5).call("list_sessions", arguments: [:]).isError }
        #expect(isServed)
    }

    // MARK: The board

    @Test func aQuestionReachesTheAgentAndItsAnswerTheBoard() async throws {
        let stage = try Stage(.read)
        defer { stage.end() }
        let session = await stage.tools.userSession()
        let events = OSAllocatedUnfairLock<[String]>(initialState: [])
        let client = BridgeClient(files: stage.files, helloSeconds: 60) { resource, text in events.withLock { $0.append("\(resource) \(text)") } }
        client.clientConnected(MCPClientInfo(name: "claude-code", version: "2.1"))
        _ = await client.call("list_sessions", arguments: [:])
        let evidence = try #require(await stage.bridge.evidence(of: session))
        let question = try #require(stage.tools.board.ask("Why is ${NO_SUCH} left in burl?", evidence: evidence, session: "S1"))
        #expect(await Wait.until(timeout: .seconds(60)) { events.withLock { $0.contains { $0.contains("ccinn://questions") && $0.contains(question.label) } } })
        #expect(await client.call("list_questions", arguments: [:]).text.contains("Why is"))
        let claimed = await client.call("claim_question", arguments: ["id": "Q1"])
        #expect(claimed.text.contains("bill.dsp.example") && claimed.text.contains("# Trackers of"))
        var received: [AgentAnswer] = []
        stage.tools.board.answerReceiver = { answer, _ in received.append(answer) }
        let answered = await client.call("answer_question", arguments: [
            "id": "Q1", "answer": "`burl.go` writes it.", "confidence": "high",
            "references": [["file": "internal/adx/burl.go", "line": 42, "note": "the template"], ["line": 7], "x"],
        ])
        #expect(!answered.isError, "\(answered.text)")
        let answer = try #require(stage.tools.board.questions.first?.answer)
        #expect(answer.references == [AgentReference(file: "internal/adx/burl.go", line: 42, note: "the template")] && answer.agentName == "claude-code" && answer.confidence == "high")
        #expect(received == [answer])
    }

    // MARK: The real program

    /// The proxy as a coding agent starts it: the app's own program with `--mcp`, its standard input and output.
    private final class ProxyProcess: @unchecked Sendable {
        // `@unchecked Sendable`: `lines` is locked; the rest is used by the test alone.
        private let process = Process()
        private let input = Pipe(), output = Pipe(), errors = Pipe()
        private let lines = OSAllocatedUnfairLock(initialState: (framer: LineFramer(), lines: [String]()))

        init(_ arguments: [String]) throws {
            process.executableURL = try #require(Self.program)
            process.arguments = arguments
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            output.fileHandleForReading.readabilityHandler = { [lines] handle in
                let bytes = Array(handle.availableData)
                lines.withLock { state in
                    for event in state.framer.append(bytes) { if case let .line(line) = event { state.lines.append(line) } }
                }
            }
            errors.fileHandleForReading.readabilityHandler = { _ = $0.availableData }
            try process.run()
        }

        /// Next to the test bundle, whichever build system made it.
        private static var program: URL? {
            var directory = Bundle(for: AnchorClass.self).bundleURL
            for _ in 0..<5 {
                directory.deleteLastPathComponent()
                let candidate = directory.appendingPathComponent("CcinnOpenRTB")
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory), !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: candidate.path) {
                    return candidate
                }
            }
            return nil
        }

        private final class AnchorClass {}

        var all: [String] { lines.withLock { $0.lines } }
        var isRunning: Bool { process.isRunning }

        func send(_ line: String) { input.fileHandleForWriting.write(Data((line + "\n").utf8)) }
        func closeInput() { try? input.fileHandleForWriting.close() }
        func terminate() { if process.isRunning { process.terminate() } }

        @MainActor
        func answer(_ id: Int64) async throws -> JSONValue {
            func find() -> JSONValue? { all.compactMap { try? JSONValue.parse($0) }.first { $0["id"]?.intValue == id } }
            try #require(await Wait.until(timeout: .seconds(60)) { find() != nil }, "no answer to \(id): \(all)")
            return try #require(find())
        }
    }

    @Test func theRealProxyServesAnAgentEndToEnd() async throws {
        let stage = try Stage()
        defer { stage.end() }
        _ = await stage.tools.userSession()
        let proxy = try ProxyProcess(["--mcp", "--mcp-directory", stage.files.directory.path])
        defer { proxy.terminate() }
        proxy.send(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"roots":{}},"clientInfo":{"name":"claude-code","version":"2.1.0"}}}"#)
        #expect(try await proxy.answer(0)["result"]?["serverInfo"]?["name"]?.stringValue == "ccinnopenrtb")
        proxy.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        // The app lists it before it asked anything.
        #expect(await Wait.until(timeout: .seconds(60)) { stage.bridge.clients.first?.label.name == "claude-code" })
        proxy.send(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        #expect(try await proxy.answer(1)["result"]?["tools"]?.arrayValue?.count == MCPTools.all.count)
        // Interleaved: an error, a call, noise and another call.
        let arguments: JSONValue = ["name": "render", "arguments": ["response": .string(AgentStage.response()), "request": .string(AgentStage.request()), "seconds": 0.2]]
        proxy.send(JSONRPCMessage.request(.number(2), "tools/call", arguments).serialized())
        proxy.send("garbage")
        proxy.send(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"check_trackers","arguments":{"session":"S1"}}}"#)
        let rendered = try await proxy.answer(2)
        #expect(rendered["result"]?["isError"]?.boolValue == false, "\(rendered.serialized().prefix(400))")
        #expect(rendered["result"]?["structuredContent"]?["session"]?.stringValue == "S2")
        #expect(rendered["result"]?["content"]?[0]?["text"]?.stringValue?.contains("# Session S2") == true)
        #expect(try await proxy.answer(3)["result"]?["structuredContent"]?["declared"]?.intValue == 2)
        // A question is pushed.
        stage.tools.board.ask("Why?", evidence: "none", session: "S1")
        #expect(await Wait.until(timeout: .seconds(60)) { proxy.all.contains { $0.contains("notifications/message") && $0.contains("Q1") } })
        // Nothing but protocol on standard output.
        #expect(proxy.all.allSatisfy { (try? JSONValue.parse($0))?["jsonrpc"]?.stringValue == "2.0" }, "\(proxy.all)")
        // The app turns it off mid-session; the proxy stays and says so.
        stage.set(.off)
        var answer: JSONValue?
        for id in 10..<40 where answer?["result"]?["structuredContent"]?["error"]?.stringValue != "bridge_off" {
            proxy.send(#"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"list_sessions"}}"#)
            answer = try await proxy.answer(Int64(id))
        }
        #expect(answer?["result"]?["structuredContent"]?["error"]?.stringValue == "bridge_off")
        // It ends with its client.
        proxy.closeInput()
        #expect(await Wait.until(timeout: .seconds(60)) { !proxy.isRunning })
    }

    /// `printf … | CcinnOpenRTB --mcp`: what was asked before the end is answered.
    @Test func aScriptThatClosesItsEndIsAnswered() async throws {
        let stage = try Stage(.read)
        defer { stage.end() }
        _ = await stage.tools.userSession()
        let proxy = try ProxyProcess(["--mcp", "--mcp-directory", stage.files.directory.path])
        defer { proxy.terminate() }
        proxy.send(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"script","version":"1"}}}"#)
        proxy.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        proxy.send(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_sessions","arguments":{}}}"#)
        proxy.closeInput()
        #expect(try await proxy.answer(1)["result"]?["isError"]?.boolValue == false)
        #expect(await Wait.until(timeout: .seconds(60)) { !proxy.isRunning })
    }

    @Test func theRealProxyWithoutTheAppSaysSo() async throws {
        let directory = "/tmp/ccnone-\(UUID().uuidString.prefix(8))"
        let proxy = try ProxyProcess(["--mcp", "--mcp-directory", directory])
        defer { proxy.terminate() }
        proxy.send(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"codex","version":"1"}}}"#)
        #expect(try await proxy.answer(0)["result"]?["protocolVersion"]?.stringValue == "2024-11-05")
        proxy.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        proxy.send(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_sessions","arguments":{}}}"#)
        let answer = try await proxy.answer(1)
        #expect(answer["result"]?["isError"]?.boolValue == true)
        #expect(answer["result"]?["content"]?[0]?["text"]?.stringValue?.contains("CcinnOpenRTB is not running") == true)
        #expect(!FileManager.default.fileExists(atPath: directory))
        proxy.closeInput()
        #expect(await Wait.until(timeout: .seconds(60)) { !proxy.isRunning })
    }
}

extension BridgeFiles {
    func remove() { try? FileManager.default.removeItem(at: directory) }
}
