import CcinnOpenRTBKit
import Foundation
import os
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// Answers questions by a script instead of a command, and remembers what it was asked.
final class FakeAssistantRunner: AssistantRunning {
    private struct State {
        var requests: [AssistantRunRequest] = []
        var answers: [[AssistantEvent]] = []
        var holds = false
        var ended = 0
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    var requests: [AssistantRunRequest] { state.withLockUnchecked { $0.requests } }
    /// Streams that were ended before they finished.
    var ended: Int { state.withLockUnchecked { $0.ended } }

    /// The next question is answered so (else with "Fine.").
    func answer(_ events: [AssistantEvent]) { state.withLockUnchecked { $0.answers.append(events) } }
    /// The answers stay open after their events.
    func hold(_ holds: Bool = true) { state.withLockUnchecked { $0.holds = holds } }

    func run(_ request: AssistantRunRequest) -> AsyncStream<AssistantEvent> {
        let (events, holds) = state.withLockUnchecked { state -> ([AssistantEvent], Bool) in
            state.requests.append(request)
            return (state.answers.isEmpty ? [.text("Fine."), .finished] : state.answers.removeFirst(), state.holds)
        }
        return AsyncStream { continuation in
            continuation.onTermination = { [state] reason in
                if case .cancelled = reason { state.withLockUnchecked { $0.ended += 1 } }
            }
            for event in events { continuation.yield(event) }
            if !holds { continuation.finish() }
        }
    }
}

/// An assistant with made-up commands, answers, settings and history: nothing of the user's is read or written.
@MainActor
final class AssistantHarness {
    let acceptance: AcceptanceSession
    let runner = FakeAssistantRunner()
    let settings: AssistantSettings
    let engine: AssistantEngine
    let library: AssistantLibrary
    let model: AssistantModel
    let folder: URL
    /// Programs the detector ran.
    let programs = ProgramLog()
    private let suite: String

    var session: AdSession { acceptance.session }

    final class ProgramLog: Sendable {
        private let list = OSAllocatedUnfairLock(initialState: [String]())
        var executables: [String] { list.withLock { $0 } }
        func add(_ path: String) { list.withLock { $0.append(path) } }

        private let holds = OSAllocatedUnfairLock(initialState: false)
        /// Programs that run do not end.
        func hold(_ holds: Bool = true) { self.holds.withLock { $0 = holds } }
        func waitWhileHeld() async {
            while holds.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }

    /// - Parameter version: what the command says to `--version`; `nil`: there is no command.
    init(version: String? = "2.1.333 (Claude Code)", transport: any HTTPTransport = CountingTransport()) throws {
        acceptance = AcceptanceSession(transport: transport)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ccinn-assistant-\(UUID().uuidString)", isDirectory: true)
        let bin = folder.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        if version != nil {
            for provider in AssistantProvider.allCases {
                let file = bin.appendingPathComponent(provider.command)
                try Data("#!/bin/sh\nexit 1\n".utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
        }
        suite = "ccinn.assistant.tests.\(UUID().uuidString)"
        settings = AssistantSettings(defaults: try #require(UserDefaults(suiteName: suite)))
        let programs = programs
        // The login shell and `--version`, answered without starting anything.
        let detector = CLIDetector(home: folder.path, shell: "/bin/zsh", appEnvironment: [:]) { command, _ in
            programs.add(command.executable)
            await programs.waitWhileHeld()
            let text = command.arguments == ["--version"] ? version ?? "" : "\nccinn-a5d1c0e8:env\nPATH=\(bin.path)\0\nccinn-a5d1c0e8:end\n"
            return (CLIOutcome(end: .exited(0), outputBytes: 0, errorText: ""), text)
        }
        engine = AssistantEngine(settings: settings, detector: detector, runner: runner)
        library = AssistantLibrary(store: AssistantHistoryStore(directory: folder.appendingPathComponent("history", isDirectory: true)), settings: settings)
        model = AssistantModel(session: acceptance.session, engine: engine, library: library)
    }

    func end() {
        model.close()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    func render(_ id: String) async throws {
        try await acceptance.render(#require(SampleLibrary.sample(id: id)))
        session.report(.rendered)
        await acceptance.monitor.waitUntilIdle()
        // What the ad can produce is found out off the main actor: until then the session still changes.
        #expect(await Wait.until(timeout: .seconds(60)) { self.session.timeline.currentPlay?.catalogue != nil })
    }

    /// Asks and waits for the end.
    func ask(_ question: String) async {
        model.draft = question
        model.send()
        await idle()
    }

    func idle() async {
        #expect(await Wait.until(timeout: .seconds(60)) { self.model.running == nil })
        await library.settle()
    }
}
