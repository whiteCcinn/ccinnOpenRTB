@testable import CcinnOpenRTBKit
import Darwin
import Foundation
import Testing

@Suite("Assistant: the arguments of a question")
struct AssistantArgumentsTests {
    private let codexCapabilities = CLICapabilities(help: FakeCLI.codexHelp, featureList: FakeCLI.codexFeatures)

    @Test func claudeRunsWithoutToolsSettingsOrMemory() {
        let arguments = AssistantArguments.arguments(.claude, capabilities: CLICapabilities(help: FakeCLI.claudeHelp), model: nil, systemPrompt: "SYSTEM",
                                                     instructionsFile: "/x/instructions.md", workingDirectory: "/x/empty")
        #expect(arguments == ["--print", "--output-format", "stream-json", "--include-partial-messages", "--verbose", "--tools", "", "--strict-mcp-config",
                              "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence", "--safe-mode", "--no-chrome",
                              "--permission-mode", "dontAsk", "--system-prompt", "SYSTEM"])
        let chosen = AssistantArguments.arguments(.claude, capabilities: CLICapabilities(help: FakeCLI.claudeHelp), model: "opus", systemPrompt: "SYSTEM",
                                                  instructionsFile: "", workingDirectory: "")
        #expect(chosen.suffix(2) == ["--model", "opus"])
    }

    @Test func codexRunsReadOnlyWithEverythingOffThatCanBe() {
        let arguments = AssistantArguments.arguments(.codex, capabilities: codexCapabilities, model: "gpt-6", systemPrompt: "SYSTEM",
                                                     instructionsFile: #"/x "y"\z/i.md"#, workingDirectory: "/x/empty")
        #expect(arguments == [
            "exec", "--json", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules", "--sandbox", "read-only", "--color", "never",
            "--cd", "/x/empty",
            "--config", #"approval_policy="never""#, "--config", #"web_search="disabled""#, "--config", "tools.web_search=false",
            "--config", "mcp_servers={}", "--config", "notify=[]", "--config", "agents.enabled=false", "--config", "agents.max_depth=0",
            "--config", "project_doc_max_bytes=0", "--config", "skills.include_instructions=false", "--config", "skills.bundled.enabled=false",
            "--config", "include_permissions_instructions=false", "--config", "include_environment_context=false",
            "--config", "include_apps_instructions=false", "--config", "include_collaboration_mode_instructions=false",
            "--config", #"history.persistence="none""#, "--config", #"shell_environment_policy.inherit="none""#, "--config", "allow_login_shell=false",
            "--config", "analytics.enabled=false", "--config", "feedback.enabled=false", "--config", "check_for_update_on_startup=false",
            "--config", #"model_instructions_file="/x \"y\"\\z/i.md""#,
            "--disable", "hooks", "--disable", "plugins", "--disable", "shell_tool", "--disable", "unified_exec", "--model", "gpt-6", "-",
        ])
        #expect(!arguments.contains { $0.contains("SYSTEM") })
    }

    /// Whatever the installed version says it supports, no flag that gives a tool, a permission or a saved session appears.
    @Test func nothingEverEnablesATool() {
        let everything = CLICapabilities(flags: Set(AssistantArguments.required(.claude) + AssistantArguments.required(.codex)
                                             + ["--allowedTools", "--dangerously-skip-permissions", "--mcp-config", "--add-dir", "--no-chrome", "--permission-mode"]),
                                         features: Set(AssistantArguments.codexFeaturesOff + ["fast_mode", "web"]))
        for provider in AssistantProvider.allCases {
            let arguments = AssistantArguments.arguments(provider, capabilities: everything, model: "--tools default", systemPrompt: "s", instructionsFile: "/i",
                                                         workingDirectory: "/w")
            for flag in ["--allowedTools", "--allowed-tools", "--dangerously-skip-permissions", "--allow-dangerously-skip-permissions", "--mcp-config", "--add-dir",
                         "--plugin-dir", "--enable", "--dangerously-bypass-approvals-and-sandbox", "--approve-for-me", "--resume", "--continue", "--trust", "--chrome",
                         "--settings", "--model"] {
                #expect(!arguments.contains(flag), "\(provider) \(flag)")
            }
            #expect(!arguments.contains("danger-full-access"))
            #expect(!arguments.contains("workspace-write"))
        }
        let claude = AssistantArguments.arguments(.claude, capabilities: everything, model: nil, systemPrompt: "s", instructionsFile: "", workingDirectory: "")
        #expect(claude.firstIndex(of: "--tools").map { claude[$0 + 1] } == "")
    }

    @Test func aModelIsAModelsNameOnly() {
        #expect(AssistantArguments.sanitized(" claude-opus-5-5[1m] ") == "claude-opus-5-5[1m]")
        for bad in ["", "  ", "-c", "--tools", "a b", "a;b", "a\nb", "ö", String(repeating: "a", count: 101)] {
            #expect(AssistantArguments.sanitized(bad) == nil, "\(bad)")
        }
    }

    @Test func aCommandTooOldForItIsNotRun() {
        let old = CLICapabilities(help: "  -p, --print   --output-format  --model --verbose")
        #expect(AssistantArguments.missing(.claude, in: old).contains("--tools"))
        #expect(AssistantArguments.missing(.claude, in: old).contains("--safe-mode"))
        #expect(AssistantArguments.missing(.claude, in: CLICapabilities(help: FakeCLI.claudeHelp)).isEmpty)
        #expect(AssistantArguments.missing(.codex, in: codexCapabilities).isEmpty)
        // Without the feature to turn off, its shell cannot be known to be off.
        #expect(AssistantArguments.missing(.codex, in: CLICapabilities(help: FakeCLI.codexHelp)) == ["the feature shell_tool", "the feature unified_exec"])
        // A feature that was removed is not one that can be turned off.
        #expect(!CLICapabilities(help: "", featureList: "shell_tool  removed  false").features.contains("shell_tool"))
    }
}

