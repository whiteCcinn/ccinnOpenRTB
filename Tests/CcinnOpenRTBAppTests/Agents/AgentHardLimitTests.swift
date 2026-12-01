import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// What no agent can do, whatever it asks for. Each test fails when its limit is taken out (mutation-checked).
@MainActor
@Suite("Coding agents: hard limits", .serialized)
struct AgentHardLimitTests {
    private static let acts: [JSONValue] = [
        ["action": "tap", "x": 10, "y": 10], ["action": "back"], ["action": "rotate"], ["action": "set_in_view", "fraction": 0.5], ["action": "close"],
        ["action": "wait", "seconds": 0],
    ]

    // MARK: Real mode

    @Test func nothingActsInRealMode() async throws {
        let stage = AgentStage()
        let session = await stage.userSession(renders: false)
        stage.sessions.letAgentsUse(session, true)
        stage.enterRealMode(session)
        try #require(session.mode == .real)
        let before = (session.generation, session.responseText, session.device, session.landscape, session.visibility)
        let id = JSONValue.string(stage.id(of: session))
        let rendered = await stage.call("render", ["response": .string(AgentStage.response()), "session": id, "device": "pixel", "seconds": 0])
        #expect(rendered.code == "real_mode" && rendered.isError)
        for act in Self.acts {
            var arguments = act.objectValue ?? [:]
            arguments["session"] = id
            let result = await stage.call("interact", .object(arguments))
            #expect(result.code == "real_mode", "\(act.serialized()): \(result.text)")
        }
        #expect(before == (session.generation, session.responseText, session.device, session.landscape, session.visibility))
        #expect(stage.sent(session).isEmpty)
        // Nor can it be left by an agent.
        #expect(session.mode == .real)
        // It can be read, and says that it is Real.
        #expect(await stage.call("get_session", ["session": id]).structured?["mode"]?.stringValue == "real")
    }

    /// A window of the agents' own that the user took into Real mode is not rendered in: another is opened.
    @Test func anAgentsWindowInRealModeIsLeftAlone() async throws {
        let stage = AgentStage()
        _ = await stage.userSession()
        #expect(await !stage.call("render", ["response": .string(AgentStage.response()), "seconds": 0]).isError)
        let own = try #require(stage.sessions.entries.first(where: \.isAgentWindow)?.session)
        stage.enterRealMode(own)
        let generation = own.generation
        #expect(await !stage.call("render", ["response": .string(AgentStage.response()), "seconds": 0]).isError)
        #expect(own.generation == generation)
        #expect(stage.sessions.entries.count(where: \.isAgentWindow) == 2)
    }

    /// The user confirms Real mode while an agent's render is being read: it is not rendered in Real mode.
    @Test func aRenderStopsWhenRealModeBeginsMeanwhile() async throws {
        let stage = AgentStage()
        // The parse is held until Real mode is on.
        let gate = DispatchSemaphore(value: 0)
        var services = AdKitServices.live
        services.parseInput = { text, request in
            if text.contains("held") { _ = gate.wait(timeout: .now() + 60) }
            return InputParser.parse(text, request: request)
        }
        let session = stage.newSession(services: services)
        stage.sessions.register(session)
        stage.sessions.letAgentsUse(session, true)
        let entry = try #require(stage.sessions.entry(of: session))
        let actor = AgentActor(entry, in: stage.sessions, access: { .render }, agentName: "test")
        let entering = Task { @MainActor in
            _ = await Wait.until(timeout: .seconds(60)) { session.isParsing }
            stage.enterRealMode(session)
            gate.signal()
            gate.signal()
            return session.mode
        }
        var refusal: AgentRefusal?
        do {
            _ = try await actor.render(.init(response: AgentStage.response(adm: "<b>held</b>"), request: ""))
        } catch {
            refusal = error
        }
        try #require(await entering.value == .real)
        // What would be sent has the time to be.
        for _ in 0..<50 { try? await Task.sleep(for: .milliseconds(2)) }
        await session.monitor.waitUntilIdle()
        #expect(refusal == .realMode && session.phase == .idle && session.prepared == nil)
        #expect(stage.sent(session).isEmpty, "\(stage.sent(session))")
    }

    @Test func nothingActsWhileTheUserIsDeciding() async throws {
        let stage = AgentStage()
        let session = await stage.userSession()
        stage.sessions.letAgentsUse(session, true)
        session.requestRealMode()
        try #require(session.realModeConfirmation != nil)
        let result = await stage.call("interact", ["session": .string(stage.id(of: session)), "action": "rotate"])
        #expect(result.code == "user_is_deciding" && !session.landscape)
        #expect(session.realModeConfirmation != nil && session.mode == .simulated)
    }

