import Darwin
import Foundation

/// Where a command is, and whether it answers.
public struct DetectedCLI: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        /// The login shell's `command -v`, or its PATH.
        case loginShell
        /// A folder installers use, which the shell does not look in.
        case wellKnown
        /// The user chose it.
        case manual
    }

    public var provider: AssistantProvider
    public var path: String
    public var source: Source
    /// `2.1.333`; `nil`: it did not say.
    public var version: String?
    /// Why it cannot be used; `nil`: it can.
    public var problem: String?

    public init(provider: AssistantProvider, path: String, source: Source, version: String? = nil, problem: String? = nil) {
        self.provider = provider
        self.path = path
        self.source = source
        self.version = version
        self.problem = problem
    }

    public var isUsable: Bool { problem == nil }
}

/// Finds the commands the way the user's shell does: the login shell's `command -v`, then its PATH, then the folders
/// installers use. Runs programs, so never in Offline; each with a time limit, off the main actor.
public struct CLIDetector: Sendable {
    /// Runs a program and returns how it ended and what it wrote.
    public typealias Run = @Sendable (CLICommand, CLILimits) async -> (outcome: CLIOutcome, text: String)

    static let shellLimits = CLILimits(time: .seconds(10), outputBytes: 1 << 20)
    static let versionLimits = CLILimits(time: .seconds(15), outputBytes: 1 << 20)

    private static let marker = "ccinn-a5d1c0e8"

    let home: String
    let shell: String
    let appEnvironment: [String: String]
    let run: Run

    public init(home: String = NSHomeDirectory(), shell: String = CLIDetector.userShell(),
                appEnvironment: [String: String] = ProcessInfo.processInfo.environment,
                run: @escaping Run = { await CLIProcess.output(of: $0, limits: $1) }) {
        self.home = home
        self.shell = shell
        self.appEnvironment = appEnvironment
        self.run = run
    }

    /// The same, asking right before every program whether it may be started: one that may not is as if it could not be.
    public func permitted(by permit: @escaping @Sendable () async -> Bool) -> CLIDetector {
        CLIDetector(home: home, shell: shell, appEnvironment: appEnvironment) { [run] command, limits in
            guard await permit() else { return (CLIOutcome(end: .notStarted("the search was ended"), outputBytes: 0, errorText: ""), "") }
            return await run(command, limits)
        }
    }

