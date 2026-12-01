@testable import CcinnOpenRTBKit
import Darwin
import Foundation
import Testing

/// Made-up commands that stream, flood, hang, crash and refuse to end: none may block or crash the app, or outlive its run.
@Suite("Assistant: running a command", .serialized)
struct CLIProcessTests {
    let fake: FakeCLI

    init() throws { fake = try FakeCLI() }

    private func run(_ body: String, input: String = "", limits: CLILimits = CLILimits(time: .seconds(60)), interpreter: String = "#!/bin/sh\n") async throws -> (outcome: CLIOutcome, text: String) {
        let path = try fake.script("command", body, interpreter: interpreter)
        return await CLIProcess.output(of: CLICommand(executable: path, arguments: ["a b", "it's"], environment: ["PATH": "/usr/bin:/bin"],
                                                      directory: fake.root.path, input: Data(input.utf8)), limits: limits)
    }

    @Test func inputOutputArgumentsDirectoryAndEnvironmentArriveAsGiven() async throws {
        let (outcome, text) = try await run(#"printf '%s|%s|' "$1" "$2"; cat; printf '|%s|%s' "$(pwd -P)" "$(env | grep -c CLAUDE)""#, input: "in 你好")
        #expect(outcome.end == .exited(0))
        // The temporary folder is behind a link: /var is /private/var.
        #expect(text.replacingOccurrences(of: "|/private/", with: "|/") == "a b|it's|in 你好|\(fake.root.path)|0")
    }

    @Test func exitCodesSignalsAndErrorOutputAreReported() async throws {
        let (failed, _) = try await run("echo oops >&2; exit 7")
        #expect(failed.end == .exited(7))
        #expect(failed.errorText == "oops\n")
        let (crashed, _) = try await run("kill -SEGV $$")
        #expect(crashed.end == .signalled(SIGSEGV))
    }

    @Test func aPathThatDoesNotRunSaysWhy() async throws {
        let missing = await CLIProcess.output(of: CLICommand(executable: fake.path("nothing")))
        guard case .notStarted = missing.outcome.end else { Issue.record("started nothing"); return }
        let plain = try fake.script("plain", "echo hi", executable: false)
        let refused = await CLIProcess.output(of: CLICommand(executable: plain))
        #expect(refused.outcome.end == .notStarted("it is not executable"))
        let lost = try fake.script("lost", "echo hi", interpreter: "#!/no/such/interpreter\n")
        guard case .notStarted = await CLIProcess.output(of: CLICommand(executable: lost)).outcome.end else { Issue.record("ran without its interpreter"); return }
        let nul = await CLIProcess.output(of: CLICommand(executable: "/bin/echo", arguments: ["a\0b"]))
        #expect(nul.outcome.end == .notStarted("an argument has a NUL byte"))
    }

    /// The pipe holds 64 KB: a command that writes before it reads, and one that never reads, must both end.
    @Test func noPipeDeadlockWhicheverSideIsSlow() async throws {
        let input = String(repeating: "x", count: 3_000_000)
        let (echoed, text) = try await run("head -c 2000000 /dev/zero | tr '\\0' 'y'; cat | wc -c", input: input)
        #expect(echoed.end == .exited(0))
        #expect(text.hasSuffix("3000000\n"))
        let (unread, _) = try await run("exec <&-; echo done", input: input)
        #expect(unread.end == .exited(0))
        let (noisy, _) = try await run("head -c 3000000 /dev/zero >&2; echo end")
        #expect(noisy.end == .exited(0))
        #expect(noisy.errorText.utf8.count <= 64 << 10)
    }

    @Test func fiftyMegabytesEndItAndAreNotKept() async throws {
        let seen = Counter()
        let path = try fake.script("flood", "head -c 52428800 /dev/zero; sleep 60")
        let outcome = await CLIProcess.run(CLICommand(executable: path, environment: ["PATH": "/usr/bin:/bin"]),
                                           limits: CLILimits(time: .seconds(60), outputBytes: 1 << 20)) { seen.add($0.count) }
        #expect(outcome.end == .tooMuchOutput)
        #expect(seen.count == 1 << 20)
        let (read, text) = try await run("head -c 8000000 /dev/zero | tr '\\0' 'z'")
        #expect(read.end == .exited(0))
        #expect(text.count == 8_000_000)
    }

    @Test func aHungCommandEndsAtItsTimeLimit() async throws {
        let (outcome, text) = try await run("echo started; sleep 600", limits: CLILimits(time: .milliseconds(300), grace: .milliseconds(200)))
        #expect(outcome.end == .timedOut)
        #expect(text == "started\n" || text.isEmpty)
    }

    @Test func stopEndsTheWholeGroupAndLeavesNoZombie() async throws {
        let path = try fake.script("group", """
        sleep 600 & echo $! > "\(fake.path("child"))"
        (sleep 600 & echo $! > "\(fake.path("grandchild"))"; wait) &
        echo $$ > "\(fake.path("leader"))"
        wait
        """)
        let process = CLIProcess(CLICommand(executable: path, environment: ["PATH": "/usr/bin:/bin"]), limits: CLILimits(time: .seconds(60), grace: .seconds(30))) { _ in }
        async let running = process.run()
        let fake = fake
        // A file is there before what is written to it.
        @Sendable func pids() -> [pid_t] {
            ["leader", "child", "grandchild"].compactMap { name in fake.read(name).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
        }
        #expect(await settles { pids().count == 3 })
        let started = pids()
        process.stop()
        #expect(await running.end == .stopped)
        // Reaped (the leader) or gone (its children, reaped by launchd).
        #expect(await settles { started.allSatisfy { !processExists($0) } })
    }

    @Test func aCommandThatIgnoresSIGTERMIsKilled() async throws {
        let path = try fake.script("stubborn", """
        trap '' TERM
        echo $$ > "\(fake.path("leader"))"
        while :; do sleep 1; done
        """)
        let process = CLIProcess(CLICommand(executable: path, environment: ["PATH": "/usr/bin:/bin"]), limits: CLILimits(time: .seconds(60), grace: .milliseconds(200))) { _ in }
        async let running = process.run()
        let fake = fake
        #expect(await settles { fake.read("leader")?.isEmpty == false })
        process.stop()
        #expect(await running.end == .stopped)
    }

    @Test func cancellingTheTaskStopsIt() async throws {
        let path = try fake.script("slow", "echo $$ > \"\(fake.path("leader"))\"; sleep 600")
        let task = Task { await CLIProcess.output(of: CLICommand(executable: path, environment: ["PATH": "/usr/bin:/bin"]), limits: CLILimits(time: .seconds(60), grace: .milliseconds(200))).outcome }
        let fake = fake
        #expect(await settles { fake.read("leader")?.isEmpty == false })
        task.cancel()
        #expect(await task.value.end == .stopped)
        // Cancelled before it started: nothing is started at all.
        let never = try fake.script("never", "touch \"\(fake.path("touched"))\"")
        let early = Task {
            while !Task.isCancelled { await Task.yield() }
            return await CLIProcess.output(of: CLICommand(executable: never)).outcome
        }
        early.cancel()
        #expect(await early.value.end == .stopped)
        #expect(fake.read("touched") == nil)
    }

    /// A process that left the group and holds the output open cannot keep the run from ending.
    @Test func anOutputHeldOpenByAnotherProcessDoesNotHoldTheRun() async throws {
        let clock = ContinuousClock()
        let started = clock.now
        let (outcome, text) = try await run("perl -e 'use POSIX; if (!fork) { POSIX::setsid(); sleep 20; }' ; echo answer",
                                            limits: CLILimits(time: .seconds(60), drain: .milliseconds(300)))
        #expect(outcome.end == .exited(0))
        #expect(text == "answer\n")
        #expect(clock.now - started < .seconds(18))
    }

    @Test func aWrapperThatExecsAndOneThatCallsBothWork() async throws {
        let real = try fake.script("real one", "cat; echo \" from $1\"")
        let wrapper = try fake.script("wrapper", "exec \"$(dirname \"$0\")/real one\" \"$@\"")
        let caller = try fake.script("caller", "\"$(dirname \"$0\")/real one\" \"$@\"")
        for path in [real, wrapper, caller] {
            let (outcome, text) = await CLIProcess.output(of: CLICommand(executable: path, arguments: ["me"], environment: ["PATH": "/usr/bin:/bin"], input: Data("hi".utf8)))
            #expect(outcome.end == .exited(0))
            #expect(text == "hi from me\n")
        }
    }

    /// A command that ends by itself takes what it left in its group with it.
    @Test func whatACommandLeavesRunningEndsWithIt() async throws {
        let (outcome, text) = try await run("sleep 600 >/dev/null 2>&1 & echo $! > \"\(fake.path("child"))\"; echo answer")
        #expect(outcome.end == .exited(0))
        #expect(text == "answer\n")
        let child = try #require(fake.read("child").flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        #expect(await settles(.seconds(30)) { !processExists(child) })
    }

    @Test func quittingEndsWhatRuns() async throws {
        let path = try fake.script("stubborn", "trap '' TERM; echo $$ > \"\(fake.path("leader"))\"; while :; do sleep 1; done")
        let commands = CLIRunningCommands()
        let process = CLIProcess(CLICommand(executable: path, environment: ["PATH": "/usr/bin:/bin"]), limits: CLILimits(time: .seconds(60)), running: commands) { _ in }
        async let running = process.run()
        let fake = fake
        #expect(await settles { fake.read("leader")?.isEmpty == false })
        commands.endAll()
        #expect(await running.end == .signalled(SIGKILL))
        commands.endAll()
    }

    @Test func manyRunsAtOnceAllEnd() async throws {
        let path = try fake.script("echo", "cat")
        let ended = await withTaskGroup(of: Bool.self) { group in
            for number in 0..<24 {
                group.addTask {
                    let (outcome, text) = await CLIProcess.output(of: CLICommand(executable: path, environment: ["PATH": "/usr/bin:/bin"], input: Data("n\(number)".utf8)))
                    return outcome.end == .exited(0) && text == "n\(number)"
                }
            }
            return await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        #expect(ended == 24)
    }
}

@Suite("Assistant: the folder of a run")
struct CLIWorkspaceTests {
    let fake: FakeCLI

    init() throws { fake = try FakeCLI() }

    @Test func eachRunHasItsOwnEmptyFolderAndLeavesNothing() throws {
        let first = try CLIWorkspace.make(in: fake.workspaces)
        let second = try CLIWorkspace.make(in: fake.workspaces)
        #expect(first.workingDirectory != second.workingDirectory)
        let file = try first.write("instructions", named: "instructions.md")
        #expect(try FileManager.default.contentsOfDirectory(atPath: first.workingDirectory.path).isEmpty)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.attributesOfItem(atPath: first.workingDirectory.path)[.posixPermissions] as? Int == 0o700)
        first.remove()
        second.remove()
        #expect(try FileManager.default.contentsOfDirectory(atPath: fake.workspaces.path).isEmpty)
    }

    @Test func aFolderIsUsedAgainEmptied() throws {
        let first = try CLIWorkspace.make(in: fake.workspaces)
        let folder = first.workingDirectory
        first.remove()
        // What a killed run left.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("left".utf8).write(to: folder.appendingPathComponent("left.txt"))
        let again = try CLIWorkspace.make(in: fake.workspaces)
        #expect(again.workingDirectory == folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        again.remove()
    }

    @Test func aSweepRemovesWhatAKilledAppLeftAndNotWhatIsInUse() throws {
        let used = try CLIWorkspace.make(in: fake.workspaces)
        let left = fake.workspaces.appendingPathComponent("run-9/empty", isDirectory: true)
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        #expect(CLIWorkspace.sweep(fake.workspaces) == 1)
        #expect(!FileManager.default.fileExists(atPath: left.path))
        #expect(FileManager.default.fileExists(atPath: used.workingDirectory.path))
        used.remove()
        #expect(CLIWorkspace.sweep(fake.workspaces) == 0)
        #expect(!FileManager.default.fileExists(atPath: fake.workspaces.path))
    }

    @Test func aLinkInItsPlaceIsNotFollowed() throws {
        let elsewhere = fake.root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: elsewhere.appendingPathComponent("keep.txt"))
        try FileManager.default.createDirectory(at: fake.workspaces, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fake.workspaces.appendingPathComponent("run-0"), withDestinationURL: elsewhere)
        let made = try CLIWorkspace.make(in: fake.workspaces)
        #expect(made.workingDirectory.path.contains("run-1"))
        CLIWorkspace.sweep(fake.workspaces)
        #expect(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("keep.txt").path))
        made.remove()
    }
}
