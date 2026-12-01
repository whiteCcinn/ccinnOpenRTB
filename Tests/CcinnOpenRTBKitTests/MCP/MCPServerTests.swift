import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTBKit

@Suite("MCP server")
struct MCPServerTests {
    // MARK: Life cycle

    /// MCP "Version Negotiation": the version asked for when it is spoken, else the server's latest.
    @Test(arguments: [("2024-11-05", "2024-11-05"), ("2025-03-26", "2025-03-26"), ("2025-06-18", "2025-06-18"), ("2099-01-01", "2025-06-18"), ("", "2025-06-18")])
    func itNegotiatesTheVersion(asked: String, answered: String) throws {
        let test = ServerUnderTest(initialized: asked)
        let result = try #require(test.output.answer(to: "init")?["result"])
        #expect(result["protocolVersion"]?.stringValue == answered)
        #expect(result["serverInfo"]?["name"]?.stringValue == "ccinnopenrtb")
        #expect(result["serverInfo"]?["version"]?.stringValue == "9.9.9")
        #expect(result["capabilities"]?["tools"] != nil)
        #expect(result["instructions"]?.stringValue?.contains("Real mode") == true)
        #expect(test.backend.clients == [MCPClientInfo(name: "claude-code", version: "2.1.0")])
    }

    @Test func itAnswersPingBeforeInitialisingAndNothingElse() throws {
        let test = ServerUnderTest(initialized: nil)
        test.request(1, "ping")
        test.request(2, "tools/list")
        #expect(test.output.answer(to: 1)?["result"] == .object([:]))
        #expect(test.output.answer(to: 2)?["error"]?["code"]?.intValue == -32600)
    }

    @Test func itInitialisesOnce() throws {
        let test = ServerUnderTest()
        test.request(5, "initialize", ["protocolVersion": "2025-06-18"])
        #expect(test.output.answer(to: 5)?["error"]?["code"]?.intValue == -32600)
        #expect(test.backend.clients.count == 1)
    }

    /// A client's name is shown in the app's windows.
    @Test func aClientsNameIsALabel() throws {
        let client = MCPClientInfo(name: "evil\u{202E}\n\(String(repeating: "x", count: 500))", version: "\u{1B}[31m1")
        #expect(client.name.count <= AgentLimits.nameCharacters + 1)
        #expect(!client.name.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x202E })
        #expect(!client.version.unicodeScalars.contains { $0.value == 0x1B })
    }

    // MARK: A recorded transcript

