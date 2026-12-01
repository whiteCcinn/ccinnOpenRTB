import CcinnOpenRTBKit
import Foundation
import Observation

/// The conversations every window sees, newest first, and their clean-up: at launch and once a day while the app runs.
/// Files are read and written off the main actor, in the order they are asked for (the store is an actor).
@MainActor
@Observable
final class AssistantLibrary {
    static let shared = AssistantLibrary(store: AssistantHistoryStore(), settings: .shared, sweepsWorkspaces: true,
                                         alsoCleans: { AgentBoard.shared.clean() })

    static let cleaningInterval: TimeInterval = 86_400
    /// How often the clock is looked at: a Mac that slept cleans up when it wakes.
    static let checkInterval: Duration = .seconds(1_800)

    private(set) var conversations: [AssistantConversation] = []
    /// Files that could not be read (skipped).
    private(set) var unreadable: [String] = []
    /// All of it on disk.
    private(set) var bytes = 0
    private(set) var isLoaded = false
    private(set) var lastError: String?
    /// How often everything was deleted: a window forgets its conversation then.
    private(set) var deletions = 0

    /// Conversations open in a window: the clean-up leaves them.
    @ObservationIgnored private var open: [UUID: Int] = [:]
    @ObservationIgnored let store: AssistantHistoryStore
    @ObservationIgnored private let settings: AssistantSettings
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let sweepsWorkspaces: Bool
    /// What else is kept as long as the conversations are.
    @ObservationIgnored let alsoCleans: (@MainActor () -> Void)?
    @ObservationIgnored private var lastChange: Task<Void, Never>?
    /// What was shown last of each conversation changed since the folder was read.
    @ObservationIgnored private var newest: [UUID: AssistantConversation] = [:]
    @ObservationIgnored private var cleaning: Task<Void, Never>?
    @ObservationIgnored private var lastCleaned: Date?

    init(store: AssistantHistoryStore, settings: AssistantSettings, sweepsWorkspaces: Bool = false, now: @escaping @MainActor () -> Date = { Date() },
         alsoCleans: (@MainActor () -> Void)? = nil) {
        self.store = store
        self.settings = settings
        self.sweepsWorkspaces = sweepsWorkspaces
        self.now = now
        self.alsoCleans = alsoCleans
    }

    func conversation(_ id: UUID) -> AssistantConversation? { conversations.first { $0.id == id } }

    // MARK: Reading

    /// Reads the folder once; concurrent callers share that read.
    func loadIfNeeded() async {
        if isLoaded { return }
        await enqueue { if !$0.isLoaded { await $0.reload() } }.value
    }

    private func reload() async {
        let snapshot = await store.load()
        conversations = snapshot.conversations
        unreadable = snapshot.unreadable
        bytes = snapshot.bytes
        isLoaded = true
    }

    // MARK: Changing

    /// One change of the folder after the other, in the order they were asked for.
    @discardableResult
    private func enqueue(_ change: @escaping @MainActor (AssistantLibrary) async -> Void) -> Task<Void, Never> {
        let previous = lastChange
        let task = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await change(self)
        }
        lastChange = task
        return task
    }

    /// Every change asked for so far is done.
    func settle() async { await lastChange?.value }

    /// Shows `conversation` at once and writes it.
    func save(_ conversation: AssistantConversation) {
        show(conversation)
        enqueue { library in
            if !library.isLoaded { await library.reload() }
            do {
                try await library.store.write(conversation)
                library.lastError = nil
            } catch {
                library.lastError = "The conversation could not be saved: \(error.localizedDescription)"
            }
            // What the read brought may be older.
            if let newest = library.newest[conversation.id] { library.show(newest) }
            library.bytes = await library.store.size()
        }
    }

    private func show(_ conversation: AssistantConversation) {
        newest[conversation.id] = conversation
        conversations.removeAll { $0.id == conversation.id }
        conversations.insert(conversation, at: conversations.firstIndex { $0.updatedAt <= conversation.updatedAt } ?? conversations.endIndex)
    }

    /// Changes a conversation without making it the newest.
    func update(_ id: UUID, _ change: (inout AssistantConversation) -> Void) {
        guard var conversation = conversation(id) else { return }
        change(&conversation)
        save(conversation)
    }

    func delete(_ id: UUID) {
        conversations.removeAll { $0.id == id }
        newest[id] = nil
        enqueue { library in
            do { try await library.store.delete(id) } catch { library.lastError = "The conversation could not be deleted: \(error.localizedDescription)" }
            library.conversations.removeAll { $0.id == id }
            library.bytes = await library.store.size()
        }
    }

    func deleteAll() async {
        conversations = []
        newest = [:]
        deletions &+= 1
        await enqueue { library in
            do {
                try await library.store.deleteAll()
                library.lastError = nil
            } catch {
                library.lastError = "Not every conversation could be deleted: \(error.localizedDescription)"
            }
            await library.reload()
        }.value
    }

    func opened(_ id: UUID) { open[id, default: 0] += 1 }

    func closed(_ id: UUID) {
        open[id] = (open[id] ?? 0) > 1 ? (open[id] ?? 1) - 1 : nil
    }

    // MARK: Clean-up

    /// Cleans up now and once a day, until the app ends. Further calls do nothing.
    func startCleaning() {
        guard cleaning == nil else { return }
        cleaning = Task { [weak self] in
            while !Task.isCancelled {
                await self?.cleanIfDue()
                try? await Task.sleep(for: Self.checkInterval)
                if self == nil { return }
            }
        }
    }

    /// Cleans up when a day has passed since the last time (a clock set back counts as one).
    func cleanIfDue() async {
        let date = now()
        if let lastCleaned, date >= lastCleaned, date.timeIntervalSince(lastCleaned) < Self.cleaningInterval { return }
        lastCleaned = date
        await clean()
    }

    /// Removes what the settings no longer keep, and what killed runs left behind.
    func clean() async {
        alsoCleans?()
        if sweepsWorkspaces { await Task.detached(priority: .utility) { _ = CLIWorkspace.sweep() }.value }
        await enqueue { library in
            await library.store.clean(library.settings.retention, now: library.now(), inUse: Set(library.open.keys))
            await library.reload()
        }.value
    }
}
