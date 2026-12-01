import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// What a coding agent answers on the board reaches the Assistant's conversation of the window it was asked in, and no other.
@MainActor
@Suite("Agent answers in the assistant")
struct AgentAssistantBridgeTests {
    private static let client = AgentClientLabel(name: "claude-code", version: "2")

    @Test func anAnswerReachesItsWindowOnly() async throws {
        let first = try AssistantHarness(), second = try AssistantHarness()
        defer { first.end(); second.end() }
        let board = AgentBoard(store: nil, retentionDays: { 30 })
        let registry = AssistantRegistry(), sessions = AgentSessions()
        AgentAssistantBridge.connect(board: board, registry: registry, sessions: sessions)
        for harness in [first, second] {
            registry.add(harness.model)
            sessions.register(harness.session)
        }
        let window = try #require(sessions.entry(of: first.session)?.id)

        _ = board.ask("Does the wrapper swallow the click?", evidence: "the report", session: window)
        #expect(!board.answer(["id": "Q1", "answer": "Yes.", "confidence": "high", "references": [["file": "wrap.go", "line": 118, "note": "the overlay"]]],
                              by: Self.client).isError)
        await first.library.settle()
        let turn = try #require(first.model.turns.first)
        #expect(turn.isFromAgent && turn.provider == "claude-code" && turn.question == "Does the wrapper swallow the click?")
        #expect(turn.answer == "Yes.\n\nConfidence: high")
        #expect(turn.references == [AssistantConversation.Reference(file: "wrap.go", line: 118, note: "the overlay")])
        #expect(second.model.turns.isEmpty)

        // No window of this run asked these: the board alone has the answers.
        _ = board.ask("Of a closed window?", evidence: "", session: "S99")
        _ = board.ask("Of an earlier run?", evidence: "", session: nil)
        for id in ["Q2", "Q3"] { #expect(!board.answer(["id": .string(id), "answer": "Yes."], by: Self.client).isError) }
        #expect(first.model.turns.count == 1 && second.model.turns.isEmpty)
        #expect(board.questions.allSatisfy { $0.answer != nil })
    }
}