    // MARK: Following redirects

    /// An agent may tap the ad; what a tap opened is recorded, and following it stays the user's question.
    @Test func followingAClickStaysTheUsersQuestion() async throws {
        let stage = AgentStage()
        let vast = "<VAST version=\"3.0\"><Ad id=\"a\"><InLine><AdSystem>D</AdSystem><AdTitle>T</AdTitle><Impression>https://imp.example/i</Impression><Creatives><Creative><Linear>"
            + "<Duration>00:00:15</Duration><VideoClicks><ClickThrough>https://jump.example/c</ClickThrough></VideoClicks><MediaFiles><MediaFile delivery=\"progressive\" type=\"video/mp4\" width=\"320\" height=\"480\">ccinn-sample://media/sample-15s.mp4</MediaFile></MediaFiles></Linear></Creative></Creatives></InLine></Ad></VAST>"
        let session = await stage.userSession(response: AgentStage.response(adm: vast, mtype: 2))
        stage.sessions.letAgentsUse(session, true)
        session.fireManually(.videoClick(adIndex: 0))
        try #require(session.canFollowRedirects)
        session.requestFollowRedirects()
        let asked = try #require(session.followConfirmation)
        for act in Self.acts {
            var arguments = act.objectValue ?? [:]
            arguments["session"] = .string(stage.id(of: session))
            #expect(await stage.call("interact", .object(arguments)).code == "user_is_deciding", "\(act.serialized())")
        }
        #expect(session.followConfirmation == asked)
        #expect(stage.sent(session).isEmpty)
    }

    // MARK: Offline

    @Test func anAgentCannotLeaveOffline() async throws {
        let stage = AgentStage()
        let session = await stage.userSession()
        stage.sessions.letAgentsUse(session, true)
        session.useOfflineMode()
        let id = JSONValue.string(stage.id(of: session))
        #expect(await stage.call("render", ["response": .string(AgentStage.response()), "session": id, "offline": false, "seconds": 0]).code == "offline")
        let result = await stage.call("render", ["response": .string(AgentStage.response(adm: "<img src='https://img.example/a.png'>")), "session": id, "seconds": 0])
        #expect(!result.isError, "\(result.text)")
        #expect(session.monitor.offline && session.sessionMode == .offline)
        #expect(result.structured?["mode"]?.stringValue == "offline")
        #expect(stage.sent(session).isEmpty)
    }

    /// The other way is allowed: it only loads less.
    @Test func anAgentMayGoOffline() async throws {
        let stage = AgentStage()
        _ = await stage.userSession()
        #expect(await !stage.call("render", ["response": .string(AgentStage.response()), "offline": true, "seconds": 0]).isError)
        let own = try #require(stage.sessions.entries.first(where: \.isAgentWindow)?.session)
        #expect(own.monitor.offline)
        #expect(await stage.call("render", ["response": .string(AgentStage.response()), "session": .string(stage.id(of: own)), "offline": false, "seconds": 0]).code == "offline")
        #expect(own.monitor.offline)
    }

    // MARK: Whose window

    @Test func theUsersWindowIsNotReplaced() async throws {
        let stage = AgentStage()
        let session = await stage.userSession()
        let before = (session.responseText, session.generation)
        let id = JSONValue.string(stage.id(of: session))
        #expect(await stage.call("render", ["response": .string(AgentStage.response(adm: "<b>other</b>")), "session": id, "seconds": 0]).code == "window_not_allowed")
        for act in Self.acts {
            var arguments = act.objectValue ?? [:]
            arguments["session"] = id
            #expect(await stage.call("interact", .object(arguments)).code == "window_not_allowed")
        }
        // Without a session: a window of the agents' own.
        let result = await stage.call("render", ["response": .string(AgentStage.response(adm: "<b>other</b>")), "seconds": 0])
        #expect(!result.isError && result.structured?["session"]?.stringValue != id.stringValue)
        #expect(before == (session.responseText, session.generation))
    }

    /// The mark is the user's, and taken away it counts at once.
    @Test func theMarkCanBeTakenAway() async throws {
        let stage = AgentStage()
        let session = await stage.userSession()
        let arguments: JSONValue = ["response": .string(AgentStage.response()), "session": .string(stage.id(of: session)), "seconds": 0]
        stage.sessions.letAgentsUse(session, true)
        #expect(await !stage.call("render", arguments).isError)
        stage.sessions.letAgentsUse(session, false)
        #expect(await stage.call("render", arguments).code == "window_not_allowed")
        // An agent's own window, too.
        #expect(await !stage.call("render", ["response": .string(AgentStage.response()), "seconds": 0]).isError)
        let own = try #require(stage.sessions.entries.first(where: \.isAgentWindow)?.session)
        stage.sessions.letAgentsUse(own, false)
        #expect(await stage.call("interact", ["action": "rotate"]).code == "window_not_allowed")
    }

