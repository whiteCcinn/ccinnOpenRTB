@testable import CcinnOpenRTBKit
import Darwin
import Foundation
import Testing

/// A temporary folder with made-up commands (shell scripts), in a path with a space and a quote. No test runs a real one.
final class FakeCLI: Sendable {
    let root: URL
    let folder: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("ccinn fake's “CLIs” \(UUID().uuidString)", isDirectory: true)
        folder = root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var workspaces: URL { root.appendingPathComponent("workspaces", isDirectory: true) }

    /// Writes `name` as a script and returns its path.
    @discardableResult
    func script(_ name: String, _ body: String, interpreter: String = "#!/bin/sh\n", executable: Bool = true) throws -> String {
        let file = folder.appendingPathComponent(name)
        try Data((interpreter + body).utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: file.path)
        return file.path
    }

    func read(_ name: String) -> String? { try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8) }
    func path(_ name: String) -> String { root.appendingPathComponent(name).path }

    /// What a claude new enough for the app says in `--help`.
    static let claudeHelp = AssistantArguments.required(.claude).joined(separator: " x\n  ") + "\n  --no-chrome\n  --permission-mode <mode>\n"
    static let codexHelp = AssistantArguments.required(.codex).joined(separator: " x\n  ") + "\n"
    static let codexFeatures = """
    shell_tool                               stable             true
    unified_exec                             stable             true
    hooks                                    stable             true
    plugins                                  stable             true
    apply_patch_freeform                     removed            false
    fast_mode                                stable             true
    """

    /// A claude: says its help and version; a question runs `answer` with the prompt on its standard input.
    @discardableResult
    func claude(_ answer: String, name: String = "claude", help: String = FakeCLI.claudeHelp) throws -> String {
        try script(name, """
        here='\(root.path.replacingOccurrences(of: "'", with: "'\\''"))'
        case "$1" in
        --help) cat <<'HELP'
        \(help)
        HELP
        exit 0;;
        --version) echo '9.8.7 (Claude Code)'; exit 0;;
        esac
        \(answer)
        """)
    }

    @discardableResult
    func codex(_ answer: String, features: String = FakeCLI.codexFeatures, help: String = FakeCLI.codexHelp) throws -> String {
        try script("codex", """
        here='\(root.path.replacingOccurrences(of: "'", with: "'\\''"))'
        if [ "$1" = features ]; then cat <<'LIST'
        \(features)
        LIST
        exit 0; fi
        if [ "$2" = --help ]; then cat <<'HELP'
        \(help)
        HELP
        exit 0; fi
        \(answer)
        """)
    }
}

enum ClaudeLines {
    static let start = #"{"type":"system","subtype":"init","tools":[],"mcp_servers":[],"model":"claude-x"}"#

    static func delta(_ text: String) -> String {
        #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(text)"}}}"#
    }

    static let result = #"{"type":"result","subtype":"success","is_error":false,"result":"Hello world","total_cost_usd":0.012,"usage":{"input_tokens":10,"cache_read_input_tokens":5,"output_tokens":3}}"#
}

extension AsyncStream where Element == AssistantEvent {
    func collect() async -> [AssistantEvent] {
        var events: [AssistantEvent] = []
        for await event in self { events.append(event) }
        return events
    }
}

extension [AssistantEvent] {
    var text: String {
        compactMap { if case let .text(text) = $0 { text } else { nil } }.joined()
    }

    var failure: AssistantFailure? {
        compactMap { if case let .failed(failure) = $0 { failure } else { nil } }.last
    }
}

/// Whether a process is running (a zombie counts).
func processExists(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

/// Polls until `condition` holds.
func settles(_ timeout: Duration = .seconds(60), _ condition: @Sendable () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        if clock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// A counter tests share with closures.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add(_ amount: Int = 1) { lock.withLock { value += amount } }
}
