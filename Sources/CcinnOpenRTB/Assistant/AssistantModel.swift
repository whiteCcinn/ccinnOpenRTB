import CcinnOpenRTBKit
import Foundation
import Observation
import RTBKit

/// One window's assistant: its conversation, its draft, and the question that runs.
///
/// Invariants (tested):
/// - Nothing is asked without `send` (the user pressed Send) or `askAgain` (Try again), and nothing at all while the window is
///   Offline: neither a command nor the search for one is started, and going Offline ends the question that runs.
/// - What the preview shows is what is sent: both come from `prepare`, with the same marker until it is sent.
/// - The request's identifiers are in one question only when the user switched that on for it: the switch is off again
///   after every question, in a new conversation, and at launch. What is stored never has them.
@MainActor
@Observable
final class AssistantModel {
    /// The question that runs.
    struct Running: Equatable {
        var turnID: UUID
        var provider: AssistantProvider
        var startedAt: Date
        var status: String
    }

    /// Everything a question sends, as the user may read it.
    struct Prepared: Equatable {
        var provider: AssistantProvider
        var question: String
        var prompt: AssistantPrompt
        var cuts: [String]
        /// Of the session, as it is kept with the conversation: never with identifiers.
        var storedEvidence: String
        var subject: AssistantConversation.Subject
        var includesIdentifiers: Bool
        var projectFolder: String?
    }

    static let suggestions = ["What went wrong in this render?", "Was anything clicked or redirected automatically?", "Who may be paying for this ad?",
                              "Which trackers fired and which did not, and why?"]
    /// How often a growing answer is shown.
    static let publishInterval: Duration = .milliseconds(60)

    let session: AdSession
    let engine: AssistantEngine
    let library: AssistantLibrary
    /// Tells this window's plays from any other's.
    @ObservationIgnored let key = UUID()
    @ObservationIgnored private let now: @MainActor () -> Date

    var isOpen = false { didSet { if isOpen, !oldValue { focusRequests &+= 1 } } }
    /// Shown in a window of its own.
    var isDetached = false
    /// Incremented to move the keyboard to the question field.
    var focusRequests = 0
    var draft = ""
    var showsHistory = false
    var showsPreview = false
    /// For the next question only.
    var includesIdentifiers = false
    /// After another play: ask about that one from now on.
    var usesNewState = false

    private(set) var conversation: AssistantConversation?
    /// The folder of a conversation that has not begun.
    private var draftFolder: String?
    private(set) var folderProblem: String?
    private(set) var running: Running?
    /// The answer that grows.
    private(set) var liveText = ""

    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var pending = ""
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    @ObservationIgnored private var marker = AssistantPrompt.makeMarker()

    init(session: AdSession, engine: AssistantEngine = .shared, library: AssistantLibrary = .shared, now: @escaping @MainActor () -> Date = { Date() }) {
        self.session = session
        self.engine = engine
        self.library = library
        self.now = now
    }

    // MARK: Derived

    var provider: AssistantProvider { engine.settings.provider }
    var isOffline: Bool { session.sessionMode == .offline }
    var finding: AssistantEngine.Finding { engine.finding(provider) }
    var turns: [AssistantConversation.Turn] { conversation?.turns ?? [] }
    var subject: AssistantConversation.Subject { session.assistantSubject(key: key) }

    /// Another play than the conversation's is on the device.
    var sessionChanged: Bool {
        guard let about = conversation?.subject else { return false }
        return about.playKey != subject.playKey
    }

    var projectFolder: String? { conversation.map(\.projectFolder) ?? draftFolder }

    /// Why a question cannot be asked now; `nil`: it can.
    var obstacle: AssistantFailure? {
        if isOffline { return .offline }
        switch finding {
        case .missing: return .notInstalled
        case let .found(command): return command.problem.map { .notRunnable($0) }
        case .unknown, .searching: return nil
        }
    }

