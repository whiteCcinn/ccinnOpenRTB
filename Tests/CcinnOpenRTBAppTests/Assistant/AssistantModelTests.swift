import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

@MainActor
@Suite("Assistant: a window's conversation", .serialized)
struct AssistantModelTests {
    private let banner = "ortb25-banner-html"

    @Test func aQuestionIsAnsweredAndKept() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.runner.answer([.model("claude-x"), .status("Thinking…"), .text("Two "), .text("trackers."), .usage(AssistantUsage(inputTokens: 9, outputTokens: 2, costUSD: 0.01)), .finished])
        await harness.ask("  Which trackers fired?  ")
        let turn = try #require(harness.model.turns.first)
        #expect(turn.question == "Which trackers fired?")
        #expect(turn.answer == "Two trackers.")
        #expect(turn.model == "claude-x")
        #expect(turn.usage?.costUSD == 0.01)
        #expect(turn.failure == nil)
        #expect(harness.model.draft.isEmpty)
        let request = try #require(harness.runner.requests.first)
        #expect(request.provider == .claude)
        #expect(request.executable == harness.folder.path + "/bin/claude")
        #expect(request.projectFolder == nil)
        for text in ["## Setup", "First play", "iPhone 17 Pro", "billing", "recorded, NOT sent", "Which trackers fired?"] { #expect(request.prompt.contains(text), "\(text)") }
        // Kept on disk, with what it was about.
        let stored = try #require(await harness.library.store.load().conversations.first)
        #expect(stored.turns.map(\.id) == harness.model.turns.map(\.id))
        #expect(stored.turns.map(\.answer) == ["Two trackers."])
        #expect(stored.subject?.title.contains("First play") == true)
        #expect(stored.evidence?.contains("## Setup") == true)
        // The log says that it was asked, and nothing was sent or recorded for it.
        let row = try #require(harness.session.timeline.entries.last)
        #expect(row.origin == AdSession.assistantOrigin)
        #expect(row.outcome == .note)
        #expect(!row.label.contains("trackers"))
        #expect(row.requests.isEmpty)
    }

