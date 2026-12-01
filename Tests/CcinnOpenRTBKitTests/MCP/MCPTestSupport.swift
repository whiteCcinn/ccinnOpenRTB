import Foundation
import os
import RTBKit
import Testing
@testable import CcinnOpenRTBKit

/// What a server wrote, message by message.
final class MCPOutput: Sendable {
    private let lines = OSAllocatedUnfairLock<[String]>(initialState: [])

    func write(_ line: String) { lines.withLock { $0.append(line) } }
    var all: [String] { lines.withLock { $0 } }
    var messages: [JSONValue] { all.compactMap { try? JSONValue.parse($0) } }

    func answer(to id: JSONValue) -> JSONValue? { messages.first { $0["id"] == id } }

    /// The answer to `id`, once it came.
    func awaitAnswer(to id: JSONValue) async throws -> JSONValue {
        try #require(await MCPWait.until { self.answer(to: id) != nil }, "no answer to \(id.serialized()); got \(all)")
        return try #require(answer(to: id))
    }
}

enum MCPWait {
    /// Whether `condition` came true in time.
    static func until(timeout: Duration = .seconds(60), _ condition: @Sendable () async -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }
}

/// Answers tool calls as a test says.
final class FakeBackend: MCPBackend {
    private let answerer: @Sendable (String, JSONValue) async -> MCPToolResult
    private let state = OSAllocatedUnfairLock(initialState: (clients: [MCPClientInfo](), calls: [String](), cancelled: 0))

    init(_ answerer: @escaping @Sendable (String, JSONValue) async -> MCPToolResult = { name, _ in MCPToolResult("called \(name)", structured: ["tool": .string(name)]) }) {
        self.answerer = answerer
    }

    var clients: [MCPClientInfo] { state.withLock { $0.clients } }
    var calls: [String] { state.withLock { $0.calls } }
    var cancelled: Int { state.withLock { $0.cancelled } }

    func clientConnected(_ client: MCPClientInfo) { state.withLock { $0.clients.append(client) } }

    func call(_ tool: String, arguments: JSONValue) async -> MCPToolResult {
        state.withLock { $0.calls.append(tool) }
        let result = await answerer(tool, arguments)
        if Task.isCancelled { state.withLock { $0.cancelled += 1 } }
        return result
    }
}

/// A server with what it writes.
struct ServerUnderTest {
    let output = MCPOutput()
    let backend: FakeBackend
    let server: MCPServer

    init(_ backend: FakeBackend = FakeBackend(), initialized version: String? = "2025-06-18") {
        self.backend = backend
        server = MCPServer(backend: backend, serverVersion: "9.9.9", output: { [output] in output.write($0) })
        guard let version else { return }
        server.receive(#"{"jsonrpc":"2.0","id":"init","method":"initialize","params":{"protocolVersion":"\#(version)","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1.0"}}}"#)
        server.receive(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
    }

    func request(_ id: JSONValue, _ method: String, _ params: JSONValue = [:]) {
        server.receive((["jsonrpc": "2.0", "id": id, "method": .string(method), "params": params] as JSONValue).serialized())
    }
}

extension BridgeFiles {
    /// A short directory of this test's own (a socket's path is at most 103 bytes).
    static func temporary() -> BridgeFiles {
        BridgeFiles(directory: URL(fileURLWithPath: "/tmp/ccmcp-\(UUID().uuidString.prefix(8))", isDirectory: true))
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}
