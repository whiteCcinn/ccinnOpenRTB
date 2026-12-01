import Darwin
import Foundation

/// A program to run: an executable path (never a shell line), its arguments, its whole environment and what it reads.
public struct CLICommand: Sendable, Equatable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
    /// The directory it starts in; `nil`: the app's own.
    public var directory: String?
    /// Its standard input.
    public var input: Data

    public init(executable: String, arguments: [String] = [], environment: [String: String] = [:], directory: String? = nil, input: Data = Data()) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.directory = directory
        self.input = input
    }
}

/// How long a command may run and how much it may write.
public struct CLILimits: Sendable, Equatable {
    public var time: Duration
    /// Standard output beyond this ends the command.
    public var outputBytes: Int
    /// The newest standard error that is kept.
    public var errorBytes: Int
    /// Between asking the command to end (SIGTERM) and ending it (SIGKILL).
    public var grace: Duration
    /// How long the output may stay open after the command ended (a process that left its group holds it).
    public var drain: Duration

    public init(time: Duration = .seconds(120), outputBytes: Int = 16 << 20, errorBytes: Int = 64 << 10, grace: Duration = .seconds(2),
                drain: Duration = .seconds(1)) {
        self.time = time
        self.outputBytes = outputBytes
        self.errorBytes = errorBytes
        self.grace = grace
        self.drain = drain
    }
}

/// How a command ended.
public struct CLIOutcome: Sendable, Equatable {
    public enum End: Sendable, Equatable {
        case exited(Int32)
        case signalled(Int32)
        /// Ended by the app: `stop()`, its time limit, its output limit.
        case stopped
        case timedOut
        case tooMuchOutput
        /// It never started.
        case notStarted(String)
    }

    public var end: End
    public var outputBytes: Int
    /// The newest standard error.
    public var errorText: String

    public init(end: End, outputBytes: Int, errorText: String) {
        self.end = end
        self.outputBytes = outputBytes
        self.errorText = errorText
    }
}

/// The commands that run: ended together when the app quits (a process group of its own outlives the app otherwise).
public final class CLIRunningCommands: @unchecked Sendable {
    public static let shared = CLIRunningCommands()

    private let lock = NSLock()
    private var running: [ObjectIdentifier: CLIProcess] = [:]
    private var hasEnded = false

    public init() {}

    /// A command that started as the app quits ends at once, too.
    func add(_ process: CLIProcess) {
        let isLate = lock.withLock {
            running[ObjectIdentifier(process)] = process
            return hasEnded
        }
        if isLate { process.kill() }
    }

    func remove(_ process: CLIProcess) { lock.withLock { running[ObjectIdentifier(process)] = nil } }

    /// Ends every command and its group, now, and what still starts: the app quits.
    public func endAll() {
        let commands = lock.withLock {
            hasEnded = true
            return Array(running.values)
        }
        for process in commands { process.kill() }
    }
}

/// Runs one program in a process group of its own, so `stop()` ends it and everything it started.
///
/// - Nothing blocks a caller: output is read and input written on a private queue without blocking; one short-lived thread
///   waits for the process, so none is left behind as a zombie.
/// - Both outputs are always drained, so a chatty program never blocks on a full pipe.
/// - The group is signalled only while its leader has not been reaped: its number cannot be another process's.
public final class CLIProcess: @unchecked Sendable {
    private static let chunk = 64 << 10
    /// Reads per wake-up, so one stream cannot starve the other.
    private static let readsPerWake = 8

    private let command: CLICommand
    private let limits: CLILimits
    private let onOutput: @Sendable (Data) -> Void
    private let running: CLIRunningCommands
    private let queue = DispatchQueue(label: "ccinn.assistant.cli")
    /// Guards `pid` and `isReaped` (the waiting thread and the queue).
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var isReaped = false

    // On `queue`.
    private var completion: (@Sendable (CLIOutcome) -> Void)?
    private var forcedEnd: CLIOutcome.End?
    private var naturalEnd: CLIOutcome.End?
    private var hasStarted = false
    private var outputBytes = 0
    private var errorTail = Data()
    private var readers: [Int32: any DispatchSourceRead] = [:]
    private var writer: (any DispatchSourceWrite)?
    private var written = 0
    private var timers: [any DispatchSourceTimer] = []

    /// - Parameter onOutput: standard output as it comes, in order, on a private queue.
    public init(_ command: CLICommand, limits: CLILimits = CLILimits(), running: CLIRunningCommands = .shared,
                onOutput: @escaping @Sendable (Data) -> Void) {
        self.command = command
        self.limits = limits
        self.running = running
        self.onOutput = onOutput
    }