    var canSend: Bool {
        running == nil && obstacle == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Conversations

    func newChat() {
        stop()
        leave()
        draft = ""
        focusRequests &+= 1
    }

    func open(_ conversation: AssistantConversation) {
        guard conversation.id != self.conversation?.id else { return }
        stop()
        leave()
        self.conversation = conversation
        library.opened(conversation.id)
        showsHistory = false
        focusRequests &+= 1
    }

    /// The conversation went away (deleted here or in Settings).
    func forget(_ id: UUID) {
        guard conversation?.id == id else { return }
        stop()
        leave()
    }

    /// Every conversation was deleted (Settings): this window's too.
    func everythingWasDeleted() {
        stop()
        leave()
    }

    private func leave() {
        if let conversation { library.closed(conversation.id) }
        conversation = nil
        draftFolder = nil
        folderProblem = nil
        includesIdentifiers = false
        usesNewState = false
        marker = AssistantPrompt.makeMarker()
    }

    /// The window closes: nothing runs on.
    func close() {
        stop()
        if let conversation { library.closed(conversation.id) }
        conversation = nil
        isDetached = false
        isOpen = false
    }

    /// Looks for the command, unless the window is Offline.
    func prepareToAsk() async {
        guard !isOffline else { return }
        await library.loadIfNeeded()
        await engine.find(provider, permit: permit)
    }

    /// Asked before every program the search for the command starts.
    private var permit: @MainActor () -> Bool {
        { [weak session] in session.map { $0.sessionMode != .offline } ?? false }
    }

    // MARK: The project folder

    /// `nil` takes it away.
    func setProjectFolder(_ path: String?) {
        folderProblem = path.flatMap { AssistantProjectFolder.problem($0) }
        guard folderProblem == nil else { return }
        guard var conversation else {
            draftFolder = path
            return
        }
        conversation.projectFolder = path
        keep(conversation)
    }

    /// The folder a question would be given: a command that is not given one gets none.
    private var folderToUse: String? { AssistantProjectFolder.isOffered(by: provider) ? projectFolder : nil }

    // MARK: Asking

    /// Everything the question would send, now.
    func prepare(_ question: String) async -> Prepared {
        let snapshot = session.assistantSnapshot()
        let includes = includesIdentifiers
        let subject = subject
        let folder = folderToUse
        let provider = provider
        let marker = marker
        // About another play than the one it began with, the conversation keeps what it was told then.
        let stored = sessionChanged && !usesNewState ? conversation.flatMap { item in item.evidence.map { (evidence: $0, subject: item.subject ?? subject) } } : nil
        // An answer to a question with identifiers may repeat them.
        let history = turns.filter { !$0.answer.isEmpty && (includes || !$0.includedIdentifiers) }.map { AssistantPrompt.Turn(question: $0.question, answer: $0.answer) }
        return await Task.detached(priority: .userInitiated) {
            let redactor = IdentifierRedactor(includes ? nil : snapshot.identifiers)
            let context = AssistantContext(snapshot, includesIdentifiers: includes && stored == nil)
            let redacted = includes && stored == nil ? AssistantContext(snapshot) : context
            let prompt = AssistantPrompt(question: question, evidence: stored?.evidence ?? context.text, history: history, redactor: redactor, marker: marker,
                                         readsProjectFolder: folder != nil)
            return Prepared(provider: provider, question: question, prompt: prompt, cuts: stored == nil ? context.cuts : [], storedEvidence: stored?.evidence ?? redacted.text,
                            subject: stored?.subject ?? subject, includesIdentifiers: includes, projectFolder: folder)
        }.value
    }

    func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        draft = ""
        ask(question)
    }

    /// A suggestion goes into the question field: sending it is the user's.
    func suggest(_ question: String) {
        draft = question
        focusRequests &+= 1
    }

    /// Asks the last question again: after a failure, or about what the session is now.
    func askAgain() {
        guard running == nil, obstacle == nil, var conversation, let last = conversation.turns.last, !last.isFromAgent else { return }
        conversation.turns.removeLast()
        keep(conversation)
        ask(last.question)
    }

    private func ask(_ question: String) {
        let turnID = UUID()
        running = Running(turnID: turnID, provider: provider, startedAt: now(), status: "Reading the session…")
        liveText = ""
        runTask = Task { await run(question, turnID: turnID) }
    }

    /// Ends the question that runs.
    func stop() {
        runTask?.cancel()
    }

    /// Offline ends the question that runs.
    func modeChanged() {
        if isOffline { stop() }
    }

    private func run(_ question: String, turnID: UUID) async {
        let provider = provider
        let prepared = await prepare(question)
        // Stopped, or another conversation opened, before anything was asked: it is a draft again.
        guard !Task.isCancelled else {
            running = nil
            if draft.isEmpty { draft = question }
            return
        }
        var turn = AssistantConversation.Turn(id: turnID, askedAt: now(), question: question, provider: provider.rawValue, includedIdentifiers: prepared.includesIdentifiers,
                                              subject: conversation?.subject.flatMap { $0.playKey == prepared.subject.playKey ? nil : prepared.subject })
        var asked = conversation ?? AssistantConversation(title: AssistantConversation.title(for: question), createdAt: now(), projectFolder: draftFolder)
        if conversation == nil { begin(asked) }
        asked.subject = prepared.subject
        asked.evidence = prepared.storedEvidence
        asked.append(turn)
        keep(asked)
        usesNewState = false
        includesIdentifiers = false
        marker = AssistantPrompt.makeMarker()

        var failure: AssistantFailure?
        if case let .found(command) = await found(provider), !Task.isCancelled {
            session.noteAssistantQuestion(provider, bytes: prepared.prompt.text.utf8.count, includesIdentifiers: prepared.includesIdentifiers)
            failure = await stream(prepared, command: command, into: &turn)
        } else {
            failure = Task.isCancelled ? .stopped : obstacle ?? .notInstalled
        }
        if isOffline, failure == .stopped { failure = .offline }
        finish(turn, failure: failure, in: asked.id)
    }