    /// The shell of the user's account (not `$SHELL`, which a parent process may have changed).
    public static func userShell() -> String {
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return "/bin/zsh" }
        let path = String(cString: shell)
        return path.isEmpty ? "/bin/zsh" : path
    }

    // MARK: The login shell

    /// What the login shell exports and finds. A shell that keeps its PATH in the interactive start-up file is asked again as
    /// an interactive one for what it did not find.
    public func loginShell() async -> LoginShellEnvironment {
        let first = await ask(interactive: false) ?? LoginShellEnvironment()
        if AssistantProvider.allCases.allSatisfy({ path(of: $0, in: first) != nil }) { return first }
        guard let second = await ask(interactive: true) else { return first }
        // What both say, the first counts.
        return LoginShellEnvironment(path: first.path + second.path.filter { !first.path.contains($0) },
                                     variables: first.variables.merging(second.variables) { first, _ in first },
                                     commands: first.commands.merging(second.commands) { first, _ in first })
    }

    private func ask(interactive: Bool) async -> LoginShellEnvironment? {
        let known = ["zsh", "bash", "sh", "dash", "ksh", "fish"]
        let name = (shell as NSString).lastPathComponent
        let command = CLICommand(executable: known.contains(name) ? shell : "/bin/zsh", arguments: (interactive ? ["-i"] : []) + ["-l", "-c", Self.script],
                                 environment: CLIEnvironment.identity(app: appEnvironment).merging(["TERM": "dumb", "PATH": CLIEnvironment.systemPath.joined(separator: ":")]) { $1 },
                                 directory: home)
        let (outcome, text) = await run(command, Self.shellLimits)
        if case .notStarted = outcome.end { return nil }
        return Self.parse(text)
    }

    /// Says, between markers (a start-up file may write anything), what `command -v` finds and the environment.
    static var script: String {
        let found = AssistantProvider.allCases.map { "printf '\\n\(marker):\($0.command)\\n'; command -v \($0.command); " }.joined()
        return found + "printf '\\n\(marker):env\\n'; /usr/bin/env -0; printf '\\n\(marker):end\\n'"
    }

    static func parse(_ text: String) -> LoginShellEnvironment? {
        guard let start = text.range(of: "\n\(marker):env\n"), let end = text.range(of: "\n\(marker):end\n", range: start.upperBound..<text.endIndex) else { return nil }
        var result = LoginShellEnvironment()
        for pair in text[start.upperBound..<end.lowerBound].split(separator: "\0") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty else { continue }
            result.variables[String(parts[0])] = String(parts[1])
        }
        result.path = (result.variables["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        for provider in AssistantProvider.allCases {
            guard let section = text.range(of: "\n\(marker):\(provider.command)\n") else { continue }
            let answer = text[section.upperBound...].prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
            if answer.hasPrefix("/") { result.commands[provider.command] = answer }
        }
        return result
    }

    // MARK: Paths

    /// Where `provider`'s command is; `nil`: nowhere.
    public func detect(_ provider: AssistantProvider, shell: LoginShellEnvironment) async -> DetectedCLI? {
        if let path = path(of: provider, in: shell) { return await check(path, provider: provider, source: .loginShell, shell: shell) }
        guard let path = wellKnownPaths(provider).first(where: Self.isExecutableFile) else { return nil }
        return await check(path, provider: provider, source: .wellKnown, shell: shell)
    }

    private func path(of provider: AssistantProvider, in shell: LoginShellEnvironment) -> String? {
        // An alias or a function is not a file: then the PATH is searched, as the shell would without it.
        if let path = shell.commands[provider.command], Self.isExecutableFile(path) { return path }
        return shell.path.map { $0 + "/" + provider.command }.first(where: Self.isExecutableFile)
    }

    /// The folders installers use: the user's own, the CLI's local install, Homebrew, and the global folders of npm, Bun,
    /// Volta, nvm (newest first) and fnm.
    func wellKnownPaths(_ provider: AssistantProvider) -> [String] {
        let folders = ["/bin", "/.local/bin", "/.claude/local", "/.codex/bin", "/.npm-global/bin", "/.npm-packages/bin", "/.bun/bin", "/.volta/bin",
                       "/Library/pnpm"].map { home + $0 }
            + ["/opt/homebrew/bin", "/usr/local/bin"] + versions(home + "/.nvm/versions/node", suffix: "/bin")
            + versions(home + "/.local/share/fnm/node-versions", suffix: "/installation/bin")
            + versions(home + "/Library/Application Support/fnm/node-versions", suffix: "/installation/bin")
        return folders.map { $0 + "/" + provider.command }
    }

    private func versions(_ folder: String, suffix: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.sorted { $0.compare($1, options: .numeric) == .orderedDescending }.prefix(20).map { folder + "/" + $0 + suffix }
    }

    static func isExecutableFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    /// `~` and a leading or trailing space, as typed.
    public static func expanded(_ path: String, home: String = NSHomeDirectory()) -> String {
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "~" { return home }
        return path.hasPrefix("~/") ? home + path.dropFirst(1) : path
    }

    // MARK: Checks

    /// Runs `path --version`.
    public func check(_ path: String, provider: AssistantProvider, source: DetectedCLI.Source, shell: LoginShellEnvironment) async -> DetectedCLI {
        var detected = DetectedCLI(provider: provider, path: path, source: source)
        guard path.hasPrefix("/") else { return detected.with(problem: "A full path is needed, such as /opt/homebrew/bin/\(provider.command).") }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return detected.with(problem: "There is no file at this path.") }
        guard !isDirectory.boolValue else { return detected.with(problem: "This is a folder, not a command.") }
        guard FileManager.default.isExecutableFile(atPath: path) else { return detected.with(problem: "This file is not executable.") }
        let (outcome, text) = await run(CLICommand(executable: path, arguments: ["--version"],
                                                   environment: CLIEnvironment.variables(for: provider, executable: path, shell: shell, app: appEnvironment),
                                                   directory: NSTemporaryDirectory()), Self.versionLimits)
        switch outcome.end {
        case .exited(0):
            detected.version = Self.version(in: text)
            return detected.version == nil ? detected.with(problem: "It did not say its version: it may be another program of this name.") : detected
        case let .exited(code): return detected.with(problem: "It failed (exit code \(code))\(Self.because(outcome.errorText)).")
        case let .signalled(number): return detected.with(problem: "It crashed (signal \(number)).")
        case .timedOut: return detected.with(problem: "It did not answer within \(Self.versionLimits.time.components.seconds) s.")
        case .stopped: return detected.with(problem: "The check was stopped.")
        case .tooMuchOutput: return detected.with(problem: "It wrote far more than a version: it may be another program of this name.")
        case let .notStarted(reason): return detected.with(problem: "It could not be started: \(reason).")
        }
    }

    static func version(in text: String) -> String? {
        text.firstMatch(of: /[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,8}(?:-[0-9A-Za-z.]{1,20})?/).map { String($0.output) }
    }

    private static func because(_ errorText: String) -> String {
        let line = CLIText.plain(errorText, limit: 200)
        return line.isEmpty ? "" : ": " + line
    }
}

private extension DetectedCLI {
    func with(problem: String) -> DetectedCLI {
        var copy = self
        copy.problem = problem
        return copy
    }
}

/// Text a command wrote, made safe to show: no terminal codes, no control characters, one bounded line.
public enum CLIText {
    /// At most `bytes` of `text`, at a character's end.
    public static func bounded(_ text: String, _ bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var end = text.utf8.index(text.startIndex, offsetBy: max(0, bytes))
        while end > text.startIndex, end.samePosition(in: text.unicodeScalars) == nil { end = text.utf8.index(before: end) }
        return String(text[..<end]) + "…"
    }

    public static func plain(_ text: String, limit: Int) -> String {
        let withoutCodes = text.prefix(limit * 8).replacing(/\u{1B}\[[0-9;?]*[ -\/]*[@-~]/, with: "")
        var result = ""
        var count = 0
        var pendingSpace = false
        for scalar in withoutCodes.unicodeScalars {
            let isSpace = scalar.properties.isWhitespace || scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
            if isSpace {
                pendingSpace = !result.isEmpty
                continue
            }
            if pendingSpace { result += " " }
            pendingSpace = false
            result.unicodeScalars.append(scalar)
            count += 1
            if count >= limit { return result + "…" }
        }
        return result
    }
}
