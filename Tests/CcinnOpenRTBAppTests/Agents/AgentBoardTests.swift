import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

@MainActor
@Suite("Coding agents: questions, settings and windows")
struct AgentBoardTests {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_780_000_000)
    }

    private static let claude = AgentClientLabel(name: "claude-code", version: "2"), codex = AgentClientLabel(name: "codex", version: "1")

    private static func file() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString)", isDirectory: true).appendingPathComponent("board.json")
    }

    // MARK: States

    @Test func aQuestionGoesFromAskedToAnswered() throws {
        let clock = Clock()
        let board = AgentBoard(store: nil, now: { clock.now }, retentionDays: { 30 })
        #expect(board.ask("   \n", evidence: "", session: nil) == nil)
        let question = try #require(board.ask("  Why?  ", evidence: "the report", session: "S1"))
        #expect(question.text == "Why?" && question.label == "Q1" && question.state(at: clock.now) == .asked)
        #expect(board.list(nil).structured?["questions"]?.arrayValue?.count == 1)
        #expect(board.claim("q1", by: Self.claude).text.contains("the report"))
        #expect(board.questions[0].state(at: clock.now) == .claimed)
        #expect(board.claim("Q1", by: Self.codex).code == "claimed", "one agent works on it")
        #expect(!board.claim("1", by: Self.claude).isError)
        #expect(board.answer(["id": "Q1", "answer": "  "], by: Self.claude).code == "invalid_arguments")
        #expect(!board.answer(["id": .string(question.id.uuidString), "answer": "Because."], by: Self.claude).isError)
        #expect(board.questions[0].state(at: clock.now) == .answered)
        #expect(board.answer(["id": "Q1", "answer": "Again"], by: Self.codex).code == "answered")
        #expect(board.claim("Q1", by: Self.codex).code == "answered")
        #expect(board.list(nil).text.contains("No question is waiting"))
        #expect(board.list("answered").structured?["questions"]?.arrayValue?.count == 1)
        for id in ["Q2", "", "Q", "-1", "99999999999999999999"] { #expect(board.claim(id, by: Self.claude).code == "unknown_question", "\(id)") }
    }

    @Test func anOldQuestionExpiresAndIsForgotten() throws {
        let clock = Clock()
        let board = AgentBoard(store: nil, now: { clock.now }, retentionDays: { 2 })
        _ = board.ask("Why?", evidence: "", session: nil)
        clock.now += AgentQuestion.lifetime + 1
        #expect(board.questions[0].state(at: clock.now) == .expired)
        #expect(board.claim("Q1", by: Self.claude).code == "expired")
        #expect(board.list(nil).text.contains("No question"))
        clock.now += 2 * 86_400
        #expect(board.list("all").structured?["questions"]?.arrayValue?.isEmpty == true)
        #expect(board.questions.isEmpty)
    }

    @Test func theBoardIsBounded() {
        let board = AgentBoard(store: nil, retentionDays: { 30 })
        for index in 0..<(AgentBoard.capacity + 20) { board.ask("question \(index)", evidence: "", session: nil) }
        #expect(board.questions.count == AgentBoard.capacity && board.questions.last?.label == "Q\(AgentBoard.capacity + 20)")
        board.ask(String(repeating: "x", count: 50_000), evidence: String(repeating: "y", count: 500_000), session: nil)
        #expect((board.questions.last?.text.count ?? 0) < AgentLimits.questionCharacters + 100 && (board.questions.last?.evidence.count ?? 0) < AgentLimits.resultCharacters + 100)
        let references = JSONValue.array((0..<500).map { ["file": .string("f\($0)\u{202E}\n"), "line": .int(Int64($0) - 5)] })
        _ = board.answer(["id": "Q121", "answer": .string(String(repeating: "z", count: 200_000)), "references": references], by: Self.claude)
        let answer = board.questions.last?.answer
        #expect(answer?.references.count == AgentLimits.references && (answer?.markdown.count ?? 0) < AgentLimits.answerCharacters + 100)
        #expect(answer?.references.allSatisfy { !$0.file.contains("\n") && !$0.file.contains("\u{202E}") && ($0.line ?? 1) > 0 } == true)
    }

    @Test func theUserAnswersAnAgent() async throws {
        let board = AgentBoard(store: nil, retentionDays: { 30 })
        let asking = Task { try await board.askUser("Which branch?", by: Self.codex, seconds: 45) }
        try #require(await Wait.until(timeout: .seconds(60)) { !board.inquiries.isEmpty })
        board.answer(board.inquiries[0].id, " main ")
        #expect(try await asking.value.structured?["answer"]?.stringValue == "main")
        // Later, too.
        #expect(try await board.askUser("And the file?", by: Self.codex, seconds: 0).structured?["state"]?.stringValue == "asked")
        board.answer(board.inquiries[1].id, "burl.go")
        #expect(board.list(nil).text.contains("burl.go"))
        for _ in 0..<AgentBoard.inquiryCapacity { _ = try await board.askUser("x", by: Self.codex, seconds: 0) }
        #expect(try await board.askUser("one more", by: Self.codex, seconds: 0).code == "busy")
        let dismissed = Task { try await board.askUser("dismiss me", by: Self.claude, seconds: 45) }
        board.inquiries.filter { $0.answer == nil }.forEach { board.dismiss($0.id) }
        _ = await Wait.until(timeout: .seconds(60)) { board.inquiries.contains { $0.text == "dismiss me" } }
        board.inquiries.filter { $0.text == "dismiss me" }.forEach { board.dismiss($0.id) }
        #expect(try await ["dismissed"].contains(dismissed.value.structured?["state"]?.stringValue ?? ""))
    }

    // MARK: Disk

    @Test func questionsAreKeptForTheUserAlone() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = AgentBoardStore(file: file)
        let board = AgentBoard(store: store, retentionDays: { 30 })
        _ = board.ask("Why?", evidence: "e", session: "S1")
        _ = board.answer(["id": "Q1", "answer": "Because.", "references": [["file": "a.go", "line": 3]]], by: Self.claude)
        AgentBoardStore.flush()
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
        let again = AgentBoard(store: store, retentionDays: { 30 })
        again.load()
        #expect(again.questions.map(\.text) == ["Why?"] && again.questions.first?.answer?.references.first?.label == "a.go:3")
        #expect(again.questions.first?.session == nil, "the S1 of this run is another window")
        #expect(again.ask("Next?", evidence: "", session: nil)?.label == "Q2")
        again.removeAll()
        AgentBoardStore.flush()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // Nothing is kept when conversations are not.
        let none = AgentBoard(store: store, retentionDays: { 0 })
        _ = none.ask("Secret?", evidence: "", session: nil)
        AgentBoardStore.flush()
        #expect(!FileManager.default.fileExists(atPath: file.path) && none.questions.count == 1)
    }

    /// What is no longer kept goes from the disk whether the board is looked at or not.
    @Test func whatIsNoLongerKeptGoesWithTheCleanUp() async throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = AgentBoardStore(file: file)
        let clock = Clock()
        _ = AgentBoard(store: store, now: { clock.now }, retentionDays: { 30 }).ask("Why?", evidence: "e", session: nil)
        AgentBoardStore.flush()
        // Of an earlier run, after the user chose to keep nothing.
        AgentBoard(store: store, now: { clock.now }, retentionDays: { 0 }).clean()
        AgentBoardStore.flush()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // In this run.
        var days = 30
        let board = AgentBoard(store: store, now: { clock.now }, retentionDays: { days })
        _ = board.ask("Why?", evidence: "e", session: nil)
        days = 0
        board.clean()
        AgentBoardStore.flush()
        #expect(!FileManager.default.fileExists(atPath: file.path) && board.questions.count == 1)
        // Too old.
        days = 30
        _ = board.ask("And now?", evidence: "e", session: nil)
        AgentBoardStore.flush()
        #expect(store.load().count == 2)
        clock.now += 31 * 86_400
        AgentBoard(store: store, now: { clock.now }, retentionDays: { days }).clean()
        AgentBoardStore.flush()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// The assistant's clean-up, at launch and once a day, is the board's too.
    @Test func theConversationsCleanUpIsTheBoardsToo() async throws {
        let folder = Self.file().deletingLastPathComponent()
        let suite = "agents.tests.\(UUID().uuidString)"
        let settings = AssistantSettings(defaults: try #require(UserDefaults(suiteName: suite)))
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        var cleaned = 0
        let library = AssistantLibrary(store: AssistantHistoryStore(directory: folder), settings: settings, alsoCleans: { cleaned += 1 })
        await library.cleanIfDue()
        #expect(cleaned == 1)
        #expect(AssistantLibrary.shared.alsoCleans != nil)
    }

    @Test func aFileThatIsNoBoardIsNone() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        for text in ["", "{", "[1,2]", "[{\"id\":5}]", "\u{0}\u{1}"] {
            try Data(text.utf8).write(to: file)
            #expect(AgentBoardStore(file: file).load().isEmpty, "\(text)")
        }
    }

    // MARK: References

    /// A click opens a source file in the user's editor: nothing else.
    @Test func onlySourceFilesAreOpened() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("refs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func make(_ name: String, executable: Bool = false) throws -> String {
            let url = directory.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
            return url.path
        }
        let source = try make("burl.go")
        #expect(AgentReferenceOpener.target(of: AgentReference(file: source)) == .file(URL(fileURLWithPath: source).standardizedFileURL.resolvingSymlinksInPath()))
        let refused = [try make("run.command"), try make("tool.py", executable: true), try make("x.app"), try make("y.html.webloc"), directory.path, "internal/burl.go", "https://evil.example/a.go",
                       "file:///etc/hosts", source + ".missing", "", try make("noext")]
        for path in refused {
            guard case .missing = AgentReferenceOpener.target(of: AgentReference(file: path)) else {
                Issue.record("\(path) would be opened")
                continue
            }
        }
        let link = directory.appendingPathComponent("link.go")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: refused[0]))
        guard case .missing = AgentReferenceOpener.target(of: AgentReference(file: link.path)) else { Issue.record("a link to a program would be opened"); return }
    }

    // MARK: Set-up

    @Test func setUpCommandsQuoteThePath() throws {
        let plain = AgentSetup(binary: "/Applications/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB")
        #expect(plain.claudeCommand == "claude mcp add ccinnopenrtb -- /Applications/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB --mcp")
        #expect(plain.codexCommand == "codex mcp add ccinnopenrtb -- /Applications/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB --mcp")
        let odd = AgentSetup(binary: "/Users/a b/It's \"x\" $HOME/App")
        #expect(odd.claudeCommand == #"claude mcp add ccinnopenrtb -- '/Users/a b/It'\''s "x" $HOME/App' --mcp"#)
        let file = try JSONValue.parse(odd.projectFile)
        #expect(file["mcpServers"]?["ccinnopenrtb"]?["command"]?.stringValue == odd.binary)
        #expect(file["mcpServers"]?["ccinnopenrtb"]?["args"] == ["--mcp"])
        #expect(!plain.isTemporary && AgentSetup(binary: "/private/var/folders/x/AppTranslocation/1/d/A.app/Contents/MacOS/A").isTemporary && AgentSetup(binary: "/Volumes/A/A.app/A").isTemporary)
    }

    // MARK: Windows

    @Test func windowsComeAndGo() async {
        let sessions = AgentSessions()
        let stage = AgentStage()
        var held: AdSession? = stage.newSession()
        if let held { sessions.register(held); sessions.register(held) }
        #expect(sessions.entries.map(\.id) == ["S1"])
        held = nil
        let other = AdSession()
        sessions.register(other)
        #expect(sessions.front?.session === other || sessions.entries.count == 2)
        sessions.letAgentsUse(other, true)
        sessions.unregister(other)
        sessions.register(other)
        #expect(!sessions.agentsMayUse(other), "a mark goes with its window")
        // Nobody opens a window: the wait ends.
        sessions.openWindow = { _ in }
        #expect(await sessions.openAgentWindow(timeout: .milliseconds(30)) == nil)
    }

    /// A view learns its window before it appears.
    @Test func aWindowIsKnownBeforeItAppears() {
        let sessions = AgentSessions()
        let session = AdSession()
        sessions.show(session, in: nil)
        #expect(sessions.entries.isEmpty)
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        sessions.show(session, in: window)
        sessions.register(session)
        #expect(sessions.entries.count == 1 && sessions.entries.first?.window === window)
        sessions.unregister(session)
        sessions.show(session, in: nil)
        #expect(sessions.entries.isEmpty, "a closed one does not come back")
    }

    /// The window the user opens meanwhile, empty as it is, is not taken for the one that was asked for.
    @Test func theUsersOwnNewWindowIsNotTaken() async {
        let sessions = AgentSessions()
        let mine = AdSession(), restored = AdSession(), asked = AdSession()
        sessions.openWindow = { _ in sessions.register(mine) }
        #expect(await sessions.openAgentWindow(timeout: .milliseconds(30)) == nil)
        sessions.openWindow = { request in
            sessions.register(restored, for: UUID())
            sessions.register(asked, for: request)
        }
        #expect(await sessions.openAgentWindow()?.session === asked)
        #expect(sessions.agentsMayUse(asked) && sessions.entry(of: asked)?.isAgentWindow == true)
        for session in [mine, restored] { #expect(!sessions.agentsMayUse(session) && sessions.entry(of: session)?.isAgentWindow == false) }
    }
}
