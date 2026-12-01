import CcinnOpenRTBKit
import Foundation

/// A coding agent's answer on the board also goes into the Assistant's conversation of the window it was asked in, where
/// the user goes on asking.
@MainActor
enum AgentAssistantBridge {
    static func connect(board: AgentBoard = .shared, registry: AssistantRegistry = .shared, sessions: AgentSessions = .shared) {
        board.answerReceiver = { [weak registry, weak sessions] answer, question in
            // Its window is gone (or of an earlier run): the board keeps it, another window's conversation is not about it.
            guard let registry, let asked = question.session.flatMap({ sessions?.entry(id: $0)?.session }) else { return }
            registry.append(agentAnswer: converted(answer, to: question, session: asked))
        }
    }

    static func converted(_ answer: AgentAnswer, to question: AgentQuestion, session: AdSession) -> AssistantAgentAnswer {
        AssistantAgentAnswer(question: question.text, agentName: answer.agentName, markdown: answer.markdown,
                             references: answer.references.map { AssistantConversation.Reference(file: $0.file, line: $0.line, note: $0.note) },
                             confidence: answer.confidence, askedAt: question.askedAt, answeredAt: answer.answeredAt,
                             session: ObjectIdentifier(session))
    }
}
