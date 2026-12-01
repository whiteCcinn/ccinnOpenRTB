import CcinnOpenRTBKit
import Foundation
import Observation

/// Where the commands are, and what asks them: one for the app. Finding a command runs programs, so it happens when the
/// assistant is used or its settings are open, never in an Offline window.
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

    init(settings: AssistantSettings, detector: CLIDetector = CLIDetector(), runner: (any AssistantRunning)? = nil) {
        self.settings = settings
        self.detector = detector
        let shell = LoginShellCache { await detector.loginShell() }
        let capabilities = CLICapabilityCache()
        self.shell = shell
        self.capabilities = capabilities
        self.runner = runner ?? CLIAssistantRunner(shell: { await shell.value() }, capabilities: capabilities)
    }

    /// What a question would run: the chosen path, else the detected one.
    func finding(_ provider: AssistantProvider) -> Finding {
        if let path = settings.manualPath(provider) {
            return manual[provider].flatMap { $0.path == path ? .found($0) : nil } ?? (searches[provider] == nil ? .unknown : .searching)
        }
        return detected[provider] ?? .unknown
    }

    /// Looks for `provider`'s command unless that is known, and returns what a question would run.
    @discardableResult
    func find(_ provider: AssistantProvider) async -> Finding {
        if let search = searches[provider] { await search.value }
        if case .found = finding(provider) { return finding(provider) }
        if finding(provider) == .missing { return .missing }
        await search(provider).value
        return finding(provider)
    }

    /// "Detect again": asks the login shell anew.
    func detectAgain() async {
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
        if let search = searches[provider] { await search.value }
        manual[provider] = nil
        await search(provider).value
    }

    private func search(_ provider: AssistantProvider) -> Task<Void, Never> {
        if let running = searches[provider] { return running }
        let path = settings.manualPath(provider)
        if detected[provider] == nil || detected[provider] == .missing { detected[provider] = .searching }
        let needsDetection = detected[provider] == .searching
        let detector = detector, shell = shell
        let task = Task {
            let environment = await shell.value()
            if let path { manual[provider] = await detector.check(path, provider: provider, source: .manual, shell: environment) }
            if needsDetection { detected[provider] = await detector.detect(provider, shell: environment).map(Finding.found) ?? .missing }
            searches[provider] = nil
        }
        searches[provider] = task
        return task
    }
}

/// The login shell's answer, asked once.
actor LoginShellCache {
    private let ask: @Sendable () async -> LoginShellEnvironment
    private var task: Task<LoginShellEnvironment, Never>?

    init(_ ask: @escaping @Sendable () async -> LoginShellEnvironment) {
        self.ask = ask
    }

    func value() async -> LoginShellEnvironment {
        if let task { return await task.value }
        let task = Task { await ask() }
        self.task = task
        return await task.value
    }

    func forget() { task = nil }
}
