import AppKit
import CcinnOpenRTBKit
import Foundation
import Testing
@testable import CcinnOpenRTB

@MainActor
@Suite("Assistant: quitting")
struct AssistantQuitTests {
    /// Nothing the app started outlives it: whatever it does with SIGTERM, it is gone when the app is.
    @Test func quittingEndsWhatRunsAtOnce() async throws {
        let commands = CLIRunningCommands()
        let (lines, output) = AsyncStream.makeStream(of: Data.self)
        let process = CLIProcess(CLICommand(executable: "/bin/sh", arguments: ["-c", "trap '' TERM; echo up; while :; do sleep 1; done"], environment: ["PATH": "/usr/bin:/bin"]),
                                 limits: CLILimits(time: .seconds(60)), running: commands) { output.yield($0) }
        async let outcome = process.run()
        for await _ in lines { break }
        let delegate = AppDelegate()
        delegate.commands = commands
        (delegate as any NSApplicationDelegate).applicationWillTerminate?(Notification(name: NSApplication.willTerminateNotification))
        #expect(await outcome.end == .signalled(SIGKILL))
        // What was about to run as the app quits does not outlive it either.
        let late = CLIProcess(CLICommand(executable: "/bin/sleep", arguments: ["600"]), limits: CLILimits(time: .seconds(60)), running: commands) { _ in }
        #expect(await late.run().end == .signalled(SIGKILL))
    }
}