    /// As Claude Code opens a server: initialize, initialized, tools/list, tools/call.
    @Test(arguments: MCPVersion.allCases)
    func aSessionFollowsTheProtocol(version: MCPVersion) async throws {
        let test = ServerUnderTest(initialized: version.rawValue)
        test.request(1, "tools/list")
        test.request(2, "tools/call", ["name": "list_sessions", "arguments": [:], "_meta": ["progressToken": 2]])
        let tools = try #require(test.output.answer(to: 1)?["result"]?["tools"]?.arrayValue)
        #expect(tools.count == MCPTools.all.count)
        for tool in tools {
            #expect(tool["name"]?.stringValue?.isEmpty == false)
            #expect((tool["description"]?.stringValue?.count ?? 0) > 20)
            #expect(tool["inputSchema"]?["type"]?.stringValue == "object")
            #expect((tool["annotations"] != nil) == version.hasToolAnnotations)
            #expect((tool["title"] != nil) == version.hasStructuredContent)
        }
        let answer = try await test.output.awaitAnswer(to: 2)
        #expect(answer["result"]?["content"]?[0]?["text"]?.stringValue == "called list_sessions")
        #expect((answer["result"]?["structuredContent"] != nil) == version.hasStructuredContent)
        // A client may show its model the data alone: the text is in it.
        if version.hasStructuredContent { #expect(answer["result"]?["structuredContent"]?["text"]?.stringValue == "called list_sessions") }
        #expect(answer["result"]?["isError"]?.boolValue == false)
    }

    @Test func everyMessageIsOneLineOfJSON() async throws {
        let test = ServerUnderTest(FakeBackend { _, _ in MCPToolResult("line 1\nline 2\r\n\u{2028}quote \" tab\t", structured: ["a": 1], pictures: [Data([1, 2, 3])]) })
        test.request(1, "tools/call", ["name": "list_sessions"])
        _ = try await test.output.awaitAnswer(to: 1)
        #expect(test.output.all.allSatisfy { !$0.contains("\n") && !$0.contains("\r") && !$0.contains("\u{2028}") })
        let content = try #require(test.output.answer(to: 1)?["result"]?["content"]?.arrayValue)
        #expect(content[1]["type"]?.stringValue == "image" && content[1]["data"]?.stringValue == "AQID")
        #expect(test.output.answer(to: 1)?["result"]?["structuredContent"] == nil, "a picture is not lost to a client that shows the data alone")
    }

    // MARK: Tools

    @Test func wrongArgumentsAreTheToolsErrorAndReachNothing() async throws {
        let test = ServerUnderTest()
        let cases: [(JSONValue, String)] = [
            (["name": "validate"], "`response` is required"),
            (["name": "validate", "arguments": ["response": 5]], "must be a string or an object"),
            (["name": "render", "arguments": ["response": "{}", "real": true]], "`real` is not an argument of render"),
            (["name": "render", "arguments": ["response": "{}", "seconds": 1_000_000]], "at most 45"),
            (["name": "render", "arguments": ["response": "{}", "placement": "billboard"]], "must be one of"),
            (["name": "interact", "arguments": ["action": "confirm"]], "must be one of"),
            (["name": "validate", "arguments": ["response": .null]], "`response` is required"),
        ]
        for (index, (params, text)) in cases.enumerated() {
            let id = JSONValue.int(Int64(index))
            test.request(id, "tools/call", params)
            let answer = try await test.output.awaitAnswer(to: id)
            #expect(answer["result"]?["isError"]?.boolValue == true)
            #expect(answer["result"]?["content"]?[0]?["text"]?.stringValue?.contains(text) == true, "\(answer.serialized())")
        }
        test.request(90, "tools/call", ["name": "send_notice"])
        #expect(test.output.answer(to: 90)?["error"]?["code"]?.intValue == -32602)
        test.request(91, "tools/call", ["arguments": [:]])
        #expect(test.output.answer(to: 91)?["error"]?["code"]?.intValue == -32602)
        #expect(test.backend.calls.isEmpty)
    }

    /// There is no tool, and no argument of one, that could enter Real mode, send, follow a click or name a file to read.
    @Test func noToolNamesWhatAgentsMayNotDo() {
        for tool in MCPTools.all {
            #expect(!["mode", "send", "confirm", "follow", "notice", "file", "path", "fire"].contains { tool.name.contains($0) }, "\(tool.name)")
            for property in tool.properties {
                #expect(!["mode", "real", "confirm", "follow", "send", "file", "path", "url"].contains(property.name), "\(tool.name).\(property.name)")
                // `references` says which code an answer rests on: shown, never read.
                #expect(property.name != "references" || tool.name == "answer_question")
            }
        }
    }

    @Test func requestsRunAtOnceAndAreAnsweredAsTheyFinish() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let test = ServerUnderTest(FakeBackend { name, _ in
            if name == "get_report" { for await _ in gate.stream { break } }
            return MCPToolResult(name)
        })
        test.request(1, "tools/call", ["name": "get_report"])
        test.request(2, "tools/call", ["name": "list_sessions"])
        _ = try await test.output.awaitAnswer(to: 2)
        #expect(test.output.answer(to: 1) == nil)
        gate.continuation.yield()
        _ = try await test.output.awaitAnswer(to: 1)
    }

    /// MCP "Cancellation": no answer follows.
    @Test func aCancelledRequestIsNotAnswered() async throws {
        let test = ServerUnderTest(FakeBackend { name, _ in
            if name == "get_report" { try? await Task.sleep(for: .seconds(120)) }
            return MCPToolResult(name)
        })
        test.request("slow", "tools/call", ["name": "get_report"])
        try #require(await MCPWait.until { test.backend.calls == ["get_report"] })
        test.server.receive(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"slow","reason":"user"}}"#)
        try #require(await MCPWait.until { test.backend.cancelled == 1 })
        test.request(2, "tools/call", ["name": "list_sessions"])
        _ = try await test.output.awaitAnswer(to: 2)
        #expect(test.output.answer(to: "slow") == nil)
        // What does not run cannot be cancelled, and does no harm.
        test.server.receive(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":12345}}"#)
    }

