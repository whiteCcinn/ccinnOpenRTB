import Foundation

/// One question, ready to be asked.
public struct AssistantRunRequest: Sendable {
    public var provider: AssistantProvider
    /// The command's full path.
    public var executable: String
    /// `nil`: the command's own choice.
    public var model: String?
    public var timeLimit: Duration
    /// The same for every question.
    public var systemPrompt: String
    /// What the command reads on its standard input: everything that is said of the session, and the question.
    public var prompt: String
    /// The one folder it may read (`AssistantProjectFolder`); `nil`: none, and no tools.
    public var projectFolder: String?
    /// Asked right before any program is started: `false` (Offline) starts none.
    public var permit: @Sendable () async -> Bool

    public init(provider: AssistantProvider, executable: String, model: String? = nil, timeLimit: Duration = .seconds(180), systemPrompt: String,
                prompt: String, projectFolder: String? = nil, permit: @escaping @Sendable () async -> Bool) {
        self.provider = provider
        self.executable = executable
        self.model = model
        self.timeLimit = timeLimit
        self.systemPrompt = systemPrompt
        self.prompt = prompt
        self.projectFolder = projectFolder
        self.permit = permit
    }
}

/// Asks a question. The stream ends with `.finished` or `.failed`; ending it early ends what runs for it.
public protocol AssistantRunning: Sendable {
    func run(_ request: AssistantRunRequest) -> AsyncStream<AssistantEvent>
}

/// Asks through the user's command: in an empty folder of its own, with a clean environment, without tools.
public struct CLIAssistantRunner: AssistantRunning {
    /// How long a command may stay after its last word.
    static let linger: Duration = .seconds(2)
    static let helpLimits = CLILimits(time: .seconds(20), outputBytes: 2 << 20)

    private let shell: @Sendable () async -> LoginShellEnvironment
    private let capabilities: CLICapabilityCache
    private let workspaceRoot: URL
    private let appEnvironment: [String: String]
    private let limits: CLILimits

    /// - Parameter shell: what the login shell exports (asked once, by the detector).
    public init(shell: @escaping @Sendable () async -> LoginShellEnvironment, capabilities: CLICapabilityCache = CLICapabilityCache(),
                workspaceRoot: URL = CLIWorkspace.defaultRoot, appEnvironment: [String: String] = ProcessInfo.processInfo.environment,
                limits: CLILimits = CLILimits()) {
        self.shell = shell
        self.capabilities = capabilities
        self.workspaceRoot = workspaceRoot
        self.appEnvironment = appEnvironment
        self.limits = limits
    }

    public func run(_ request: AssistantRunRequest) -> AsyncStream<AssistantEvent> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await answer(request, to: continuation)
                continuation.finish()
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { task.cancel() }
            }
        }
    }

    private func answer(_ request: AssistantRunRequest, to continuation: AsyncStream<AssistantEvent>.Continuation) async {
        func fail(_ failure: AssistantFailure) { continuation.yield(.failed(failure)) }
        guard await request.permit() else { return fail(.offline) }
        guard CLIDetector.isExecutableFile(request.executable) else { return fail(.notRunnable("there is no such command at \(request.executable)")) }
        if let folder = request.projectFolder {
            guard AssistantProjectFolder.isOffered(by: request.provider) else {
                return fail(.other("\(request.provider.title) is not given a project folder: it could only read it with its shell. Remove the folder, or ask Claude."))
            }
            if let problem = AssistantProjectFolder.problem(folder) { return fail(.other("The project folder is not given to the assistant. " + problem)) }
        }
        let environment = CLIEnvironment.variables(for: request.provider, executable: request.executable, shell: await shell(), app: appEnvironment)
        let workspace: CLIWorkspace
        do { workspace = try CLIWorkspace.make(in: workspaceRoot) } catch {
            return fail(.other("The app could not make an empty folder for the command: \(error.localizedDescription)"))
        }
        defer { workspace.remove() }
        guard await request.permit() else { return fail(.offline) }
        let supported: CLICapabilities
        switch await capabilities.capabilities(of: request, environment: environment, directory: workspace.workingDirectory.path) {
        case let .success(found): supported = found
        case let .failure(failure): return fail(Task.isCancelled ? .stopped : failure)
        }
        let missing = AssistantArguments.missing(request.provider, in: supported, projectFolder: request.projectFolder)
        guard missing.isEmpty else { return fail(.tooOld(version: nil, missing: missing)) }
        let instructions: URL
        do { instructions = try workspace.write(request.systemPrompt, named: "instructions.md") } catch {
            return fail(.other("The app could not write the command's instructions: \(error.localizedDescription)"))
        }
        let arguments = AssistantArguments.arguments(request.provider, capabilities: supported, model: request.model, systemPrompt: request.systemPrompt,
                                                     instructionsFile: instructions.path, workingDirectory: workspace.workingDirectory.path,
                                                     projectFolder: request.projectFolder)
        let command = CLICommand(executable: request.executable, arguments: arguments, environment: environment,
                                 directory: workspace.workingDirectory.path, input: Data(request.prompt.utf8))
        // Last thing before the process starts.
        guard await request.permit(), !Task.isCancelled else { return fail(Task.isCancelled ? .stopped : .offline) }
        await stream(command, request: request, to: continuation)
    }

    private func stream(_ command: CLICommand, request: AssistantRunRequest, to continuation: AsyncStream<AssistantEvent>.Continuation) async {
        var limits = limits
        limits.time = request.timeLimit
        let reader = AnswerReader(request, continuation: continuation)
        let process = CLIProcess(command, limits: limits) { reader.receive($0) }
        reader.onEnd = { failed in
            // A tool attempt ends it at once; after the last word it may take a moment to go.
            if failed { process.stop() } else { Task.detached { try? await Task.sleep(for: Self.linger); process.stop() } }
        }
        let outcome = await process.run()
        reader.onEnd = nil
        reader.end(outcome, provider: request.provider, timeLimit: request.timeLimit)
    }
}

