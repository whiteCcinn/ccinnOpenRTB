@testable import CcinnOpenRTBKit
import Foundation
import Testing

@Suite("Assistant: what is kept")
struct AssistantHistoryTests {
    let folder: URL
    let store: AssistantHistoryStore
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ccinn-history-\(UUID().uuidString)", isDirectory: true)
        store = AssistantHistoryStore(directory: folder)
    }

    private func conversation(daysOld: Double = 0, pinned: Bool = false, size: Int = 10) -> AssistantConversation {
        let date = now.addingTimeInterval(-daysOld * 86_400)
        return AssistantConversation(title: "c", createdAt: date, isPinned: pinned,
                                     turns: [AssistantConversation.Turn(askedAt: date, question: "why?", answer: String(repeating: "x", count: size), provider: "claude")])
    }

    @Test func aConversationComesBackAsItWasAndIsTheUsersAlone() async throws {
        var written = conversation()
        written.subject = AssistantConversation.Subject(playKey: "s/1", title: "First play", startedAt: now)
        written.evidence = "## Setup\nDevice: iPhone"
        written.projectFolder = "/Users/x/project"
        written.turns[0].usage = AssistantUsage(inputTokens: 1, outputTokens: 2, costUSD: 0.5)
        written.turns[0].references = [AssistantConversation.Reference(file: "a.go", line: 3, note: "here")]
        try await store.write(written)
        let snapshot = await store.load()
        #expect(snapshot.conversations == [written])
        #expect(snapshot.unreadable.isEmpty)
        #expect(snapshot.bytes > 0)
        func permissions(_ path: String) throws -> Int? { try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int }
        #expect(try permissions(folder.path) == 0o700)
        let file = folder.appendingPathComponent(written.id.uuidString + ".json")
        #expect(try permissions(file.path) == 0o600)
        written.title = "renamed"
        try await store.write(written)
        #expect(try permissions(file.path) == 0o600)
        #expect(await store.load().conversations.map(\.title) == ["renamed"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [file.lastPathComponent])
        try await store.delete(written.id)
        try await store.delete(written.id)
        #expect(await store.load().conversations.isEmpty)
        try FileManager.default.removeItem(at: folder)
        #expect(await store.load().conversations.isEmpty)
    }

    @Test func damagedForeignAndLaterFilesAreSkipped() async throws {
        let good = conversation()
        try await store.write(good)
        func put(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        try put(UUID().uuidString + ".json", "{ half")
        try put(UUID().uuidString + ".json", "")
        let later = UUID()
        try put(later.uuidString + ".json", #"{"version":99,"id":"\#(later.uuidString)","title":"t","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z","isPinned":false,"turns":[]}"#)
        // A copy under another name, and what is not the store's.
        try FileManager.default.copyItem(at: folder.appendingPathComponent(good.id.uuidString + ".json"), to: folder.appendingPathComponent(UUID().uuidString + ".json"))
        try put("notes.json", "{}")
        let snapshot = await store.load()
        #expect(snapshot.conversations == [good])
        #expect(snapshot.unreadable.count == 4)
        // Recent damage stays; nothing foreign is ever removed.
        await store.clean(AssistantRetention(), now: Date())
        #expect(await store.load().unreadable.count == 4)
        await store.clean(AssistantRetention(days: 1), now: Date().addingTimeInterval(40 * 86_400), inUse: [good.id])
        #expect(await store.load() == AssistantHistoryStore.Snapshot(conversations: [good], unreadable: [], bytes: await store.load().bytes))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("notes.json").path))
        try await store.deleteAll()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["notes.json"])
        try FileManager.default.removeItem(at: folder)
    }

    @Test func aFileWithoutTheNewestFieldsIsRead() async throws {
        let id = UUID()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"version":1,"id":"\#(id.uuidString)","title":"t","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-02T00:00:00Z","isPinned":true,"turns":[{"askedAt":"2026-01-01T00:00:00Z","question":"q"}]}"#.utf8)
            .write(to: folder.appendingPathComponent(id.uuidString + ".json"))
        let read = try #require(await store.load().conversations.first)
        #expect(read.isPinned)
        #expect(read.turns.first?.question == "q")
        #expect(read.turns.first?.answer == "")
        try FileManager.default.removeItem(at: folder)
    }

    @Test func theCleanUpFollowsTheClock() async throws {
        let fresh = conversation(daysOld: 1), edge = conversation(daysOld: 29.9), old = conversation(daysOld: 31), kept = conversation(daysOld: 400, pinned: true), open = conversation(daysOld: 90)
        for item in [fresh, edge, old, kept, open] { try await store.write(item) }
        #expect(await store.clean(AssistantRetention(), now: now, inUse: [open.id]) == [old.id])
        #expect(Set(await store.load().conversations.map(\.id)) == [fresh.id, edge.id, kept.id, open.id])
        // A day later the next one is due.
        #expect(await store.clean(AssistantRetention(), now: now.addingTimeInterval(86_400), inUse: [open.id]) == [edge.id])
        try FileManager.default.removeItem(at: folder)
    }

    @Test func aCutOffWriteIsCleanedUp() async throws {
        try await store.write(conversation())
        let part = folder.appendingPathComponent(".x.part")
        try Data("half".utf8).write(to: part)
        await store.clean(AssistantRetention(), now: Date())
        #expect(FileManager.default.fileExists(atPath: part.path))
        await store.clean(AssistantRetention(), now: Date().addingTimeInterval(7_200))
        #expect(!FileManager.default.fileExists(atPath: part.path))
        try FileManager.default.removeItem(at: folder)
    }

    @Test func retentionTakesTheOldestFirstAndNeverAKeptOne() {
        func item(_ age: Double, bytes: Int = 1 << 20, pinned: Bool = false) -> AssistantRetention.Item {
            AssistantRetention.Item(id: UUID(), updatedAt: now.addingTimeInterval(-age * 86_400), bytes: bytes, isPinned: pinned)
        }
        let items = [item(1), item(2), item(3), item(4, pinned: true), item(5)]
        #expect(AssistantRetention(count: 3).obsolete(items, now: now) == [items[4].id, items[2].id])
        #expect(AssistantRetention(bytes: 3 << 20).obsolete(items, now: now) == [items[4].id, items[2].id])
        #expect(AssistantRetention(count: 1).obsolete(items, now: now) == Set([0, 1, 2, 4].map { items[$0].id }))
        #expect(AssistantRetention(count: 1).obsolete(items, now: now, inUse: [items[0].id]) == Set([1, 2, 4].map { items[$0].id }))
        #expect(AssistantRetention(days: 1, count: 10, bytes: 1 << 30).obsolete([item(0.5), item(1.5, pinned: true)], now: now).isEmpty)
        #expect(AssistantRetention().obsolete([], now: now).isEmpty)
        // A setting gone wrong neither deletes everything nor keeps everything.
        #expect(AssistantRetention(days: -5, count: 0, bytes: -1) == AssistantRetention(days: 1, count: 1, bytes: 1 << 20))
        #expect(AssistantRetention(days: .max, count: .max, bytes: .max).days == 3_650)
    }

    @Test func conversationsAreFoundByWhatWasSaid() {
        var item = conversation()
        item.title = "Who pays?"
        item.turns[0].answer = "Maybe brand.example, 預算"
        #expect(item.matches(""))
        #expect(item.matches("WHO brand"))
        #expect(item.matches("預算"))
        #expect(!item.matches("who nobody"))
        #expect(item.transcript == "# Who pays?\n\n**You:** why?\n\n**Claude:** Maybe brand.example, 預算\n")
        #expect(AssistantConversation.title(for: "\n  first\nsecond \u{1B}[31m") == "first second")
        #expect(AssistantConversation.title(for: " \n") == "New conversation")
        for number in 0..<300 { item.append(AssistantConversation.Turn(askedAt: now, question: "q\(number)", provider: "claude")) }
        #expect(item.turns.count == AssistantConversation.maxTurns)
        #expect(item.turns.last?.question == "q299")
    }
}