    /// Runs the command to its end. Cancelling the task stops it.
    public static func run(_ command: CLICommand, limits: CLILimits = CLILimits(), onOutput: @escaping @Sendable (Data) -> Void) async -> CLIOutcome {
        await CLIProcess(command, limits: limits, onOutput: onOutput).run()
    }

    /// Runs the command to its end and returns its (bounded) output as text.
    public static func output(of command: CLICommand, limits: CLILimits = CLILimits()) async -> (outcome: CLIOutcome, text: String) {
        let collected = CollectedOutput()
        let outcome = await run(command, limits: limits) { collected.append($0) }
        return (outcome, collected.text)
    }

    public func run() async -> CLIOutcome {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { self.start { continuation.resume(returning: $0) } }
            }
        } onCancel: {
            stop()
        }
    }

    /// Ends the command and everything in its group.
    public func stop() {
        queue.async { self.terminate(.stopped) }
    }

    // MARK: Start

    private func start(_ completion: @escaping @Sendable (CLIOutcome) -> Void) {
        guard !hasStarted else { return }
        hasStarted = true
        self.completion = completion
        // Stopped before it started.
        if let forcedEnd {
            finish(forcedEnd)
            return
        }
        guard let pipes = CLIPipes() else {
            finish(.notStarted("the app has no file descriptors left"))
            return
        }
        let spawned = Self.spawn(command, pipes: pipes)
        pipes.closeChildEnds()
        guard let child = spawned.pid else {
            pipes.closeParentEnds()
            finish(.notStarted(spawned.problem))
            return
        }
        lock.withLock { pid = child }
        running.add(self)
        read(pipes.output, isError: false)
        read(pipes.error, isError: true)
        write(to: pipes.input)
        after(limits.time) { [weak self] in self?.terminate(.timedOut) }
        waitForEnd(of: child)
    }

    private static func spawn(_ command: CLICommand, pipes: CLIPipes) -> (pid: pid_t?, problem: String) {
        let arguments = [command.executable] + command.arguments
        guard (arguments + command.environment.flatMap { [$0.key, $0.value] }).allSatisfy({ !$0.utf8.contains(0) }) else {
            return (nil, "an argument has a NUL byte")
        }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return (nil, "out of memory") }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { return (nil, "out of memory") }
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_adddup2(&actions, pipes.childInput, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, pipes.childOutput, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, pipes.childError, STDERR_FILENO)
        if let directory = command.directory { posix_spawn_file_actions_addchdir_np(&actions, directory) }
        // The app's signal handling is not the command's.
        var defaults = sigset_t()
        sigfillset(&defaults)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setpgroup(&attributes, 0)
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        posix_spawnattr_setflags(&attributes, Int16(truncatingIfNeeded: flags))

        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = command.environment.sorted { $0.key < $1.key }.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { for pointer in argv + envp { free(pointer) } }
        var child: pid_t = 0
        let result = posix_spawn(&child, command.executable, &actions, &attributes, &argv, &envp)
        guard result == 0, child > 0 else { return (nil, reason(result)) }
        return (child, "")
    }

    private static func reason(_ code: Int32) -> String {
        switch code {
        case ENOENT: "there is no such file, or the program its first line names is missing"
        case EACCES, EPERM: "it is not executable"
        case ENOEXEC: "it is not a program this Mac can run"
        case E2BIG: "its arguments are too long"
        default: String(cString: strerror(code)).lowercased()
        }
    }

    // MARK: Input and output

    private func read(_ descriptor: Int32, isError: Bool) {
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        readers[descriptor] = source
        source.setEventHandler { [weak self] in self?.drain(descriptor, isError: isError) }
        source.setCancelHandler { _ = Darwin.close(descriptor) }
        source.resume()
    }

    private func drain(_ descriptor: Int32, isError: Bool) {
        guard readers[descriptor] != nil else { return }
        var buffer = [UInt8](repeating: 0, count: Self.chunk)
        for _ in 0..<Self.readsPerWake {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count > 0 {
                received(Data(buffer[0..<count]), isError: isError)
                continue
            }
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN { return }
            readers.removeValue(forKey: descriptor)?.cancel()
            finishIfDone()
            return
        }
    }

    private func received(_ data: Data, isError: Bool) {
        if isError {
            errorTail.append(data)
            if errorTail.count > limits.errorBytes { errorTail = Data(errorTail.suffix(limits.errorBytes)) }
            return
        }
        // What comes after the app ended it is read and dropped.
        guard forcedEnd == nil else { return }
        let room = limits.outputBytes - outputBytes
        outputBytes += data.count
        if room > 0 { onOutput(data.count <= room ? data : Data(data.prefix(room))) }
        if outputBytes > limits.outputBytes { terminate(.tooMuchOutput) }
    }

    private func write(to descriptor: Int32) {
        guard !command.input.isEmpty else {
            _ = Darwin.close(descriptor)
            return
        }
        let source = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: queue)
        writer = source
        source.setEventHandler { [weak self] in self?.writeMore(to: descriptor) }
        source.setCancelHandler { _ = Darwin.close(descriptor) }
        source.resume()
    }

    private func writeMore(to descriptor: Int32) {
        guard writer != nil else { return }
        let count = command.input.withUnsafeBytes { bytes -> Int in
            guard let base = bytes.baseAddress, written < bytes.count else { return 0 }
            return Darwin.write(descriptor, base + written, min(Self.chunk, bytes.count - written))
        }
        if count > 0 { written += count }
        let failed = count < 0 && errno != EAGAIN && errno != EINTR
        if failed || written >= command.input.count { endInput() }
    }

    private func endInput() {
        writer?.cancel()
        writer = nil
    }

    // MARK: End

    private func terminate(_ end: CLIOutcome.End) {
        guard forcedEnd == nil, naturalEnd == nil else { return }
        forcedEnd = end
        guard completion != nil else { return }
        signal(SIGTERM)
        after(limits.grace) { [weak self] in self?.signal(SIGKILL) }
    }

    /// Ends the group without asking it first.
    func kill() { signal(SIGKILL) }

    private func signal(_ number: Int32) {
        lock.withLock {
            guard pid > 0, !isReaped else { return }
            _ = killpg(pid, number)
        }
    }

    /// A thread of its own: `waitid` blocks until the process ends, however it ends.
    private func waitForEnd(of child: pid_t) {
        let thread = Thread { [self] in
            var info = siginfo_t()
            // The leader stays a zombie here, so its group's number is still its own while the rest of the group is ended.
            while waitid(P_PID, id_t(child), &info, WEXITED | WNOWAIT) == -1, errno == EINTR {}
            var status: Int32 = 0
            lock.withLock {
                _ = killpg(child, SIGKILL)
                while waitpid(child, &status, 0) == -1, errno == EINTR {}
                isReaped = true
            }
            let number = status & 0x7F
            let end: CLIOutcome.End = number == 0 ? .exited((status >> 8) & 0xFF) : .signalled(number)
            queue.async { self.ended(end) }
        }
        thread.name = "ccinn.assistant.cli.wait"
        thread.start()
    }

    private func ended(_ end: CLIOutcome.End) {
        naturalEnd = end
        endInput()
        finishIfDone()
        after(limits.drain) { [weak self] in
            guard let self else { return }
            for reader in readers.values { reader.cancel() }
            readers = [:]
            finishIfDone()
        }
    }

    private func finishIfDone() {
        guard let naturalEnd, readers.isEmpty else { return }
        finish(forcedEnd ?? naturalEnd)
    }

    private func finish(_ end: CLIOutcome.End) {
        guard let completion else { return }
        self.completion = nil
        running.remove(self)
        for timer in timers { timer.cancel() }
        timers = []
        endInput()
        completion(CLIOutcome(end: end, outputBytes: outputBytes, errorText: String(decoding: errorTail, as: UTF8.self)))
    }

    private func after(_ duration: Duration, _ action: @escaping @Sendable () -> Void) {
        guard completion != nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let (seconds, attoseconds) = duration.components
        timer.schedule(deadline: .now() + max(0, Double(seconds) + Double(attoseconds) / 1e18))
        timer.setEventHandler(handler: action)
        timers.append(timer)
        timer.resume()
    }
}

/// The three pipes of a command. The app's ends never block it, and a write to a command that stopped reading is an error,
/// not a signal.
private struct CLIPipes {
    let childInput, input: Int32
    let output, childOutput: Int32
    let error, childError: Int32

    init?() {
        var opened: [Int32] = []
        for _ in 0..<3 {
            var pair: [Int32] = [-1, -1]
            guard pipe(&pair) == 0 else {
                for descriptor in opened { _ = Darwin.close(descriptor) }
                return nil
            }
            opened += pair
        }
        (childInput, input, output, childOutput, error, childError) = (opened[0], opened[1], opened[2], opened[3], opened[4], opened[5])
        for descriptor in opened { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }
        for descriptor in [input, output, error] { _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK) }
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
    }

    func closeChildEnds() {
        for descriptor in [childInput, childOutput, childError] { _ = Darwin.close(descriptor) }
    }

    func closeParentEnds() {
        for descriptor in [input, output, error] { _ = Darwin.close(descriptor) }
    }
}

/// Output gathered on one queue and read after the command ended.
private final class CollectedOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ next: Data) { lock.withLock { data.append(next) } }
    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
