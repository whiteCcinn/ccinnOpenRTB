import CcinnOpenRTBKit
import Foundation
import Observation

/// Where the commands are, and what asks them: one for the app. Finding a command runs programs, so it happens when the
/// assistant is used or its settings are open, never in an Offline window: a search goes on only while somebody waits for it
/// who may run programs.
@MainActor
@Observable
final class AssistantEngine {
    static let shared = AssistantEngine(settings: .shared)

    /// What is known of a command.
    enum Finding: Equatable {
        case unknown
        case searching
        case missing
        case found(DetectedCLI)
    }

    let settings: AssistantSettings
    @ObservationIgnored let runner: any AssistantRunning
    @ObservationIgnored private let detector: CLIDetector
    @ObservationIgnored private let capabilities: CLICapabilityCache
    @ObservationIgnored private let shell: LoginShellCache

    /// What the login shell finds, by command.
    private(set) var detected: [AssistantProvider: Finding] = [:]
    /// What became of the paths the user chose, by command.
    private(set) var manual: [AssistantProvider: DetectedCLI] = [:]
    @ObservationIgnored private var searches: [AssistantProvider: Task<Void, Never>] = [:]
    @ObservationIgnored private let seekers: CLISeekers

    init(settings: AssistantSettings, detector: CLIDetector = CLIDetector(), runner: (any AssistantRunning)? = nil) {
        self.settings = settings
        let seekers = CLISeekers()
        self.seekers = seekers
        let detector = detector.permitted { await seekers.mayRun() }
        self.detector = detector
        let shell = LoginShellCache {
            let refusals = await seekers.refusals
            let environment = await detector.loginShell()
            return await seekers.refusals == refusals ? environment : nil
        }
        let capabilities = CLICapabilityCache()
        self.shell = shell
        self.capabilities = capabilities
        self.runner = runner ?? CLIAssistantRunner(shell: { await shell.value() ?? LoginShellEnvironment() }, capabilities: capabilities)
    }

    /// What a question would run: the chosen path, else the detected one.
    func finding(_ provider: AssistantProvider) -> Finding {
        if let path = settings.manualPath(provider) {
            return manual[provider].flatMap { $0.path == path ? .found($0) : nil } ?? (searches[provider] == nil ? .unknown : .searching)
        }
        return detected[provider] ?? .unknown
    }

    /// Looks for `provider`'s command unless that is known, and returns what a question would run. Cancelling the task ends
    /// the wait at once.
    /// - Parameter permit: asked before every program the search starts: `false` (Offline) starts none for this caller.
    @discardableResult
    func find(_ provider: AssistantProvider, permit: @escaping @MainActor () -> Bool = { true }) async -> Finding {
        await seekers.with(permit) {
            // A search that was ended before found nothing out: it is begun anew.
            while !Task.isCancelled, permit() {
                if let search = searches[provider] { await wait(for: search) }
                switch finding(provider) {
                case .found, .missing: return
                case .unknown, .searching: break
                }
                guard !Task.isCancelled, permit() else { return }
                await wait(for: search(provider))
            }
        }
        return finding(provider)
    }

    /// Until `search` ended, or the caller's task is cancelled: others may wait for it.
    private func wait(for search: Task<Void, Never>) async {
        let (ended, end) = AsyncStream.makeStream(of: Void.self)
        Task {
            await search.value
            end.finish()
        }
        for await _ in ended {}
    }

    /// "Detect again": asks the login shell anew.
    func detectAgain() async {
        await seekers.with({ true }) { await detectAll() }
    }

    private func detectAll() async {
        await shell.forget()
        await capabilities.forget()
        for provider in AssistantProvider.allCases {
            if let search = searches[provider] { await search.value }
            detected[provider] = nil
            manual[provider] = nil
        }
        let searches = AssistantProvider.allCases.map { search($0) }
        for search in searches { await search.value }
    }

    /// After the user chose a path, or went back to the detected one.
    func pathChanged(_ provider: AssistantProvider) async {
        await seekers.with({ true }) {
            if let search = searches[provider] { await search.value }
            manual[provider] = nil
            await search(provider).value
        }
    }

    private func search(_ provider: AssistantProvider) -> Task<Void, Never> {
        if let running = searches[provider] { return running }
        let path = settings.manualPath(provider)
        if detected[provider] == nil || detected[provider] == .missing { detected[provider] = .searching }
        let needsDetection = detected[provider] == .searching
        let detector = detector, shell = shell, seekers = seekers
        let refusals = seekers.refusals
        let task = Task {
            let environment = await shell.value()
            if let path, let environment { manual[provider] = await detector.check(path, provider: provider, source: .manual, shell: environment) }
            if needsDetection, let environment { detected[provider] = await detector.detect(provider, shell: environment).map(Finding.found) ?? .missing }
            // What was not started said nothing.
            if environment == nil || seekers.refusals != refusals {
                if path != nil { manual[provider] = nil }
                if needsDetection { detected[provider] = nil }
            }
            searches[provider] = nil
        }
        searches[provider] = task
        return task
    }
}

/// Who waits for a command to be found, and whether each may still run programs: a window that went Offline may not, and
/// one that was stopped waits no more.
@MainActor
final class CLISeekers {
    private var permits: [UUID: @MainActor () -> Bool] = [:]
    /// How often a program was not started.
    private(set) var refusals = 0

    func with(_ permit: @escaping @MainActor () -> Bool, _ wait: @MainActor () async -> Void) async {
        let id = UUID()
        permits[id] = permit
        defer { permits[id] = nil }
        await wait()
    }

    func mayRun() -> Bool {
        let may = permits.values.contains { $0() }
        if !may { refusals &+= 1 }
        return may
    }
}

/// The login shell's answer, asked once; `nil` (it may not be asked now) is none.
actor LoginShellCache {
    private let ask: @Sendable () async -> LoginShellEnvironment?
    private var task: Task<LoginShellEnvironment?, Never>?

    init(_ ask: @escaping @Sendable () async -> LoginShellEnvironment?) {
        self.ask = ask
    }

    func value() async -> LoginShellEnvironment? {
        let task = task ?? Task { await ask() }
        self.task = task
        let value = await task.value
        if value == nil, self.task == task { self.task = nil }
        return value
    }

    func forget() { task = nil }
}