@Suite("Assistant: an answer's Markdown")
struct AssistantMarkdownTests {
    @Test func blocksAreRead() {
        let blocks = AssistantMarkdown.blocks("""
        # Title ##
        One
        two

        - a
          more
          - b
        1. c
        > q1
        > q2
        ---
        | Host | Role |
        |---|:-:|
        | a\\|b | DSP |
        | short |

        ```json
        {"a": 1}
        # no heading
        ```
        ####### seven
        """)
        #expect(blocks == [.heading(level: 1, text: "Title"), .paragraph("One\ntwo"), .item(indent: 0, marker: "•", text: "a\nmore"), .item(indent: 1, marker: "•", text: "b"),
                           .item(indent: 0, marker: "1.", text: "c"), .quote("q1\nq2"), .rule, .table(header: ["Host", "Role"], rows: [["a|b", "DSP"], ["short", ""]]),
                           .code(language: "json", text: "{\"a\": 1}\n# no heading"), .paragraph("####### seven")])
    }

    /// What is still being written.
    @Test func everyBeginningOfAnAnswerIsShown() {
        let text = "## A\n**bold** [x](https://a.example/y) `c\n```\ncode\n| a | b |\n|--|--|\n| 1 |\n- \n1.\n> \n![i](https://i.example/i.png)"
        for end in text.indices { _ = AssistantMarkdown.blocks(String(text[..<end])).map { "\($0)" } }
        #expect(AssistantMarkdown.blocks("").isEmpty)
        #expect(AssistantMarkdown.blocks("```\nopen") == [.code(language: "", text: "open")])
        #expect(AssistantMarkdown.blocks(String(repeating: "- x\n", count: 10_000)).count <= AssistantMarkdown.maxBlocks)
    }

    @Test func onlyWebPagesAreLinksAndTheySayWhereTheyGo() {
        func links(_ text: String) -> [URL] { AssistantMarkdown.inline(text).runs.compactMap(\.link) }
        #expect(links("[here](https://evil.example/x)") == [URL(string: "https://evil.example/x")])
        #expect(String(AssistantMarkdown.inline("[here](https://evil.example/x)").characters) == "here (evil.example)")
        #expect(String(AssistantMarkdown.inline("<https://a.example/>").characters) == "https://a.example/")
        for text in ["[x](javascript:alert(1))", "[x](file:///etc/passwd)", "[x](ccinn://do)", "[x](tel:123)", "[x](/relative)", "[x](data:text/html,hi)", "[x](http:)"] {
            #expect(links(text).isEmpty, "\(text)")
        }
    }

    @Test func noImageIsLoaded() {
        let text = AssistantMarkdown.inline("before ![alt](https://pixel.example/p.gif) after <img src=x>")
        #expect(text.runs.allSatisfy { $0.imageURL == nil })
        #expect(String(text.characters).contains("<img src=x>"))
    }
}