/// Turns a command's output into events. Output comes on the process's queue, the end from a task.
private final class AnswerReader: @unchecked Sendable {
    private let lock = NSLock()
    private var splitter = CLILineSplitter()
    private var parser: AssistantStreamParser
    private var hasEnded = false
    private var ending: (@Sendable (_ failed: Bool) -> Void)?
    private let continuation: AsyncStream<AssistantEvent>.Continuation

    init(_ request: AssistantRunRequest, continuation: AsyncStream<AssistantEvent>.Continuation) {
        parser = AssistantStreamParser(request.provider, allowedTools: request.projectFolder == nil ? [] : Set(AssistantProjectFolder.tools))
        self.continuation = continuation
    }

    var onEnd: (@Sendable (_ failed: Bool) -> Void)? {
        get { lock.withLock { ending } }
        set { lock.withLock { ending = newValue } }
    }

    func receive(_ data: Data) {
        let ended: (notify: (@Sendable (Bool) -> Void)?, failed: Bool)? = lock.withLock {
            for line in splitter.append(data) {
                if let failed = emit(line) { return (ending, failed) }
            }
            return nil
        }
        if let ended { ended.notify?(ended.failed) }
    }

    /// `lock` is held. Whether the answer ended, and how.
    private func emit(_ line: Data) -> Bool? {
        guard !hasEnded else { return nil }
        for event in parser.consume(line) {
            continuation.yield(event)
            switch event {
            case .finished:
                hasEnded = true
                return false
            case .failed:
                hasEnded = true
                return true
            case .model, .status, .text, .usage: break
            }
        }
        return nil
    }

    /// The command ended: what it did not say itself is said for it.
    func end(_ outcome: CLIOutcome, provider: AssistantProvider, timeLimit: Duration) {
        lock.withLock {
            if case .exited = outcome.end {
                for line in splitter.finish() { _ = emit(line) }
            }
            guard !hasEnded else { return }
            hasEnded = true
            continuation.yield(.failed(failure(of: outcome, timeLimit: timeLimit)))
        }
    }

    private func failure(of outcome: CLIOutcome, timeLimit: Duration) -> AssistantFailure {
        let said = [outcome.errorText, parser.lastError ?? ""].first { !CLIText.plain($0, limit: 10).isEmpty } ?? ""
        switch outcome.end {
        case .stopped: return .stopped
        case .timedOut: return .timedOut(seconds: Int(clamping: timeLimit.components.seconds))
        case .tooMuchOutput: return .tooMuchOutput
        case let .notStarted(reason): return .notRunnable(reason)
        case let .signalled(number): return .crashed(signal: number)
        case .exited(0): return said.isEmpty || parser.hasAnswer ? .noAnswer : AssistantFailure.classify(said)
        case let .exited(code):
            let failure = AssistantFailure.classify(said)
            if case let .other(detail) = failure { return .other("The command ended with exit code \(code)" + (detail.isEmpty ? "." : ": \(detail)")) }
            return failure
        }
    }
}

/// What each installed command supports, asked once per version of its file.
public actor CLICapabilityCache {
    private struct Key: Hashable {
        var path: String
        var modified: Date?
        var size: Int?
    }

    private var known: [Key: CLICapabilities] = [:]
    private let run: CLIDetector.Run

    public init(run: @escaping CLIDetector.Run = { await CLIProcess.output(of: $0, limits: $1) }) {
        self.run = run
    }

    /// After "Detect again": a command can change behind a wrapper script that does not.
    public func forget() { known = [:] }

    func capabilities(of request: AssistantRunRequest, environment: [String: String], directory: String) async -> Result<CLICapabilities, AssistantFailure> {
        let values = try? URL(fileURLWithPath: request.executable).resolvingSymlinksInPath().resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = Key(path: request.executable, modified: values?.contentModificationDate, size: values?.fileSize)
        if let found = known[key] { return .success(found) }
        func ask(_ arguments: [String]) async -> Result<String, AssistantFailure> {
            let (outcome, text) = await run(CLICommand(executable: request.executable, arguments: arguments, environment: environment, directory: directory),
                                            CLIAssistantRunner.helpLimits)
            switch outcome.end {
            case .exited(0): return .success(text)
            case let .notStarted(reason): return .failure(.notRunnable(reason))
            case .timedOut: return .failure(.notRunnable("it did not answer “\(arguments.joined(separator: " "))” in time"))
            case .stopped: return .failure(.stopped)
            case let .signalled(number): return .failure(.crashed(signal: number))
            case .tooMuchOutput: return .failure(.tooMuchOutput)
            case let .exited(code):
                let detail = CLIText.plain(outcome.errorText, limit: 200)
                return .failure(.notRunnable("“\(arguments.joined(separator: " "))” failed (exit code \(code))" + (detail.isEmpty ? "" : ": " + detail)))
            }
        }
        var found: CLICapabilities
        switch request.provider {
        case .claude:
            switch await ask(["--help"]) {
            case let .success(help): found = CLICapabilities(help: help)
            case let .failure(failure): return .failure(failure)
            }
        case .codex:
            let help = await ask(["exec", "--help"])
            let features = await ask(["features", "list"])
            switch (help, features) {
            case let (.success(help), .success(features)): found = CLICapabilities(help: help, featureList: features)
            // Too old to list its features: `missing` says so.
            case let (.success(help), .failure(.notRunnable)): found = CLICapabilities(help: help)
            case let (.failure(failure), _), let (_, .failure(failure)): return .failure(failure)
            }
        }
        known[key] = found
        return .success(found)
    }
}
