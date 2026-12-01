import Darwin
import Foundation
import os
import RTBKit

/// `CcinnOpenRTB --mcp`: an MCP server on standard input and output, for a coding agent to start. It answers the protocol
/// itself and passes tool calls on to the running app; it draws nothing, opens no app and reads no file. Only protocol is
/// written to standard output.
public enum MCPProxy {
    public static let flag = "--mcp"
    /// Where the app listens, when not at the usual place (tests).
    static let directoryFlag = "--mcp-directory"

    private static let lastAnswersTime = DispatchTimeInterval.seconds(20)

    public static func isRequested(in arguments: [String] = CommandLine.arguments) -> Bool { arguments.dropFirst().contains(flag) }

    /// Serves until standard input ends. Call from the main thread, before anything else.
    public static func run(arguments: [String] = CommandLine.arguments) -> Never {
        signal(SIGPIPE, SIG_IGN)
        let files = arguments.firstIndex(of: directoryFlag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            .map { BridgeFiles(directory: URL(fileURLWithPath: $0, isDirectory: true)) } ?? .standard
        log("serving MCP on stdio for \(AppInfo.productName) \(AppInfo.version); socket \(files.socket.path)")
        let output = LineWriter(descriptor: STDOUT_FILENO)
        let events = OSAllocatedUnfairLock<MCPServer?>(initialState: nil)
        let client = BridgeClient(files: files) { resource, text in events.withLock { $0 }?.notify(resource: resource, text: text) }
        let server = MCPServer(backend: client) { line in output.write(line) }
        events.withLock { $0 = server }
        let connecting = Task { await client.stayConnected() }

        var framer = LineFramer(maxLineBytes: AgentLimits.messageBytes)
        var buffer = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let count = read(STDIN_FILENO, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            for event in framer.append(Array(buffer[0..<count])) {
                switch event {
                case let .line(line): server.receive(line)
                case .oversized: server.receiveOversized()
                }
            }
        }
        connecting.cancel()
        // A script may close its end right after asking: what runs gets a moment to be answered.
        let deadline = DispatchTime.now() + lastAnswersTime
        while !server.isIdle, DispatchTime.now() < deadline { usleep(20_000) }
        server.end()
        client.close()
        exit(0)
    }

    static func log(_ text: String) {
        FileHandle.standardError.write(Data("ccinnopenrtb-mcp: \(text)\n".utf8))
    }
}

/// Writes whole lines, one at a time, from any thread. A client that does not read holds its own calls up, nothing else.
final class LineWriter: @unchecked Sendable {
    // `@unchecked Sendable`: `hasFailed` is used under `lock`, which is held while a line is written.
    private let descriptor: Int32
    private let lock = NSLock()
    private var hasFailed = false

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    func write(_ line: String) {
        let bytes = Array(line.utf8) + [0x0A]
        lock.withLock {
            guard !hasFailed else { return }
            var offset = 0
            while offset < bytes.count {
                let count = bytes[offset...].withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
                if count < 0, errno == EINTR { continue }
                guard count > 0 else {
                    // The client does not read any more.
                    hasFailed = true
                    return
                }
                offset += count
            }
        }
    }
}