    @Test func aSuggestionIsSentByTheUserOnly() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.model.suggest(AssistantModel.suggestions[2])
        #expect(harness.model.draft == AssistantModel.suggestions[2])
        #expect(harness.model.running == nil)
        #expect(harness.runner.requests.isEmpty)
    }

    @Test func aFollowUpKeepsItsConversation() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.runner.answer([.text("The first answer."), .finished])
        await harness.ask("First?")
        await harness.ask("And then?")
        #expect(harness.runner.requests.count == 2)
        let prompt = harness.runner.requests[1].prompt
        #expect(prompt.contains("| User: First?"))
        #expect(prompt.contains("| Assistant: The first answer."))
        #expect(prompt.hasSuffix("And then?\n"))
        #expect(await harness.library.store.load().conversations.count == 1)
        // Two questions never share a marker.
        func marker(_ prompt: String) -> String? { prompt.firstMatch(of: /<<<EVIDENCE ([0-9a-f]{32})/).map { String($0.output.1) } }
        #expect(marker(harness.runner.requests[0].prompt) != nil)
        #expect(marker(harness.runner.requests[0].prompt) != marker(prompt))
    }

    @Test func offlineStartsNothing() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.session.useOfflineMode()
        #expect(harness.model.obstacle == .offline)
        await harness.model.prepareToAsk()
        await harness.ask("Anything?")
        harness.model.askAgain()
        await harness.idle()
        #expect(harness.runner.requests.isEmpty)
        #expect(harness.programs.executables.isEmpty, "not even the search for the command runs")
        #expect(harness.model.turns.isEmpty)
        #expect(harness.model.draft == "Anything?", "what was typed stays")
        harness.session.useSimulatedMode()
        await harness.ask("Now?")
        #expect(harness.runner.requests.count == 1)
    }

    @Test func goingOfflineEndsTheQuestionThatRuns() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.runner.hold()
        harness.runner.answer([.text("half")])
        harness.model.draft = "Anything?"
        harness.model.send()
        #expect(await Wait.until(timeout: .seconds(60)) { !harness.runner.requests.isEmpty })
        harness.session.useOfflineMode()
        harness.model.modeChanged()
        await harness.idle()
        #expect(harness.runner.ended == 1)
        #expect(harness.model.turns.last?.failure?.hasPrefix("Offline") == true)
        // The permit asked right before a process starts says no as well.
        #expect(await harness.runner.requests[0].permit() == false)
        harness.session.useSimulatedMode()
        #expect(await harness.runner.requests[0].permit())
    }

    /// The login shell runs while the window goes Offline: the interactive shell and `--version` are not started any more.
    @Test func goingOfflineEndsTheSearchForTheCommand() async throws {
        let harness = try AssistantHarness(version: nil)
        defer { harness.end() }
        harness.programs.hold()
        let search = Task { await harness.model.prepareToAsk() }
        #expect(await Wait.until(timeout: .seconds(60)) { harness.programs.executables.count == 1 })
        harness.session.useOfflineMode()
        harness.model.modeChanged()
        harness.programs.hold(false)
        await search.value
        #expect(harness.programs.executables.count == 1)
        #expect(harness.engine.finding(.claude) == .unknown, "nothing was found out")
        harness.session.useSimulatedMode()
        await harness.model.prepareToAsk()
        #expect(harness.programs.executables.count > 2, "asked anew")
        #expect(harness.engine.finding(.claude) != .unknown)
    }

    /// Another window that is not Offline waits for the same search: it goes on.
    @Test func aSearchGoesOnForAnotherWindow() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        harness.programs.hold()
        let mine = Task { await harness.model.prepareToAsk() }
        let another = Task { await harness.engine.find(.claude) }
        #expect(await Wait.until(timeout: .seconds(60)) { harness.programs.executables.count == 1 })
        harness.session.useOfflineMode()
        harness.programs.hold(false)
        await mine.value
        guard case let .found(command) = await another.value else {
            Issue.record("not found")
            return
        }
        #expect(command.isUsable)
    }

    @Test func stopEndsTheWaitForTheCommand() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.programs.hold()
        harness.model.draft = "Anything?"
        harness.model.send()
        #expect(await Wait.until(timeout: .seconds(60)) { harness.programs.executables.count == 1 })
        harness.model.stop()
        #expect(await Wait.until(timeout: .seconds(60)) { harness.model.running == nil })
        #expect(harness.model.turns.last?.failure?.hasPrefix("Stopped") == true)
        #expect(harness.runner.requests.isEmpty)
        harness.programs.hold(false)
        harness.model.askAgain()
        await harness.idle()
        #expect(harness.model.turns.map(\.answer) == ["Fine."])
    }

    @Test func stopKeepsWhatCame() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.runner.hold()
        harness.runner.answer([.text("half of it")])
        harness.model.draft = "Anything?"
        harness.model.send()
        #expect(await Wait.until(timeout: .seconds(60)) { harness.model.liveText == "half of it" })
        #expect(!harness.model.canSend)
        harness.model.stop()
        await harness.idle()
        #expect(harness.runner.ended == 1)
        #expect(harness.model.turns.last?.answer == "half of it")
        #expect(harness.model.turns.last?.failure?.hasPrefix("Stopped") == true)
        harness.runner.hold(false)
        harness.model.askAgain()
        await harness.idle()
        #expect(harness.model.turns.count == 1)
        #expect(harness.model.turns.last?.answer == "Fine.")
        #expect(!harness.runner.requests[1].prompt.contains("half of it"))
    }

    @Test func failuresAreSaidInPlainWords() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.runner.answer([.failed(.notSignedIn("Please run /login"))])
        await harness.ask("Anything?")
        #expect(harness.model.turns.last?.failure?.contains("claude auth login") == true)
        harness.runner.answer([.failed(.tooOld(version: nil, missing: ["--tools"]))])
        harness.model.askAgain()
        await harness.idle()
        #expect(harness.model.turns.last?.failure?.contains("2.1.333") == true)
        #expect(harness.model.turns.count == 1)
    }

    @Test func withoutTheCommandItSaysSo() async throws {
        let harness = try AssistantHarness(version: nil)
        defer { harness.end() }
        try await harness.render(banner)
        await harness.model.prepareToAsk()
        // A command of the machine the tests run on is no business of theirs.
        guard harness.model.finding == .missing else { return }
        #expect(harness.model.obstacle == .notInstalled)
        harness.model.draft = "Anything?"
        harness.model.send()
        #expect(harness.model.running == nil)
        #expect(harness.runner.requests.isEmpty)
    }

    @Test func whatThePreviewShowsIsWhatIsSent() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.model.draft = "Who pays?"
        let preview = await harness.model.prepare("Who pays?")
        harness.model.send()
        await harness.idle()
        #expect(harness.runner.requests.first?.prompt == preview.prompt.text)
        #expect(harness.runner.requests.first?.systemPrompt == preview.prompt.system)
    }

    // MARK: Identifiers

    private func renderWithIdentifiers(_ harness: AssistantHarness) async {
        harness.session.responseText = #"{"id":"a-1","seatbid":[{"bid":[{"id":"b","impid":"1","price":1,"w":320,"h":50,"adm":"<img src='https://t.example/p?x=ifa-value-123456&u=buyer-uid-998877'>"}]}]}"#
        harness.session.requestText = #"{"id":"a-1","imp":[{"id":"1","banner":{"w":320,"h":50}}],"device":{"ifa":"ifa-value-123456","ip":"203.0.113.9"},"user":{"buyeruid":"buyer-uid-998877"}}"#
        await harness.session.parseNow()
        harness.session.render()
        await harness.acceptance.waitUntilSettled()
    }

    @Test func identifiersAreInOneQuestionOnlyWhenTheUserSaysSo() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        await renderWithIdentifiers(harness)
        let values = ["ifa-value-123456", "203.0.113.9", "buyer-uid-998877"]
        await harness.ask("Who is buyer-uid-998877?")
        for value in values { #expect(!harness.runner.requests[0].prompt.contains(value), "\(value)") }
        harness.model.includesIdentifiers = true
        harness.runner.answer([.text("It is buyer-uid-998877."), .finished])
        await harness.ask("And now?")
        for value in values { #expect(harness.runner.requests[1].prompt.contains(value), "\(value)") }
        #expect(harness.model.includesIdentifiers == false, "for that question only")
        let kept = try #require(await harness.library.store.load().conversations.first)
        for value in values { #expect(kept.evidence?.contains(value) == false, "\(value)") }
        // The next question neither has them nor repeats the answer that had.
        await harness.ask("And then?")
        for value in values { #expect(!harness.runner.requests[2].prompt.contains(value), "\(value)") }
        #expect(!harness.runner.requests[2].prompt.contains("Assistant: It is"))
        // What is stored of the session never has them.
        let stored = try #require(await harness.library.store.load().conversations.first)
        for value in values { #expect(stored.evidence?.contains(value) == false, "\(value)") }
        harness.model.includesIdentifiers = true
        harness.model.newChat()
        #expect(!harness.model.includesIdentifiers)
    }

    // MARK: Plays

    @Test func afterAnotherPlayAConversationStaysWithItsOwnUntilAsked() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        await harness.ask("First?")
        #expect(!harness.model.sessionChanged)
        let first = try #require(harness.model.conversation?.subject)
        try await harness.render("ortb26-vast30-skippable")
        #expect(harness.model.sessionChanged)
        await harness.ask("Still the first?")
        #expect(harness.runner.requests[1].prompt.contains("markup: HTML"))
        #expect(!harness.runner.requests[1].prompt.contains("markup: VAST"))
        #expect(harness.model.sessionChanged)
        harness.model.usesNewState = true
        await harness.ask("And this one?")
        #expect(harness.runner.requests[2].prompt.contains("markup: VAST"))
        #expect(!harness.model.sessionChanged)
        #expect(harness.model.turns.last?.subject != nil)
        #expect(harness.model.conversation?.subject == harness.model.subject)
        #expect(harness.model.conversation?.subject?.playKey != first.playKey)
    }

    @Test func aConversationOfAnotherDayIsAboutItsOwnPlay() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        let old = AssistantConversation(title: "old", createdAt: Date(), subject: AssistantConversation.Subject(playKey: "gone/1", title: "Yesterday's play"), evidence: "YESTERDAY'S EVIDENCE")
        harness.library.save(old)
        harness.model.open(old)
        #expect(harness.model.sessionChanged)
        await harness.ask("What was it?")
        #expect(harness.runner.requests[0].prompt.contains("YESTERDAY'S EVIDENCE"))
        #expect(harness.model.conversation?.id == old.id)
    }

    // MARK: Conversations

    @Test func conversationsAreRenamedKeptDeletedAndStartedAnew() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        await harness.ask("First?")
        let id = try #require(harness.model.conversation?.id)
        harness.model.rename(id, to: "  Renamed \u{7} ")
        harness.model.rename(id, to: "   ")
        harness.model.setPinned(id, true)
        await harness.library.settle()
        var stored = try #require(await harness.library.store.load().conversations.first)
        #expect(stored.title == "Renamed")
        #expect(stored.isPinned)
        harness.model.newChat()
        #expect(harness.model.turns.isEmpty)
        await harness.ask("Second?")
        #expect(await harness.library.store.load().conversations.count == 2)
        harness.model.open(try #require(harness.library.conversation(id)))
        harness.model.delete(id)
        await harness.library.settle()
        #expect(harness.model.conversation == nil)
        stored = try #require(await harness.library.store.load().conversations.first)
        #expect(stored.turns.first?.question == "Second?")
    }

    @Test func deletingEverythingEmptiesTheWindowToo() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        await harness.ask("First?")
        await harness.library.deleteAll()
        #expect(harness.library.deletions == 1)
        harness.model.everythingWasDeleted()
        #expect(harness.model.turns.isEmpty)
        await harness.ask("Second?")
        #expect(!harness.runner.requests[1].prompt.contains("First?"))
        #expect(await harness.library.store.load().conversations.map(\.title) == ["Second?"])
    }

    /// Stopped while the session was still being read: nothing was asked, and nothing is kept.
    @Test func aQuestionStoppedBeforeItWasAskedIsADraftAgain() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.model.draft = "Anything?"
        harness.model.send()
        harness.model.stop()
        await harness.idle()
        #expect(harness.model.draft == "Anything?")
        #expect(harness.model.conversation == nil)
        #expect(harness.runner.requests.isEmpty)
        #expect(await harness.library.store.load().conversations.isEmpty)
    }

    @Test func aDeletedConversationStaysDeletedWhenItsAnswerComes() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.runner.hold()
        harness.runner.answer([.text("late")])
        harness.model.draft = "First?"
        harness.model.send()
        #expect(await Wait.until(timeout: .seconds(60)) { !harness.runner.requests.isEmpty })
        harness.model.delete(try #require(harness.model.conversation?.id))
        await harness.idle()
        #expect(await harness.library.store.load().conversations.isEmpty)
        #expect(harness.library.conversations.isEmpty)
    }

    /// What was answered until then is kept; the window stays at its new chat, and no longer holds the old one open.
    @Test func aNewChatDuringAQuestionStaysNew() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        let clock = ManualDate(Date())
        let library = AssistantLibrary(store: harness.library.store, settings: harness.settings, now: { clock.date })
        let model = AssistantModel(session: harness.session, engine: harness.engine, library: library)
        defer { model.close() }
        harness.runner.hold()
        harness.runner.answer([.text("half of it")])
        model.draft = "First?"
        model.send()
        #expect(await Wait.until(timeout: .seconds(60)) { model.liveText == "half of it" })
        let first = try #require(model.conversation?.id)
        // Another window has it open, too.
        library.opened(first)
        model.newChat()
        #expect(await Wait.until(timeout: .seconds(60)) { model.running == nil })
        #expect(model.conversation == nil)
        #expect(library.conversation(first)?.turns.last?.answer == "half of it")
        #expect(library.conversation(first)?.turns.last?.failure?.hasPrefix("Stopped") == true)
        model.newChat()
        await library.settle()
        clock.date = clock.date.addingTimeInterval(400 * 86_400)
        await library.clean()
        #expect(library.conversations.map(\.id) == [first], "the other window's")
        library.closed(first)
        await library.clean()
        #expect(library.conversations.isEmpty)
    }

    @Test func theCleanUpRunsOnceADayAndLeavesOpenConversations() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        let clock = ManualDate(Date())
        let library = AssistantLibrary(store: harness.library.store, settings: harness.settings, now: { clock.date })
        let old = AssistantConversation(title: "old", createdAt: clock.date.addingTimeInterval(-40 * 86_400)), open = AssistantConversation(title: "open", createdAt: clock.date.addingTimeInterval(-40 * 86_400))
        library.save(old)
        library.save(open)
        library.opened(open.id)
        await library.settle()
        await library.cleanIfDue()
        #expect(library.conversations.map(\.title) == ["open"])
        library.closed(open.id)
        clock.date += 3_600
        await library.cleanIfDue()
        #expect(library.conversations.map(\.title) == ["open"], "not yet a day")
        clock.date += 86_400
        await library.cleanIfDue()
        #expect(library.conversations.isEmpty)
        #expect(await harness.library.store.load().conversations.isEmpty)
    }

    @Test func settingsAreKeptAndDamagedOnesDoNoHarm() throws {
        let suite = "ccinn.assistant.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AssistantSettings(defaults: defaults)
        #expect(settings.provider == .claude)
        #expect(settings.retention == .standard)
        settings.provider = .codex
        settings.setManualPath(" ~/bin/codex ", for: .codex)
        settings.setModel("gpt-6", for: .codex)
        settings.retention = AssistantRetention(days: 7, count: 20, bytes: 5 << 20)
        let again = AssistantSettings(defaults: defaults)
        #expect(again.provider == .codex)
        #expect(again.manualPath(.codex) == NSHomeDirectory() + "/bin/codex")
        #expect(again.manualPath(.claude) == nil)
        #expect(again.model(.codex) == "gpt-6")
        #expect(again.retention == settings.retention)
        again.setManualPath("", for: .codex)
        again.setModel("--dangerously-skip-permissions", for: .codex)
        #expect(AssistantSettings(defaults: defaults).manualPath(.codex) == nil)
        #expect(AssistantSettings(defaults: defaults).model(.codex) == nil)
        defaults.set(-4, forKey: AssistantSettings.Key.retentionDays)
        defaults.set(Int.max, forKey: AssistantSettings.Key.retentionMegabytes)
        defaults.set("x", forKey: AssistantSettings.Key.provider)
        #expect(AssistantSettings(defaults: defaults).retention.days == 1)
        #expect(AssistantSettings(defaults: defaults).provider == .claude)
    }

    @Test func aPathTheUserChoseIsUsedAndChecked() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        let chosen = harness.folder.appendingPathComponent("my claude")
        try Data("#!/bin/sh\n".utf8).write(to: chosen)
        harness.settings.setManualPath(chosen.path, for: .claude)
        await harness.engine.pathChanged(.claude)
        guard case let .found(refused) = harness.engine.finding(.claude) else { Issue.record("no finding"); return }
        #expect(refused.problem == "This file is not executable.")
        #expect(harness.model.obstacle == .notRunnable("This file is not executable."))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: chosen.path)
        await harness.engine.detectAgain()
        await harness.ask("Anything?")
        #expect(harness.runner.requests.first?.executable == chosen.path)
        harness.settings.setManualPath(nil, for: .claude)
        await harness.engine.pathChanged(.claude)
        await harness.ask("And now?")
        #expect(harness.runner.requests.last?.executable == harness.folder.path + "/bin/claude")
    }

    // MARK: Project folder and the user's coding agent

    @Test func aProjectFolderIsOffUnlessGivenAndBelongsToItsConversation() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        harness.model.setProjectFolder(NSHomeDirectory())
        #expect(harness.model.projectFolder == nil)
        #expect(harness.model.folderProblem != nil)
        let project = harness.folder.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        harness.model.setProjectFolder(project.path)
        #expect(harness.model.folderProblem == nil)
        await harness.ask("Where is it?")
        #expect(harness.runner.requests[0].projectFolder == project.path)
        #expect(harness.runner.requests[0].systemPrompt.contains("Read, Grep and Glob"))
        // Codex gets none.
        harness.settings.provider = .codex
        await harness.ask("And you?")
        #expect(harness.runner.requests[1].provider == .codex)
        #expect(harness.runner.requests[1].projectFolder == nil)
        #expect(harness.runner.requests[1].systemPrompt.contains("You have no tools"))
        harness.settings.provider = .claude
        harness.model.newChat()
        await harness.ask("A new one?")
        #expect(harness.runner.requests[2].projectFolder == nil)
    }

    @Test func anAnswerOfTheUsersOwnAgentIsShownAsItsOwn() async throws {
        let harness = try AssistantHarness()
        defer { harness.end() }
        try await harness.render(banner)
        let registry = AssistantRegistry()
        registry.add(harness.model)
        let answer = AssistantAgentAnswer(question: "Where is the tracker built?", agentName: "Claude Code\u{1B}[31m", markdown: "In `track.go`.",
                                          references: [AssistantConversation.Reference(file: "track.go", line: 12)], confidence: "high", answeredAt: Date(), session: ObjectIdentifier(harness.session))
        #expect(registry.append(agentAnswer: answer))
        await harness.library.settle()
        let turn = try #require(harness.model.turns.last)
        #expect(turn.isFromAgent)
        #expect(turn.provider == "Claude Code")
        #expect(turn.references.first?.line == 12)
        #expect(turn.answer == "In `track.go`.\n\nConfidence: high")
        #expect(harness.runner.requests.isEmpty)
        // It cannot be asked again by the app, and an answer for a window that is gone goes nowhere.
        harness.model.askAgain()
        #expect(harness.model.turns.count == 1)
        let other = try AssistantHarness()
        defer { other.end() }
        var lost = answer
        lost.session = ObjectIdentifier(other.session)
        #expect(!registry.append(agentAnswer: lost))
        registry.remove(harness.model)
        #expect(!registry.append(agentAnswer: answer))
    }
}

@MainActor
private final class ManualDate {
    var date: Date
    init(_ date: Date) { self.date = date }
}
