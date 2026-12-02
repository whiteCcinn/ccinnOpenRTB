import AppKit
import CcinnOpenRTBKit
import Foundation
import Network
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// A small site on the loopback interface: each path answers what the test says, and every request is kept.
final class SiteServer: @unchecked Sendable {
    // `@unchecked Sendable`: `routes` and `received` are used under `lock`.
    struct Page {
        var status = 200
        var headers: [String: String] = ["Content-Type": "text/html; charset=utf-8"]
        var body = ""
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "acceptance.site")
    private let lock = NSLock()
    private var routes: [String: Page] = [:]
    private var received: [String] = []

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.start(queue: queue)
    }

    /// The paths asked for, in order (without their query).
    var paths: [String] { lock.withLock { received } }
    func count(_ path: String) -> Int { paths.filter { $0 == path }.count }

    func route(_ path: String, _ page: Page) { lock.withLock { routes[path] = page } }

    func start() async -> UInt16? {
        for _ in 0..<2_000 {
            if let port = listener.port?.rawValue, port != 0 { return port }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(to: buffer[buffer.startIndex..<end.lowerBound], on: connection)
            } else if isComplete || error != nil || buffer.count > 256 * 1024 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func respond(to head: Data, on connection: NWConnection) {
        let line = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
        let parts = line.split(separator: " ")
        let target = parts.count >= 2 ? String(parts[1]) : "/"
        let path = String(target.split(separator: "?", maxSplits: 1).first ?? "")
        let page = lock.withLock { () -> Page? in
            received.append(path)
            return routes[path]
        } ?? Page(status: 404, body: "")
        let body = Data(page.body.utf8)
        var text = "HTTP/1.1 \(page.status) \(page.status == 302 ? "Found" : "OK")\r\n"
        for (name, value) in page.headers { text += "\(name): \(value)\r\n" }
        text += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(text.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// A click whose server redirects to an ordinary web page (not a deep link, not a store): the in-app browser shows the
/// page as a phone does — it loads its script from the network, goes on to another page by itself, and that one sends
/// the user to the App Store, which the device opens. Nothing of the click is requested twice.
@MainActor
@Suite("The page a click lands on (in-app browser)", .serialized)
struct LandingPageTests {
    private static let store = "https://apps.apple.com/us/app/paper-harbor/id0000000001"

    @MainActor
    private final class Stage {
        let server: SiteServer
        let base: String
        let acceptance: AcceptanceSession

        var session: AdSession { acceptance.session }
        var monitor: NetworkMonitor { acceptance.monitor }

        init(welcome: String = "<h1>Welcome</h1><script>setTimeout(function () { location.href = '\(LandingPageTests.store)'; }, 300);</script>")
            async throws {
            server = try SiteServer()
            let port = try #require(await server.start())
            base = "http://127.0.0.1:\(port)"
            server.route("/click/1", SiteServer.Page(status: 302, headers: ["Location": "\(base)/index?invite=ABC123"]))
            // Like a site built with a framework: nothing happens until its script has come from the network.
            server.route("/index", SiteServer.Page(body: #"<html><body>Loading…<script src="/app.js"></script></body></html>"#))
            server.route("/app.js", SiteServer.Page(headers: ["Content-Type": "application/javascript"],
                                                    body: "document.body.textContent = 'Hello'; setTimeout(function () { location.href = '/welcome?from=app'; }, 200);"))
            server.route("/welcome", SiteServer.Page(body: welcome))
            server.route("/beat", SiteServer.Page(headers: ["Content-Type": "image/gif"], body: "GIF89a"))
            acceptance = AcceptanceSession(transport: URLSessionTransport())
            session.device = try #require(DeviceCatalog.device(id: "iphone-17-pro"))
            let vast = "<VAST version=\\\"3.0\\\"><Ad id=\\\"a\\\"><InLine><AdSystem>D</AdSystem><AdTitle>T</AdTitle>"
                + "<Impression><![CDATA[\(base)/imp]]></Impression><Creatives><Creative><Linear><Duration>00:00:15</Duration>"
                + "<VideoClicks><ClickThrough><![CDATA[\(base)/click/1]]></ClickThrough></VideoClicks>"
                + "<MediaFiles><MediaFile delivery=\\\"progressive\\\" type=\\\"video/mp4\\\" width=\\\"320\\\" height=\\\"480\\\">"
                + "<![CDATA[ccinn-sample://media/sample-15s.mp4]]></MediaFile></MediaFiles></Linear></Creative></Creatives></InLine></Ad></VAST>"
            session.responseText = #"{"id":"r","seatbid":[{"bid":[{"id":"b","impid":"1","price":1,"mtype":2,"adm":""# + vast + #""}]}],"cur":"USD"}"#
            await session.parseNow()
        }

        func render(real: Bool) async throws {
            if real { try acceptance.confirmRealMode() }
            session.render()
            #expect(await eventually { self.session.phase == .ready })
        }

        func click() { session.fireManually(.videoClick(adIndex: 0)) }
        func eventually(_ condition: () -> Bool) async -> Bool { await Wait.until(timeout: .seconds(60), condition) }
        var isStore: Bool { if case .store = session.foreground?.screen { true } else { false } }
        var shownHost: String? { if case let .browser(page)? = session.foreground?.screen { page.host } else { nil } }
        var pageEntries: [NetworkEntry] { monitor.liveEntries.filter { $0.source == CreativeWebController.pageSource } }

        func end() { server.stop() }
    }

    @Test func realModeShowsThePageAndGoesWhereItGoes() async throws {
        let stage = try await Stage()
        defer { stage.end() }
        try await stage.render(real: true)
        stage.click()
        try #require(await stage.eventually { stage.session.landing != nil }, "\(stage.session.foreground.map { String(describing: $0.load) } ?? "nothing")")
        // The page runs: its script comes from the network, and it goes to another page by itself, in the browser.
        #expect(await stage.eventually { stage.server.count("/welcome") == 1 }, "\(stage.server.paths)")
        #expect(stage.server.count("/app.js") == 1)
        // That one leads to the App Store: the device opens it, and asks nothing of Apple (the sample's listing is the
        // app's own).
        #expect(await stage.eventually { stage.isStore }, "\(stage.session.foreground.map { String(describing: $0.screen) } ?? "nothing")")
        #expect(stage.session.landing == nil, "the page went with its screen")
        // Nothing of the click is requested twice: the page is shown from the answer the chain received.
        #expect(stage.server.count("/click/1") == 1 && stage.server.count("/index") == 1, "\(stage.server.paths)")
        let click = try #require(stage.monitor.liveEntries.first { $0.url.hasSuffix("/click/1") })
        let loads = stage.pageEntries
        #expect(loads.contains { $0.url.hasSuffix("/app.js") && $0.parentID == click.id && $0.category == .navigation }, "\(loads.map(\.dumpLine))")
        #expect(loads.contains { $0.url.contains("/welcome") && $0.trigger == "page (by itself)" }, "\(loads.map(\.dumpLine))")
        #expect(stage.monitor.liveEntries.contains { $0.url == Self.store && $0.note?.contains("the device opens it") == true })
        #expect(stage.session.timeline.entries.contains { $0.label.contains("the browser shows it") })
    }

    /// The page is the click's until Back, and Real mode's until it ends: nothing it started goes on.
    @Test(arguments: ["back", "simulated", "offline", "render"])
    func itEndsInTheSameTurn(_ how: String) async throws {
        let beating = "<h1>Welcome</h1><script>setInterval(function () { new Image().src = '/beat?' + Date.now(); }, 100);</script>"
        let stage = try await Stage(welcome: beating)
        defer { stage.end() }
        try await stage.render(real: true)
        stage.click()
        #expect(await stage.eventually { stage.server.count("/beat") >= 3 }, "\(stage.server.paths)")
        switch how {
        case "back": stage.session.returnToApp()
        case "simulated": stage.session.useSimulatedMode()
        case "offline": stage.session.useOfflineMode()
        default: stage.session.render()
        }
        #expect(stage.session.landing == nil, "\(how): in the same turn")
        if how == "simulated" || how == "offline", case let .stopped(reason, _)? = stage.session.foreground?.load {
            #expect(!reason.isEmpty)
        }
        // Beats on their way may still land; then none.
        try await Task.sleep(for: .seconds(1))
        let settled = stage.server.count("/beat")
        try await Task.sleep(for: .seconds(2))
        #expect(stage.server.count("/beat") == settled, "\(how): the page went on")
    }

    /// On the device: the page fills the browser under its bar, at the screen's width, and draws (`CCINN_LANDING_SNAPSHOTS=<dir>`
    /// writes the device and the page as PNGs, for looking at them).
    @Test(arguments: ["iphone-17-pro", "pixel-8"])
    func thePageFillsTheBrowser(device: String) async throws {
        let stage = try await Stage(welcome: #"<body style="margin:0;background:#0b6;color:#fff;font:24px -apple-system"><h1>Welcome</h1><p>320 wide?</p></body>"#)
        defer { stage.end() }
        stage.session.device = try #require(DeviceCatalog.device(id: device))
        try await stage.render(real: true)
        stage.click()
        try #require(await stage.eventually { stage.server.count("/welcome") == 1 && stage.session.landing?.status == .shown })
        let size = DeviceFrameStyle(layout: stage.session.layout).outerSize
        let window = WindowHarness(DeviceView(session: stage.session), size: size)
        defer { window.close() }
        let webView = try #require(stage.session.landing?.webView)
        #expect(await stage.eventually { webView.window === window.window })
        window.hosting.layoutSubtreeIfNeeded()
        let screen = stage.session.layout.canvasSize
        #expect(abs(webView.frame.width - screen.width) < 1, "\(webView.frame) on \(screen)")
        #expect(webView.frame.height > screen.height * 0.6 && webView.frame.height < screen.height, "\(webView.frame) on \(screen)")
        let width = try await webView.evaluateJavaScript("window.innerWidth") as? Double
        #expect(width.map { abs($0 - Double(screen.width)) < 1 } == true, "\(String(describing: width))")
        if let path = ProcessInfo.processInfo.environment["CCINN_LANDING_SNAPSHOTS"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            let bitmap = try #require(window.hosting.bitmapImageRepForCachingDisplay(in: window.hosting.bounds))
            window.hosting.cacheDisplay(in: window.hosting.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(device)-device.png"))
            let page = try await webView.takeSnapshot(configuration: nil)
            try page.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?
                .write(to: directory.appendingPathComponent("\(device)-page.png"))
        }
    }

    /// A page that goes back to the click's link is not followed there: a click server would count a second click.
    @Test func thePageDoesNotRequestTheClickAgain() async throws {
        let stage = try await Stage(welcome: "<script>location.href = '/click/1';</script>")
        defer { stage.end() }
        try await stage.render(real: true)
        stage.click()
        #expect(await stage.eventually { stage.server.count("/welcome") == 1 })
        try await Task.sleep(for: .seconds(1))
        #expect(stage.server.count("/click/1") == 1, "\(stage.server.paths)")
        #expect(stage.session.landing != nil && stage.shownHost == "127.0.0.1")
    }

    /// Simulated mode follows the confirmed click, finds no redirect without letting the page reach anything, and shows the
    /// page only when the user says so.
    @Test func simulatedModeShowsThePageWhenAsked() async throws {
        let stage = try await Stage()
        defer { stage.end() }
        try await stage.render(real: false)
        stage.click()
        #expect(stage.session.canFollowRedirects)
        stage.session.requestFollowRedirects()
        stage.session.confirmFollowRedirects(try #require(stage.session.followConfirmation))
        // Its own script cannot come: it stays, and the browser offers to show it.
        try #require(await stage.eventually { stage.session.canShowLanding }, "\(stage.session.foreground.map { String(describing: $0.load) } ?? "nothing")")
        #expect(stage.session.landing == nil && stage.server.count("/app.js") == 0, "nothing more without asking")
        stage.session.requestShowLanding()
        let question = try #require(stage.session.landingConfirmation)
        #expect(question.host == "127.0.0.1")
        stage.session.cancelShowLanding()
        #expect(stage.session.landing == nil && stage.session.canShowLanding)
        stage.session.requestShowLanding()
        stage.session.confirmShowLanding(try #require(stage.session.landingConfirmation))
        #expect(stage.session.landing != nil)
        #expect(await stage.eventually { stage.server.count("/app.js") == 1 && stage.isStore }, "\(stage.server.paths)")
        #expect(stage.server.count("/click/1") == 1 && stage.server.count("/index") == 1)
        #expect(!stage.monitor.liveEntries.contains { $0.url.hasSuffix("/imp") && $0.delivery == .network }, "the ad's trackers are still not sent")
    }
}