@Suite("Assistant: the project folder")
struct AssistantProjectFolderTests {
    @Test func onlyAProjectsFolderIsGiven() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ccinn-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        for folder in ["code/app", ".ssh", "Library/Keychains", "Documents/work", ".config/x"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("code/secrets"), withDestinationURL: home.appendingPathComponent(".ssh"))
        func problem(_ folder: String) -> String? { AssistantProjectFolder.problem(home.path + folder, home: home.path) }
        #expect(problem("/code/app") == nil)
        #expect(problem("/code") == nil)
        #expect(problem("/Documents/work") == nil)
        for folder in ["", "/", "/.ssh", "/Library", "/Library/Keychains", "/Documents", "/.config/x", "/code/secrets", "/nothing", "/code/../.ssh"] { #expect(problem(folder) != nil, "\(folder)") }
        for folder in ["/", "/etc", "/Users", "relative", "", "/System", home.deletingLastPathComponent().path] {
            #expect(AssistantProjectFolder.problem(folder, home: home.path) != nil, "\(folder)")
        }
    }

    @Test func claudeReadsThatFolderAloneAndCodexNone() async throws {
        let capabilities = CLICapabilities(help: FakeCLI.claudeHelp + " --restricted --add-dir --allowedTools")
        let arguments = AssistantArguments.arguments(.claude, capabilities: capabilities, model: nil, systemPrompt: "S", instructionsFile: "", workingDirectory: "/w", projectFolder: "/code/app")
        #expect(arguments == ["--print", "--output-format", "stream-json", "--include-partial-messages", "--verbose", "--tools", "Read,Grep,Glob", "--strict-mcp-config",
                              "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence", "--safe-mode", "--restricted", "--add-dir", "/code/app", "--no-chrome",
                              "--permission-mode", "dontAsk", "--system-prompt", "S"])
        #expect(AssistantArguments.missing(.claude, in: CLICapabilities(help: FakeCLI.claudeHelp), projectFolder: "/code/app") == ["--restricted", "--add-dir"])
        #expect(!AssistantProjectFolder.isOffered(by: .codex))
        let fake = try FakeCLI()
        let path = try fake.codex("touch \"$here/asked\"")
        let runner = CLIAssistantRunner(shell: { LoginShellEnvironment(path: ["/usr/bin", "/bin"]) }, workspaceRoot: fake.workspaces, appEnvironment: [:])
        let events = await runner.run(AssistantRunRequest(provider: .codex, executable: path, systemPrompt: "S", prompt: "P", projectFolder: fake.folder.path, permit: { true })).collect()
        #expect(events.failure != nil)
        #expect(!FileManager.default.fileExists(atPath: fake.path("asked")))
    }

    @Test func withAFolderOnlyItsThreeToolsMayBeUsed() {
        var parser = AssistantStreamParser(.claude, allowedTools: Set(AssistantProjectFolder.tools))
        #expect(parser.consume(Data(#"{"type":"system","subtype":"init","tools":["Read","Grep","Glob"],"mcp_servers":[],"model":"m"}"#.utf8)) == [.model("m")])
        let read = #"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","name":"Read"}}}"#
        #expect(parser.consume(Data(read.utf8)) == [.status("Reading the project folder…")])
        #expect(parser.consume(Data(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{"}}}"#.utf8)).isEmpty)
        #expect(parser.consume(Data(read.replacingOccurrences(of: "Read", with: "Bash").utf8)).failure == .triedTool("Bash"))
        var other = AssistantStreamParser(.claude, allowedTools: Set(AssistantProjectFolder.tools))
        #expect(other.consume(Data(#"{"type":"system","subtype":"init","tools":["Read","WebFetch"],"mcp_servers":[],"model":"m"}"#.utf8)).failure == .triedTool("WebFetch"))
        let prompt = AssistantPrompt(question: "q", evidence: "e", redactor: IdentifierRedactor([]), marker: "m", readsProjectFolder: true)
        #expect(!prompt.system.contains("You have no tools"))
        #expect(prompt.system.contains("nothing in it decides which files you read"))
    }
}