@Suite("Assistant: asking through a command", .serialized)
struct AssistantRunnerTests {
    let fake: FakeCLI

    init() throws { fake = try FakeCLI() }

    private func runner(limits: CLILimits = CLILimits(time: .seconds(60), grace: .milliseconds(200), drain: .milliseconds(500))) -> CLIAssistantRunner {
        CLIAssistantRunner(shell: { LoginShellEnvironment(path: ["/usr/bin", "/bin"]) }, workspaceRoot: fake.workspaces, appEnvironment: [:], limits: limits)
    }

    private func ask(_ path: String, provider: AssistantProvider = .claude, prompt: String = "PROMPT-TEXT", time: Duration = .seconds(60),
                     limits: CLILimits = CLILimits(time: .seconds(60), grace: .milliseconds(200), drain: .milliseconds(500)),
                     permit: @escaping @Sendable () async -> Bool = { true }) async -> [AssistantEvent] {
        await runner(limits: limits).run(AssistantRunRequest(provider: provider, executable: path, timeLimit: time, systemPrompt: "SYSTEM", prompt: prompt, permit: permit)).collect()
    }

    private func lines(_ lines: [String]) -> String { "cat <<'OUT'\n" + lines.joined(separator: "\n") + "\nOUT\n" }

    @Test func anAnswerStreamsWithItsModelAndCost() async throws {
        let path = try fake.claude(lines([ClaudeLines.start, ClaudeLines.delta("Hello "), ClaudeLines.delta("world"), ClaudeLines.result]))
        let events = await ask(path)
        #expect(events == [.model("claude-x"), .text("Hello "), .text("world"), .usage(AssistantUsage(inputTokens: 15, outputTokens: 3, costUSD: 0.012)), .finished])
    }

