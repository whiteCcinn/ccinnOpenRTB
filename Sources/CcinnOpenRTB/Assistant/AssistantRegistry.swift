import CcinnOpenRTBKit
import Foundation

/// An answer the user's own coding agent sent to the app.
struct AssistantAgentAnswer: Sendable, Equatable {
    var question: String
    /// Who answered, as it names itself.
    var agentName: String
    var markdown: String
    var references: [AssistantConversation.Reference]
    var confidence: String?
    var askedAt: Date?
    var answeredAt: Date
    /// The session it is about (`ObjectIdentifier(session)`); `nil`: the newest window's.
    var session: ObjectIdentifier?
}

/// The open windows' assistants: where an answer from outside the app goes.
@MainActor
final class AssistantRegistry {
    static let shared = AssistantRegistry()

    private struct Window {
        weak var model: AssistantModel?
    }

    /// Oldest first.
    private var windows: [Window] = []

    func add(_ model: AssistantModel) {
        windows.removeAll { $0.model == nil || $0.model === model }
        windows.append(Window(model: model))
    }

    func remove(_ model: AssistantModel) {
        windows.removeAll { $0.model == nil || $0.model === model }
    }

    /// Adds `answer` to its window's conversation. `false`: that window is gone.
    @discardableResult
    func append(agentAnswer answer: AssistantAgentAnswer) -> Bool {
        let models = windows.compactMap(\.model)
        guard let model = answer.session.map({ id in models.last { ObjectIdentifier($0.session) == id } }) ?? models.last else { return false }
        model.append(answer)
        return true
    }
}
