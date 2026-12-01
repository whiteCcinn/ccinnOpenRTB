import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The agents' settings, the board and a picture of the device, drawn. With `CCINN_AGENT_SNAPSHOTS=<dir>` as PNGs.
@MainActor
@Suite("Coding agents: views", .serialized)
struct AgentViewTests {
    private static let snapshots = ProcessInfo.processInfo.environment["CCINN_AGENT_SNAPSHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }

    private func draw(_ view: some View, size: CGSize, dark: Bool, name: String) throws {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.close() }
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(data.count > 5_000, "\(name) draws something")
        guard let directory = Self.snapshots else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func bridge(_ stage: AgentStage) throws -> (AgentBridge, BridgeFiles) {
        let files = BridgeFiles(directory: URL(fileURLWithPath: "/tmp/ccview-\(UUID().uuidString.prefix(8))", isDirectory: true))
        let defaults = try #require(UserDefaults(suiteName: "agents.views"))
        defaults.set(true, forKey: AgentSettings.connectsKey)
        defaults.set(true, forKey: AgentSettings.rendersKey)
        let bridge = AgentBridge(files: files, defaults: defaults, sessions: stage.sessions, board: stage.board)
        bridge.start()
        return (bridge, files)
    }

    @Test(arguments: [false, true])
    func theBoardShowsQuestionsAndAnswers(dark: Bool) async throws {
        let stage = AgentStage()
        let session = await stage.userSession()
        let (bridge, files) = try bridge(stage)
        defer { bridge.stop(); try? FileManager.default.removeItem(at: files.directory); UserDefaults.standard.removePersistentDomain(forName: "agents.views") }
        let client = BridgeClient(files: files, helloSeconds: 60)
        client.clientConnected(MCPClientInfo(name: "claude-code", version: "2.1.0"))
        _ = await client.call("list_sessions", arguments: [:])
        _ = stage.board.ask("Can the tracking of this delivery report? ${NO_SUCH} looks odd in the billing notice.", evidence: "…", session: "S1")
        _ = stage.board.claim("Q1", by: AgentStage.client)
        _ = stage.board.ask("Does the wrapper I embed swallow the click?", evidence: "…", session: "S1")
        _ = stage.board.answer(["id": "Q2", "answer": "Yes. `wrapClick` puts a transparent div above the creative (z-index 9999) and never forwards the event, so the creative's own handler does not run. The report shows no navigation after the tap at +2.10 s.",
                                "confidence": "high", "references": [["file": "/work/adx/internal/render/wrap.go", "line": 118, "note": "the overlay"], ["file": "internal/render/wrap_test.go", "line": 40]]], by: AgentStage.client)
        let asking = Task { try? await stage.board.askUser("Which environment built this response: staging or production?", by: AgentStage.client, seconds: 5) }
        _ = await Wait.until(timeout: .seconds(60)) { !stage.board.inquiries.isEmpty }
        try draw(AgentBoardView(session: session, bridge: bridge), size: CGSize(width: 480, height: 900), dark: dark, name: "board")
        asking.cancel()
        client.close()
    }

    @Test(arguments: [false, true])
    func theBoardSaysHowToConnect(dark: Bool) async throws {
        let stage = AgentStage()
        let session = await stage.userSession(renders: false)
        let bridge = AgentBridge(files: BridgeFiles(directory: URL(fileURLWithPath: "/tmp/ccview-none")), defaults: try #require(UserDefaults(suiteName: "agents.views.off")),
                                 sessions: stage.sessions, board: stage.board)
        try draw(AgentBoardView(session: session, bridge: bridge), size: AgentBoardView.size, dark: dark, name: "board-off")
    }

    @Test(arguments: [false, true])
    func theSettingsShowConsentAndClients(dark: Bool) async throws {
        let stage = AgentStage()
        _ = await stage.userSession()
        let (bridge, files) = try bridge(stage)
        defer { bridge.stop(); try? FileManager.default.removeItem(at: files.directory); UserDefaults.standard.removePersistentDomain(forName: "agents.views") }
        let client = BridgeClient(files: files, helloSeconds: 60)
        client.clientConnected(MCPClientInfo(name: "claude-code", version: "2.1.0"))
        _ = await client.call("check_trackers", arguments: [:])
        let defaults = try #require(UserDefaults(suiteName: "agents.views"))
        let view = AgentSettingsView(bridge: bridge, setup: AgentSetup(binary: "/Applications/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB")).defaultAppStorage(defaults)
        try draw(view, size: CGSize(width: 560, height: 1_150), dark: dark, name: "settings")
        client.close()
    }

    /// A picture is of the device alone: the pasted request next to it is not in it.
    @Test func aPictureIsOfTheDeviceOnly() async throws {
        let stage = AgentStage()
        let session = await stage.userSession(request: AgentStage.request())
        let size = CGSize(width: 900, height: 760)
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: HStack(spacing: 0) {
            SimulatorPane(session: session).frame(width: 500)
            Color.red.frame(width: 400)
        })
        window.orderFrontRegardless()
        defer { window.close() }
        stage.sessions.show(session, in: window)
        #expect(await Wait.until(timeout: .seconds(60)) { DeviceOnScreen(window: window, layout: session.layout)?.visibleFrame(in: window.contentView ?? NSView()) != nil })
        let result = await stage.call("get_screenshot")
        let data = try #require(result.pictures.first, "\(result.text)")
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(image.pixelsHigh > image.pixelsWide, "a phone")
        var red = 0
        for x in stride(from: 0, to: image.pixelsWide, by: 5) {
            for y in stride(from: 0, to: image.pixelsHigh, by: 5) {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent > 0.9, color.greenComponent < 0.35, color.blueComponent < 0.35 { red += 1 }
            }
        }
        #expect(red == 0, "nothing of the panel")
        if let directory = Self.snapshots { try data.write(to: directory.appendingPathComponent("device.png")) }
    }

    /// Points of the device's screen are found at any zoom; outside it there is nothing to tap.
    @Test func aPointOfTheScreenIsFound() async throws {
        let stage = AgentStage()
        let session = await stage.userSession()
        let size = CGSize(width: 700, height: 800)
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SimulatorPane(session: session))
        window.orderFrontRegardless()
        defer { window.close() }
        stage.sessions.show(session, in: window)
        stage.sessions.letAgentsUse(session, true)
        #expect(await Wait.until(timeout: .seconds(60)) { DeviceOnScreen(window: window, layout: session.layout)?.windowPoint(of: CGPoint(x: 200, y: 400)) != nil })
        let device = try #require(DeviceOnScreen(window: window, layout: session.layout))
        let one = try #require(device.windowPoint(of: CGPoint(x: 10, y: 10))), other = try #require(device.windowPoint(of: CGPoint(x: 110, y: 210)))
        #expect(other.x > one.x && other.y < one.y, "to the right and down, in window coordinates")
        #expect(abs((other.x - one.x) * 2 - (one.y - other.y)) < 0.01, "the same scale both ways")
        let id = JSONValue.string(stage.id(of: session))
        #expect(await stage.call("interact", ["session": id, "action": "tap", "x": 5_000, "y": 10, "seconds": 0]).code == "nothing_to_tap")
        #expect(await stage.call("interact", ["session": id, "action": "tap", "x": 10]).code == "invalid_arguments")
    }
}