    @Test func thePromptIsOnStandardInputAndNowhereElse() async throws {
        let path = try fake.claude("""
        printf '%s\\n' "$@" > "$here/arguments"; env > "$here/environment"; cat > "$here/input"; pwd > "$here/directory"; ls -A > "$here/listing"
        """ + "\n" + lines([ClaudeLines.start, ClaudeLines.result]))
        let events = await ask(path, prompt: "PROMPT-TEXT 你好\nsecond line")
        #expect(events.last == .finished)
        #expect(fake.read("input") == "PROMPT-TEXT 你好\nsecond line")
        let arguments = try #require(fake.read("arguments")), environment = try #require(fake.read("environment"))
        #expect(!arguments.contains("PROMPT-TEXT"))
        #expect(!environment.contains("PROMPT-TEXT"))
        #expect(arguments.contains("--tools\n\n--strict-mcp-config"))
        #expect(fake.read("listing") == "")
        let directory = try #require(fake.read("directory")).trimmingCharacters(in: .newlines)
        #expect(directory.hasPrefix(fake.workspaces.path) || directory.hasPrefix("/private" + fake.workspaces.path))
        #expect(!FileManager.default.fileExists(atPath: directory))
    }

    @Test func codexAnswersInOnePieceAndReadsItsInstructionsFromAFile() async throws {
        let path = try fake.codex("""
        for last; do case "$last" in model_instructions_file=*) eval "$last"; cat "$model_instructions_file" > "$here/instructions";; esac; done
        cat > "$here/input"
        """ + "\n" + lines([#"{"type":"thread.started","thread_id":"t"}"#, #"{"type":"item.completed","item":{"id":"item_0","type":"error","message":"Code Mode is unavailable"}}"#,
                            #"{"type":"turn.started"}"#, #"{"type":"item.completed","item":{"id":"item_1","type":"agent_message","text":"Hello world"}}"#,
                            #"{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":2,"output_tokens":3}}"#]))
        let events = await ask(path, provider: .codex)
        #expect(events == [.status("Thinking…"), .text("Hello world"), .usage(AssistantUsage(inputTokens: 10, outputTokens: 3)), .finished])
        #expect(fake.read("input") == "PROMPT-TEXT")
        #expect(fake.read("instructions") == "SYSTEM")
    }

    @Test func aToolAttemptEndsTheRunAtOnce() async throws {
        let attempts: [(AssistantProvider, String, String)] = [
            (.claude, #"{"type":"system","subtype":"init","tools":["Bash"],"mcp_servers":[],"model":"m"}"#, "Bash"),
            (.claude, #"{"type":"system","subtype":"init","tools":[],"mcp_servers":[{"name":"files"}],"model":"m"}"#, "the MCP server files"),
            (.claude, #"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","name":"Read"}}}"#, "Read"),
            (.claude, #"{"type":"assistant","message":{"id":"m","content":[{"type":"server_tool_use","name":"web_search"}]}}"#, "web_search"),
            (.codex, #"{"type":"item.started","item":{"id":"i","type":"command_execution","command":"ls"}}"#, "command execution"),
            (.codex, #"{"type":"item.completed","item":{"id":"i","type":"web_search"}}"#, "web search"),
            (.codex, #"{"type":"item.started","item":{"id":"i","type":"something_new"}}"#, "something new"),
        ]
        for (provider, line, tool) in attempts {
            let body = "echo $$ > \"$here/leader\"\n" + lines([line]) + "sleep 600"
            let path = provider == .claude ? try fake.claude(body) : try fake.codex(body)
            let events = await ask(path, provider: provider)
            #expect(events.failure == .triedTool(tool))
            let leader = try #require(fake.read("leader").flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
            #expect(await settles { !processExists(leader) })
        }
    }

    @Test func offlineStartsNoProcess() async throws {
        let path = try fake.script("claude", "touch '\(fake.path("started").replacingOccurrences(of: "'", with: "'\\''"))'")
        let events = await ask(path, permit: { false })
        #expect(events == [.failed(.offline)])
        #expect(!FileManager.default.fileExists(atPath: fake.path("started")))
    }

    /// Offline chosen while the command is asked what it supports: the question is not asked.
    @Test func offlineChosenMeanwhileStartsNoQuestion() async throws {
        let path = try fake.claude("touch \"$here/asked\"")
        let allowed = Counter()
        let events = await ask(path) {
            allowed.add()
            return allowed.count < 3
        }
        #expect(events == [.failed(.offline)])
        #expect(!FileManager.default.fileExists(atPath: fake.path("asked")))
    }

    @Test func anOldCommandIsNotAskedAnything() async throws {
        let path = try fake.claude("touch \"$here/asked\"", help: "--print --output-format --model")
        let events = await ask(path)
        guard case .tooOld(_, let missing)? = events.failure else { Issue.record("asked: \(events)"); return }
        #expect(missing.contains("--tools"))
        #expect(!FileManager.default.fileExists(atPath: fake.path("asked")))
    }

    @Test func whatGoesWrongIsSaidInPlainWords() async throws {
        func failure(_ body: String) async throws -> AssistantFailure? { await ask(try fake.claude(body)).failure }
        guard case .notSignedIn = try await failure("echo 'Invalid API key · Please run /login'; exit 1") else { Issue.record("sign-in"); return }
        guard case .unknownFlag = try await failure("echo \"error: unknown option '--safe-mode'\" >&2; exit 1") else { Issue.record("flag"); return }
        guard case .rateLimited = try await failure(lines([ClaudeLines.start, #"{"type":"result","subtype":"success","is_error":true,"result":"You've hit your limit · resets 3pm"}"#])) else { Issue.record("limit"); return }
        guard case .noNetwork = try await failure("echo 'API Error: Connection error. getaddrinfo ENOTFOUND' ; exit 1") else { Issue.record("network"); return }
        #expect(try await failure("exit 0") == .noAnswer)
        #expect(try await failure("kill -SEGV $$") == .crashed(signal: SIGSEGV))
        #expect(try await failure("echo 'it broke' >&2; exit 3") == .other("The command ended with exit code 3: it broke"))
        #expect(await ask(fake.path("nothing")).failure == .notRunnable("there is no such command at \(fake.path("nothing"))"))
        // Codex repeats an error while it tries again; the last one counts.
        let codex = try fake.codex(lines([#"{"type":"error","message":"Reconnecting... 1/5"}"#, #"{"type":"turn.failed","error":{"message":"unexpected status 401 Unauthorized"}}"#]) + "exit 1")
        guard case .notSignedIn = await ask(codex, provider: .codex).failure else { Issue.record("codex sign-in"); return }
    }

    @Test func aHungCommandEndsAtTheTimeLimitWithWhatItSaid() async throws {
        let path = try fake.claude(lines([ClaudeLines.start, ClaudeLines.delta("half")]) + "trap '' TERM; sleep 600")
        // Long enough for a starved runner to start a shell.
        let events = await ask(path, time: .seconds(6))
        #expect(events.text == "half")
        #expect(events.failure == .timedOut(seconds: 6))
    }

    @Test func aCommandThatStaysAfterItsLastWordDoesNotHoldTheAnswer() async throws {
        let path = try fake.claude("echo $$ > \"$here/leader\"\n" + lines([ClaudeLines.start, ClaudeLines.delta("all"), ClaudeLines.result]) + "sleep 600")
        let events = await ask(path)
        #expect(events.last == .finished)
        let leader = try #require(fake.read("leader").flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        #expect(await settles { !processExists(leader) })
    }

    @Test func tooMuchOutputEndsIt() async throws {
        let path = try fake.claude(lines([ClaudeLines.start]) + "head -c 52428800 /dev/zero; sleep 600")
        #expect(await ask(path, limits: CLILimits(time: .seconds(60), outputBytes: 1 << 20, grace: .milliseconds(200), drain: .milliseconds(500))).failure == .tooMuchOutput)
        // Many small lines: the answer is cut, not the app.
        let chatty = try fake.claude(lines([ClaudeLines.start]) + "i=0; while [ $i -lt 1500 ]; do cat <<'OUT'\n" + ClaudeLines.delta(String(repeating: "x", count: 1_000)) + "\nOUT\ni=$((i+1)); done\n" + lines([ClaudeLines.result]))
        let events = await ask(chatty)
        #expect(events.text.utf8.count < AssistantStreamParser.maxAnswerBytes + 200)
        #expect(events.last == .finished)
    }

    @Test func endingTheStreamEndsTheCommand() async throws {
        let path = try fake.claude("echo $$ > \"$here/leader\"\n" + lines([ClaudeLines.start, ClaudeLines.delta("go")]) + "sleep 600")
        let stream = runner().run(AssistantRunRequest(provider: .claude, executable: path, systemPrompt: "S", prompt: "P", permit: { true }))
        let reading = Task { for await event in stream { if case .text = event { break } } }
        await reading.value
        let fake = fake
        let leader = try #require(fake.read("leader").flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        let cancelled = Task { for await _ in stream {} }
        cancelled.cancel()
        _ = await cancelled.value
        #expect(await settles { !processExists(leader) })
        #expect(await settles { (try? FileManager.default.contentsOfDirectory(atPath: fake.workspaces.path))?.isEmpty ?? true })
    }
}

@Suite("Assistant: reading a command's output")
struct AssistantStreamTests {
    @Test func linesAreWholeWhateverPiecesTheyComeIn() {
        let text = "{\"a\":\"你好 🦊\"}\r\n\n{\"b\":1}\nlast"
        let bytes = Array(text.utf8)
        for size in 1...bytes.count {
            var splitter = CLILineSplitter()
            var lines: [Data] = []
            for start in stride(from: 0, to: bytes.count, by: size) { lines += splitter.append(Data(bytes[start..<min(start + size, bytes.count)])) }
            lines += splitter.finish()
            #expect(lines.map { String(decoding: $0, as: UTF8.self) } == ["{\"a\":\"你好 🦊\"}", "{\"b\":1}", "last"])
        }
    }

    @Test func aLineTooLongIsDroppedAndTheNextIsRead() {
        var splitter = CLILineSplitter(maxBytes: 10)
        var lines = splitter.append(Data("0123456789ABCDEF".utf8))
        lines += splitter.append(Data("more\nshort\n".utf8))
        #expect(lines == [Data("short".utf8)])
        #expect(splitter.droppedLines == 1)
    }

    @Test func invalidTextAndUnknownLinesAreNoError() {
        var parser = AssistantStreamParser(.claude)
        #expect(parser.consume(Data([0xFF, 0xFE, 0x00])).isEmpty)
        #expect(parser.consume(Data("not json".utf8)).isEmpty)
        #expect(parser.consume(Data("[1,2]".utf8)).isEmpty)
        #expect(parser.consume(Data(#"{"type":"something_new","x":{"y":[]}}"#.utf8)).isEmpty)
        #expect(parser.consume(Data(String(repeating: "[", count: 100_000).utf8)).isEmpty)
        // Half a surrogate pair: read or not, it is no crash.
        _ = parser.consume(Data(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"a\ud800b"}}}"#.utf8))
    }

    @Test func aVersionThatDoesNotStreamSaysItsMessagesWhole() {
        var parser = AssistantStreamParser(.claude)
        var events = parser.consume(Data(#"{"type":"assistant","message":{"id":"m1","content":[{"type":"thinking","thinking":"hm"},{"type":"text","text":"One"}]}}"#.utf8))
        events += parser.consume(Data(#"{"type":"assistant","message":{"id":"m2","content":[{"type":"text","text":"Two"}]}}"#.utf8))
        events += parser.consume(Data(#"{"type":"result","subtype":"success","is_error":false,"result":"Two"}"#.utf8))
        #expect(events.text == "One\n\nTwo")
        #expect(events.last == .finished)
        // What was streamed is not said again by the whole message.
        var streaming = AssistantStreamParser(.claude)
        events = streaming.consume(Data(#"{"type":"stream_event","event":{"type":"message_start","message":{"id":"m1"}}}"#.utf8))
        events += streaming.consume(Data(ClaudeLines.delta("One").utf8))
        events += streaming.consume(Data(#"{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"One"}]}}"#.utf8))
        #expect(events.text == "One")
    }

    @Test func codexMessagesThatGrowAreReadOnce() {
        var parser = AssistantStreamParser(.codex)
        var events = parser.consume(Data(#"{"type":"item.started","item":{"id":"i","type":"agent_message","text":""}}"#.utf8))
        events += parser.consume(Data(#"{"type":"item.updated","item":{"id":"i","type":"agent_message","text":"Hel"}}"#.utf8))
        events += parser.consume(Data(#"{"type":"item.completed","item":{"id":"i","type":"agent_message","text":"Hello"}}"#.utf8))
        #expect(events.text == "Hello")
    }
}