    @Test func tooManyRequestsAtOnceAreRefused() async throws {
        let test = ServerUnderTest(FakeBackend { _, _ in
            try? await Task.sleep(for: .seconds(120))
            return MCPToolResult("")
        })
        for id in 0..<AgentLimits.concurrentRequests { test.request(.int(Int64(id)), "tools/call", ["name": "list_sessions"]) }
        test.request(999, "tools/call", ["name": "list_sessions"])
        #expect(test.output.answer(to: 999)?["error"]?["code"]?.intValue == -32000)
        // An id that is running cannot be used again.
        test.request(0, "tools/call", ["name": "list_sessions"])
        #expect(test.output.answer(to: 0)?["error"]?["code"]?.intValue == -32600)
        test.server.end()
        try #require(await MCPWait.until { test.backend.cancelled == AgentLimits.concurrentRequests })
    }

    // MARK: Prompts and resources

    @Test func promptsAreTextForTheAgent() throws {
        let test = ServerUnderTest()
        test.request(1, "prompts/list")
        let prompts = try #require(test.output.answer(to: 1)?["result"]?["prompts"]?.arrayValue)
        #expect(Set(prompts.compactMap { $0["name"]?.stringValue }) == ["check_this_delivery", "why_did_it_not_render", "review_my_adx_code", "answer_my_questions"])
        test.request(2, "prompts/get", ["name": "review_my_adx_code", "arguments": ["path": "internal/adx", "session": "S2"]])
        let text = try #require(test.output.answer(to: 2)?["result"]?["messages"]?[0]?["content"]?["text"]?.stringValue)
        #expect(text.contains("internal/adx") && text.contains("S2"))
        test.request(3, "prompts/get", ["name": "nothing"])
        #expect(test.output.answer(to: 3)?["error"]?["code"]?.intValue == -32602)
    }

    @Test func resourcesAreReadThroughTheTools() async throws {
        let test = ServerUnderTest()
        test.request(1, "resources/list")
        #expect(test.output.answer(to: 1)?["result"]?["resources"]?.arrayValue?.count == 3)
        test.request(2, "resources/read", ["uri": "ccinn://session/S1/report"])
        #expect(try await test.output.awaitAnswer(to: 2)["result"]?["contents"]?[0]?["text"]?.stringValue == "called get_report")
        test.request(3, "resources/read", ["uri": "ccinn://help"])
        #expect(try await test.output.awaitAnswer(to: 3)["result"]?["contents"]?[0]?["text"]?.stringValue?.contains("CcinnOpenRTB") == true)
        for (id, uri) in [(4, "file:///etc/passwd"), (5, "ccinn://session/../report"), (6, "ccinn://session//report"), (7, "")] {
            test.request(.int(Int64(id)), "resources/read", ["uri": .string(uri)])
            if uri.contains("..") { continue }  // an id no session has: the tool says so
            #expect(test.output.answer(to: .int(Int64(id)))?["error"]?["code"]?.intValue == -32002, "\(uri)")
        }
    }

    @Test func aNewQuestionIsToldToSubscribers() throws {
        let test = ServerUnderTest()
        test.server.notify(resource: "ccinn://questions", text: "The user asked a question")
        #expect(test.output.messages.contains { $0["method"]?.stringValue == "notifications/message" })
        #expect(!test.output.messages.contains { $0["method"]?.stringValue == "notifications/resources/updated" })
        test.request(1, "resources/subscribe", ["uri": "ccinn://questions"])
        test.server.notify(resource: "ccinn://questions", text: "Another")
        #expect(test.output.messages.contains { $0["method"]?.stringValue == "notifications/resources/updated" && $0["params"]?["uri"]?.stringValue == "ccinn://questions" })
        test.request(2, "resources/unsubscribe", ["uri": "ccinn://questions"])
        let count = test.output.messages.count { $0["method"]?.stringValue == "notifications/resources/updated" }
        test.server.notify(resource: "ccinn://questions", text: "And another")
        #expect(test.output.messages.count { $0["method"]?.stringValue == "notifications/resources/updated" } == count)
    }

    @Test func nothingIsToldBeforeTheClientIsReady() {
        let test = ServerUnderTest(initialized: nil)
        test.server.notify(resource: "ccinn://questions", text: "early")
        #expect(test.output.all.isEmpty)
    }

    // MARK: Anything else