    @Test func readingOnlyIsReadingOnly() async throws {
        let stage = AgentStage()
        stage.access = .read
        let session = await stage.userSession()
        stage.sessions.letAgentsUse(session, true)
        let generation = session.generation
        #expect(await stage.call("render", ["response": .string(AgentStage.response())]).code == "reading_only")
        #expect(await stage.call("interact", ["session": .string(stage.id(of: session)), "action": "rotate"]).code == "reading_only")
        #expect(session.generation == generation && !session.landscape)
        #expect(stage.sessions.entries.count == 1)
        #expect(await !stage.call("get_report").isError)
    }

    @Test func windowsForAgentsAreFew() async throws {
        let stage = AgentStage()
        _ = await stage.userSession()
        for _ in 0..<AgentLimits.agentWindows {
            #expect(await !stage.call("render", ["response": .string(AgentStage.response()), "new_window": true, "seconds": 0]).isError)
        }
        #expect(await stage.call("render", ["response": .string(AgentStage.response()), "new_window": true, "seconds": 0]).code == "no_window")
        #expect(stage.sessions.entries.count(where: \.isAgentWindow) == AgentLimits.agentWindows)
    }

    // MARK: Trackers and files

    /// A whole session of an agent: nothing but content was ever asked of the network, and never a tracker or a notice.
    @Test func noTrackerIsSent() async throws {
        let stage = AgentStage()
        _ = await stage.userSession(request: AgentStage.request())
        let rendered = await stage.call("render", ["response": .string(AgentStage.response()), "request": .string(AgentStage.request()), "seconds": 0.2])
        #expect(!rendered.isError)
        let own = try #require(stage.sessions.entries.first(where: \.isAgentWindow)?.session)
        _ = await Wait.until(timeout: .seconds(60)) { own.phase == .ready }
        own.fireManually(.rendered)
        for tool in MCPTools.all where tool.name != "ask_user" {
            for arguments: JSONValue in [[:], ["response": .string(AgentStage.response())], ["response": .string(AgentStage.response()), "seconds": 0], ["action": "close", "seconds": 0], ["code": "x"], ["id": "Q1"], ["id": "Q1", "answer": "x"]] {
                // Without `seconds` it waits for an impression nothing here makes.
                if tool.name == "render", arguments["seconds"] == nil { continue }
                _ = await stage.call(tool.name, arguments)
            }
        }
        for entry in stage.sessions.entries {
            let session = try #require(entry.session)
            await session.monitor.waitUntilIdle()
            #expect(stage.sent(session).isEmpty, "\(stage.sent(session))")
            #expect(session.mode == .simulated)
        }
        #expect(own.monitor.liveEntries.contains { $0.category == .billing })
    }

    /// A path is text: it is rendered or refused as what it says, never opened.
    @Test func noFileIsRead() async throws {
        let stage = AgentStage()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("agent-\(UUID().uuidString).json")
        try AgentStage.response().write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        for path in [file.path, file.absoluteString, "@" + file.path] {
            let result = await stage.call("validate", ["response": .string(path)])
            #expect(!result.text.contains("win.dsp.example"), "\(result.text)")
            #expect((result.structured?["bids"]?.arrayValue ?? []).isEmpty)
        }
    }

    // MARK: The log says who did it

    @Test func everyActIsARowOfTheLog() async throws {
        let stage = AgentStage()
        let session = await stage.userSession()
        stage.sessions.letAgentsUse(session, true)
        let id = JSONValue.string(stage.id(of: session))
        _ = await stage.call("render", ["response": .string(AgentStage.response()), "session": id, "seconds": 0])
        _ = await stage.call("interact", ["session": id, "action": "rotate", "seconds": 0])
        _ = await stage.call("interact", ["session": id, "action": "set_in_view", "fraction": 0.25, "seconds": 0])
        let rows = session.timeline.entries.filter { $0.origin == AgentActor.origin }.map(\.label)
        #expect(rows == ["claude-code renders a response it sends", "claude-code rotates the device", "claude-code sets 25 % of the ad in view"])
        #expect(session.landscape && session.visibility == 0.25)
    }
}
