@testable import CcinnOpenRTBKit
import Foundation
import Testing

@Suite("Assistant: finding the commands")
struct CLIDetectorTests {
    let fake: FakeCLI

    init() throws { fake = try FakeCLI() }

    /// A detector whose login shell is a script, so the user's own start-up files are never read.
    private func detector(_ shell: String = "/bin/zsh", app: [String: String] = [:], run: @escaping CLIDetector.Run = { await CLIProcess.output(of: $0, limits: $1) }) -> CLIDetector {
        CLIDetector(home: fake.root.path, shell: shell, appEnvironment: app, run: run)
    }

    /// Answers as a login shell whose start-up file writes something first.
    private func answer(commands: [String: String] = [:], path: [String] = [], variables: [String: String] = [:]) -> String {
        var text = "Welcome back!\nccinn"
        for provider in AssistantProvider.allCases {
            text += "\nccinn-a5d1c0e8:\(provider.command)\n" + (commands[provider.command].map { $0 + "\n" } ?? "")
        }
        text += "\nccinn-a5d1c0e8:env\n"
        for (name, value) in variables.merging(["PATH": path.joined(separator: ":")], uniquingKeysWith: { $1 }) { text += "\(name)=\(value)\0" }
        return text + "\nccinn-a5d1c0e8:end\n"
    }

    @Test func whatTheLoginShellSaysIsRead() async throws {
        let claude = try fake.claude("")
        let text = answer(commands: ["claude": claude, "codex": "alias codex='/nowhere/codex --yolo'"], path: ["/usr/bin", "relative", fake.folder.path],
                          variables: ["ANTHROPIC_API_KEY": "k=1", "MULTI": "a\nb"])
        let shell = try #require(CLIDetector.parse(text))
        #expect(shell.commands == ["claude": claude])
        #expect(shell.path == ["/usr/bin", fake.folder.path])
        #expect(shell.variables["ANTHROPIC_API_KEY"] == "k=1")
        #expect(shell.variables["MULTI"] == "a\nb")
        #expect(CLIDetector.parse("nothing of it") == nil)
        let found = try #require(await detector().detect(.claude, shell: shell))
        #expect(found == DetectedCLI(provider: .claude, path: claude, source: .loginShell, version: "9.8.7"))
        // An alias is no file: the PATH is searched as the shell would.
        let codex = try fake.script("codex", "echo codex-cli 0.172.0")
        #expect(await detector().detect(.codex, shell: shell) == DetectedCLI(provider: .codex, path: codex, source: .loginShell, version: "0.172.0"))
    }