    @Test(arguments: [
        ("", -32700), ("{", -32700), ("nonsense", -32700), ("\u{0}", -32700), ("5", -32600), ("null", -32600), ("\"text\"", -32600), ("{}", -32600),
        (#"{"jsonrpc":"1.0","id":1,"method":"ping"}"#, -32600), (#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#, -32600),
        (#"{"jsonrpc":"2.0","id":1.5,"method":"ping"}"#, -32600), (#"{"jsonrpc":"2.0","id":{},"method":"ping"}"#, -32600),
        (#"{"jsonrpc":"2.0","id":7,"method":5}"#, -32600), (#"{"jsonrpc":"2.0","id":7,"method":"ping","params":[1]}"#, -32600),
        (#"{"jsonrpc":"2.0","id":7,"method":"no/such"}"#, -32601), (#"{"jsonrpc":"2.0","id":7}"#, -32600),
    ])
    func whatIsWrongIsAnsweredWithAnError(line: String, code: Int) throws {
        let test = ServerUnderTest()
        let before = test.output.all.count
        test.server.receive(line)
        let answers = test.output.messages.dropFirst(before)
        #expect(answers.count == 1)
        #expect(answers.first?["error"]?["code"]?.intValue == Int64(code), "\(line): \(test.output.all.last ?? "")")
    }

    @Test func deepNestingIsRefused() {
        let test = ServerUnderTest()
        test.server.receive(String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000))
        #expect(test.output.messages.last?["error"]?["code"]?.intValue == -32700)
    }

    @Test func responsesAndUnknownNotificationsAreIgnored() {
        let test = ServerUnderTest()
        let before = test.output.all.count
        test.server.receive(#"{"jsonrpc":"2.0","id":1,"result":{}}"#)
        test.server.receive(#"{"jsonrpc":"2.0","id":1,"error":{"code":"x"}}"#)
        test.server.receive(#"{"jsonrpc":"2.0","method":"notifications/whatever","params":{}}"#)
        #expect(test.output.all.count == before)
    }

    /// JSON-RPC batches: 2025-03-26 and before; gone in 2025-06-18.
    @Test func batchesFollowTheVersion() async throws {
        let batch = #"[{"jsonrpc":"2.0","id":1,"method":"ping"},{"jsonrpc":"2.0","method":"notifications/x"},{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_sessions"}},7]"#
        let old = ServerUnderTest(initialized: "2025-03-26")
        old.server.receive(batch)
        _ = try await old.output.awaitAnswer(to: 2)
        #expect(old.output.answer(to: 1)?["result"] != nil)
        #expect(old.output.messages.contains { $0["id"] == .null && $0["error"] != nil })
        let new = ServerUnderTest(initialized: "2025-06-18")
        new.server.receive(batch)
        #expect(new.output.messages.last?["error"]?["code"]?.intValue == -32600)
        old.server.receive("[]")
        #expect(old.output.messages.last?["error"]?["code"]?.intValue == -32600)
        old.server.receive("[" + Array(repeating: "1", count: 500).joined(separator: ",") + "]")
        #expect(old.output.messages.last?["error"]?["code"]?.intValue == -32000)
    }

    /// Random bytes and mangled messages: never a crash, always JSON out.
    @Test func noiseDoesNoHarm() {
        var random = SystemRandomNumberGenerator()
        let template = Array(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"validate","arguments":{"response":"{}"}}}"#.utf8)
        let test = ServerUnderTest()
        for _ in 0..<2_000 {
            var bytes = template
            for _ in 0..<Int.random(in: 1...12, using: &random) {
                let index = Int.random(in: 0..<bytes.count, using: &random)
                switch Int.random(in: 0..<3, using: &random) {
                case 0: bytes[index] = UInt8.random(in: 0...255, using: &random)
                case 1: bytes.remove(at: index)
                default: bytes.insert(contentsOf: bytes[index...].prefix(20), at: index)
                }
                if bytes.isEmpty { bytes = template }
            }
            test.server.receive(String(decoding: bytes, as: UTF8.self))
        }
        #expect(test.output.all.allSatisfy { (try? JSONValue.parse($0)) != nil })
        test.request("alive", "ping")
        #expect(test.output.answer(to: "alive") != nil)
    }

    @Test func nothingIsWrittenAfterTheEnd() {
        let test = ServerUnderTest()
        let before = test.output.all.count
        test.server.end()
        test.request(1, "ping")
        test.server.notify(resource: "ccinn://questions", text: "x")
        #expect(test.output.all.count == before)
    }

    @Test func aRateIsBounded() {
        var limiter = RateLimiter(limit: 3, window: 60)
        var allowed: [Bool] = []
        for now in [0.0, 1, 2, 59, 60.5, 60.6] { allowed.append(limiter.allow(at: now)) }
        #expect(allowed == [true, true, true, false, true, false])
    }
}