    /// Never searched for in Offline.
    private func found(_ provider: AssistantProvider) async -> AssistantEngine.Finding {
        guard !isOffline else { return .unknown }
        let finding = await engine.find(provider, permit: permit)
        if case let .found(command) = finding, !command.isUsable { return .missing }
        return isOffline ? .unknown : finding
    }

    private func stream(_ prepared: Prepared, command: DetectedCLI, into turn: inout AssistantConversation.Turn) async -> AssistantFailure? {
        let request = AssistantRunRequest(provider: prepared.provider, executable: command.path, model: engine.settings.model(prepared.provider),
                                          timeLimit: .seconds(engine.settings.timeLimit), systemPrompt: prepared.prompt.system, prompt: prepared.prompt.text,
                                          projectFolder: prepared.projectFolder) { [weak session] in
            await MainActor.run { session.map { $0.sessionMode != .offline } ?? false }
        }
        running?.status = "Starting \(prepared.provider.title)…"
        var answer = ""
        var failure: AssistantFailure? = .stopped
        for await event in engine.runner.run(request) {
            switch event {
            case let .model(model): turn.model = model
            case let .status(status): running?.status = status
            case let .text(text):
                answer += text
                publish(text)
            case let .usage(usage): turn.usage = usage
            case .finished: failure = nil
            case let .failed(reason): failure = reason
            }
        }
        turn.answer = answer
        if case let .tooOld(_, missing)? = failure { failure = .tooOld(version: command.version, missing: missing) }
        return Task.isCancelled ? .stopped : failure
    }

    /// Shows what came, a few times a second.
    private func publish(_ text: String) {
        pending += text
        guard publishTask == nil else { return }
        publishTask = Task {
            try? await Task.sleep(for: Self.publishInterval)
            publishTask = nil
            guard running != nil else { return }
            liveText += pending
            pending = ""
        }
    }

    private func finish(_ turn: AssistantConversation.Turn, failure: AssistantFailure?, in id: UUID) {
        var turn = turn
        turn.answeredAt = now()
        turn.failure = failure.map { $0.title + ". " + $0.explanation(AssistantProvider(rawValue: turn.provider) ?? .claude) }
        publishTask?.cancel()
        publishTask = nil
        pending = ""
        running = nil
        liveText = ""
        // Another conversation, or a new chat, may be open by now; a deleted one stays deleted.
        guard var asked = conversation?.id == id ? conversation : library.conversation(id) else { return }
        if let index = asked.turns.firstIndex(where: { $0.id == turn.id }) { asked.turns[index] = turn } else { asked.append(turn) }
        asked.updatedAt = now()
        keep(asked)
    }

    /// Opens a conversation that is new.
    private func begin(_ new: AssistantConversation) {
        conversation = new
        library.opened(new.id)
    }

    /// Writes `changed`, and shows it if it is the open one: the user may have left it by now.
    private func keep(_ changed: AssistantConversation) {
        var changed = changed
        changed.updatedAt = now()
        if conversation?.id == changed.id { conversation = changed }
        library.save(changed)
    }

    // MARK: Changes from elsewhere

    func rename(_ id: UUID, to title: String) {
        let title = CLIText.plain(title, limit: 80)
        guard !title.isEmpty else { return }
        change(id) { $0.title = title }
    }

    func setPinned(_ id: UUID, _ isPinned: Bool) { change(id) { $0.isPinned = isPinned } }

    func delete(_ id: UUID) {
        forget(id)
        library.delete(id)
    }

    private func change(_ id: UUID, _ change: @escaping (inout AssistantConversation) -> Void) {
        if conversation?.id == id, var current = conversation {
            change(&current)
            conversation = current
        }
        library.update(id, change)
    }

    /// An answer of the user's own coding agent (over the app's MCP server).
    func append(_ answer: AssistantAgentAnswer) {
        let turn = AssistantConversation.Turn(askedAt: answer.askedAt ?? answer.answeredAt, question: CLIText.bounded(answer.question, 16 << 10),
                                              answer: CLIText.bounded(answer.markdown, AssistantStreamParser.maxAnswerBytes) + (answer.confidence.map { "\n\nConfidence: " + CLIText.plain($0, limit: 80) } ?? ""),
                                              answeredAt: answer.answeredAt, provider: CLIText.plain(answer.agentName, limit: 60), isFromAgent: true,
                                              references: Array(answer.references.prefix(200)))
        var target = conversation ?? AssistantConversation(title: AssistantConversation.title(for: answer.question), createdAt: now(), subject: subject)
        if conversation == nil { begin(target) }
        target.append(turn)
        keep(target)
    }
}