    /// The real zsh, with a start-up folder of the test's own.
    @Test func aRealLoginShellFindsItWithANoisyStartUpFile() async throws {
        let claude = try fake.claude("")
        try Data("echo noise; export PATH=\"\(fake.folder.path):$PATH\"; export ANTHROPIC_API_KEY=from-profile\n".utf8).write(to: fake.root.appendingPathComponent(".zprofile"))
        let shell = await detector(app: ["HOME": fake.root.path, "CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "s", "ANTHROPIC_API_KEY": "from-the-parent"]).loginShell()
        #expect(shell.commands["claude"] == claude)
        #expect(shell.variables["ANTHROPIC_API_KEY"] == "from-profile")
        #expect(shell.variables["CLAUDECODE"] == nil)
        #expect(shell.variables["CLAUDE_CODE_SESSION_ID"] == nil)
    }

    /// One command on the login shell's PATH, the other only on the interactive shell's.
    @Test func aPathSetOnlyForInteractiveShellsIsFoundToo() async throws {
        let claude = try fake.claude("")
        let other = fake.root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let codex = other.appendingPathComponent("codex").path
        try FileManager.default.moveItem(atPath: try fake.codex(""), toPath: codex)
        try Data("export PATH=\"\(fake.folder.path):$PATH\"; export ONLY_LOGIN=1\n".utf8).write(to: fake.root.appendingPathComponent(".zprofile"))
        try Data("export PATH=\"\(other.path):$PATH\"; export ONLY_INTERACTIVE=1\n".utf8).write(to: fake.root.appendingPathComponent(".zshrc"))
        // A codex where every login shell looks would be found first.
        try #require(!["/usr/local/bin/codex", "/usr/bin/codex"].contains { FileManager.default.fileExists(atPath: $0) })
        let shell = await detector(app: ["HOME": fake.root.path]).loginShell()
        #expect(shell.commands == ["claude": claude, "codex": codex])
        #expect(shell.path.contains(fake.folder.path) && shell.path.contains(other.path))
        #expect(shell.variables["ONLY_LOGIN"] == "1" && shell.variables["ONLY_INTERACTIVE"] == "1")
    }

    @Test func aShellThatHangsOrIsMissingIsSurvived() async throws {
        let hanging = detector { _, _ in (CLIOutcome(end: .timedOut, outputBytes: 0, errorText: ""), "half an ans") }
        #expect(await hanging.loginShell() == LoginShellEnvironment())
        // An unknown shell is not handed flags it may not know.
        let seen = Seen()
        _ = await detector("/usr/local/bin/nu") { command, _ in
            seen.add(command)
            return (CLIOutcome(end: .exited(0), outputBytes: 0, errorText: ""), "")
        }.loginShell()
        #expect(seen.commands.allSatisfy { $0.executable == "/bin/zsh" })
        #expect(seen.commands.count == 2)
    }

    @Test func installFoldersAreSearchedWhenTheShellFindsNothing() async throws {
        let detector = detector()
        #expect(await detector.detect(.claude, shell: LoginShellEnvironment())?.path.hasPrefix(fake.root.path) != true)
        let nvm = fake.root.appendingPathComponent(".nvm/versions/node")
        for version in ["v9.1.0", "v22.3.0"] {
            let bin = nvm.appendingPathComponent(version + "/bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try FileManager.default.copyItem(atPath: fake.claude("", name: "source-\(version)"), toPath: bin.appendingPathComponent("claude").path)
        }
        let paths = detector.wellKnownPaths(.claude)
        let newest = try #require(paths.firstIndex { $0.contains("v22.3.0") }), oldest = try #require(paths.firstIndex { $0.contains("v9.1.0") })
        #expect(newest < oldest)
        let local = fake.root.appendingPathComponent(".claude/local")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: fake.folder.appendingPathComponent("source-v9.1.0").path, toPath: local.appendingPathComponent("claude").path)
        let found = try #require(await detector.detect(.claude, shell: LoginShellEnvironment()))
        #expect(found.source == .wellKnown)
        #expect(found.path == local.path + "/claude")
    }

    @Test func aCommandThatCannotBeUsedSaysWhy() async throws {
        let detector = detector()
        func problem(_ path: String) async -> String? { await detector.check(path, provider: .claude, source: .manual, shell: LoginShellEnvironment()).problem }
        #expect(await problem("claude")?.contains("full path") == true)
        #expect(await problem(fake.path("no such")) == "There is no file at this path.")
        #expect(await problem(fake.folder.path) == "This is a folder, not a command.")
        #expect(await problem(try fake.script("plain", "echo 1.2.3", executable: false)) == "This file is not executable.")
        #expect(await problem(try fake.script("failing", "echo 'cannot \u{1B}[31mfind\u{1B}[0m node' >&2; exit 127")) == "It failed (exit code 127): cannot find node.")
        #expect(await problem(try fake.script("crashing", "kill -KILL $$"))?.contains("crashed") == true)
        #expect(await problem(try fake.script("silent", "echo hello"))?.contains("version") == true)
        #expect(await problem(try fake.script("fine", "echo 1.2.3")) == nil)
        #expect(CLIDetector.expanded("  ~/bin/claude ", home: "/Users/x") == "/Users/x/bin/claude")
        #expect(CLIDetector.expanded("~", home: "/Users/x") == "/Users/x")
        #expect(CLIDetector.expanded("/a/~b", home: "/Users/x") == "/a/~b")
    }

    @Test func theCommandGetsACleanEnvironment() {
        let shell = LoginShellEnvironment(path: ["/usr/bin", "/opt/homebrew/bin"],
                                          variables: ["HOME": "/Users/x", "ANTHROPIC_API_KEY": "k", "OPENAI_API_KEY": "o", "CLAUDE_CODE_USE_BEDROCK": "1",
                                                      "CLAUDE_CODE_SSE_PORT": "1", "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "SECRET_TOKEN": "s",
                                                      "HTTPS_PROXY": "http://p", "DYLD_INSERT_LIBRARIES": "/evil", "NODE_OPTIONS": "--require /evil", "CODEX_HOME": "/c"])
        let app = ["USER": "me", "CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "s", "CLAUDE_CODE_OAUTH_TOKEN": "of-the-parent", "ANTHROPIC_API_KEY": "of-the-parent",
                   "CODEX_SANDBOX": "seatbelt", "PATH": "/parent/bin", "AI_AGENT": "x"]
        let claude = CLIEnvironment.variables(for: .claude, executable: "/Users/x/my bin/claude", shell: shell, app: app)
        #expect(claude == ["HOME": "/Users/x", "USER": "me", "LOGNAME": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8",
                           "ANTHROPIC_API_KEY": "k", "CLAUDE_CODE_USE_BEDROCK": "1", "HTTPS_PROXY": "http://p",
                           "PATH": "/usr/bin:/opt/homebrew/bin:/Users/x/my bin", "TERM": "dumb", "NO_COLOR": "1", "DISABLE_AUTOUPDATER": "1",
                           "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"])
        let codex = CLIEnvironment.variables(for: .codex, executable: "/opt/homebrew/bin/codex", shell: shell, app: app)
        #expect(codex["OPENAI_API_KEY"] == "o")
        #expect(codex["CODEX_HOME"] == "/c")
        #expect(codex["ANTHROPIC_API_KEY"] == nil)
        #expect(codex.keys.allSatisfy { !$0.hasPrefix("CLAUDE") })
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [CLICommand] = []
    var commands: [CLICommand] { lock.withLock { list } }
    func add(_ command: CLICommand) { lock.withLock { list.append(command) } }
}
