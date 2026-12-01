import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// "Follow redirects…" in Simulated mode: one click's chain, sent only after the user confirmed exactly that.
@MainActor
@Suite("Confirmed click-through redirects (Simulated mode)")
struct ConfirmedFollowTests {
    private static let link = "https://jump.example/click/1"
    private static let play = "https://play.google.com/store/apps/details?id=com.example.shorts"
    private static let ifa = "6032fc13-b01d-4ff2-b874-4e42bd851b82"

    /// The real kit: a VAST bid whose ClickThrough is `click`, and a pasted request with an advertising ID and an address.
    @MainActor
    private final class Stage {
        let transport = ScriptedTransport()
        let monitor: NetworkMonitor
        let pages = FakePages()
        let session: AdSession

        init(click: String = ConfirmedFollowTests.link, device: DeviceProfile = RendererFixtures.android) {
            monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
            session = AdSession(services: .live, monitor: monitor, clock: ManualSessionClock(), browser: RecordingBrowser(),
                                opensClickThroughs: { false }, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() },
                                makePageRunner: { [pages] in pages.make() })
            session.device = device
            let vast = "<VAST version=\\\"3.0\\\"><Ad id=\\\"a\\\"><InLine><AdSystem>D</AdSystem><AdTitle>T</AdTitle>"
                + "<Impression><![CDATA[https://imp.example/i]]></Impression><Creatives><Creative><Linear><Duration>00:00:15</Duration>"
                + "<VideoClicks><ClickThrough><![CDATA[\(click)]]></ClickThrough><ClickTracking><![CDATA[https://track.example/c]]></ClickTracking></VideoClicks>"
                + "<MediaFiles><MediaFile delivery=\\\"progressive\\\" type=\\\"video/mp4\\\" width=\\\"320\\\" height=\\\"480\\\">"
                + "<![CDATA[ccinn-sample://media/sample-15s.mp4]]></MediaFile></MediaFiles></Linear></Creative></Creatives></InLine></Ad></VAST>"
            session.responseText = #"{"id":"r","seatbid":[{"bid":[{"id":"b","impid":"1","price":1,"mtype":2,"adm":""# + vast + #""}]}],"cur":"USD"}"#
            session.requestText = #"{"id":"r","imp":[{"id":"1","video":{"mimes":["video/mp4"],"w":320,"h":480}}],"app":{"bundle":"com.pub"},"device":{"ifa":""#
                + ConfirmedFollowTests.ifa + #"","ip":"45.231.253.66"}}"#
        }

        func render() async {
            await session.parseNow()
            session.render()
            _ = await eventually { self.session.phase == .ready }
        }

        func click() { session.fireManually(.videoClick(adIndex: 0)) }

        func redirect(_ url: String, to location: String, delay: Duration? = nil) {
            transport.answer(url, ScriptedTransport.Answer(status: 302, headers: ["Location": location], delay: delay))
        }

        func confirm() throws { session.confirmFollowRedirects(try #require(session.followConfirmation)) }
        func eventually(_ condition: () -> Bool) async -> Bool { await Wait.until(timeout: .seconds(60), condition) }
        /// But for the public listing a store screen asks for.
        var sent: [String] { transport.requests.map(\.url.absoluteString).filter { !StoreAnswers.isListing($0) } }
        var isStore: Bool { if case .store = session.foreground?.screen { true } else { false } }
        var navigations: [NetworkEntry] { monitor.liveEntries.filter { $0.category == .navigation } }
    }

    private func enterRealMode(_ session: AdSession) {
        session.requestRealMode()
        if let confirmation = session.realModeConfirmation { session.confirmRealMode(confirmation) }
    }

    @Test func askingSendsNothingConfirmingSendsTheClickOnly() async throws {
        let stage = Stage()
        stage.redirect(Self.link, to: Self.play)
        await stage.render()
        #expect(!stage.session.canFollowRedirects, "nothing is open")
        stage.click()
        #expect(stage.session.canFollowRedirects)
        stage.session.requestFollowRedirects()
        let confirmation = try #require(stage.session.followConfirmation)
        #expect(confirmation.host == "jump.example" && confirmation.url == Self.link && !confirmation.withholdsIdentifiers)
        await stage.monitor.waitUntilIdle()
        #expect(stage.sent.isEmpty, "asking sends nothing")

        try stage.confirm()
        #expect(stage.session.followConfirmation == nil && stage.session.foreground?.load == .following && !stage.session.canFollowRedirects)
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.sent == [Self.link], "no tracker, no notice, not the store")
        #expect(stage.session.mode == .simulated)
        // The click's navigation says what it came to; the request hangs under it, marked as the user's.
        let click = try #require(stage.navigations.first), request = try #require(stage.navigations.dropFirst().first)
        #expect(click.delivery == .simulated && click.note?.contains("opens Google Play") == true, "\(click.note ?? "")")
        #expect(request.parentID == click.id && request.delivery == .network && request.note?.contains("Sent at your request") == true)
        #expect(request.source == click.source && request.trigger == click.trigger)
    }

    @Test func cancellingSendsNothing() async throws {
        let stage = Stage()
        await stage.render()
        stage.click()
        stage.session.requestFollowRedirects()
        let confirmation = try #require(stage.session.followConfirmation)
        stage.session.cancelFollowRedirects()
        #expect(stage.session.followConfirmation == nil && stage.session.canFollowRedirects)
        stage.session.confirmFollowRedirects(confirmation)
        await stage.monitor.waitUntilIdle()
        #expect(stage.sent.isEmpty, "a cancelled confirmation confirms nothing")
    }

    /// Simulated mode sends nothing derived from the pasted request, the confirmed link included.
    @Test func thePastedRequestsIdentifiersAreWithheld() async throws {
        let link = "https://jump.example/click?ifa=[IFA]&ip=[DEVICEIP]&b=[APPBUNDLE]"
        let stage = Stage(click: link)
        await stage.render()
        stage.click()
        #expect(stage.navigations.first?.url.contains(Self.ifa) == true, "the recorded click shows what Real mode would send")
        stage.session.requestFollowRedirects()
        let confirmation = try #require(stage.session.followConfirmation)
        #expect(confirmation.withholdsIdentifiers && !confirmation.url.contains(Self.ifa) && !confirmation.url.contains("45.231.253.66"))
        stage.redirect(confirmation.url, to: Self.play)
        try stage.confirm()
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.sent == [confirmation.url] && confirmation.url.contains("ifa=-1") && confirmation.url.contains("com.pub"), "\(stage.sent)")

        let real = Stage(click: link)
        await real.render()
        enterRealMode(real.session)
        real.session.render()
        _ = await real.eventually { real.session.phase == .ready }
        real.click()
        try #require(await real.eventually { real.sent.contains { $0.contains("jump.example") } })
        #expect(real.sent.contains { $0.contains("jump.example") && $0.contains(Self.ifa) }, "Real mode, confirmed, sends them")
    }


    @Test func aConfirmationIsUsedOnce() async throws {
        let stage = Stage()
        stage.redirect(Self.link, to: "https://next.example/", delay: .milliseconds(100))
        stage.redirect("https://next.example/", to: Self.play)
        await stage.render()
        stage.click()
        stage.session.requestFollowRedirects()
        let confirmation = try #require(stage.session.followConfirmation)
        stage.session.confirmFollowRedirects(confirmation)
        stage.session.confirmFollowRedirects(confirmation)
        stage.session.requestFollowRedirects()
        #expect(stage.session.followConfirmation == nil, "it is being followed")
        try #require(await stage.eventually { stage.isStore })
        stage.session.confirmFollowRedirects(confirmation)
        await stage.monitor.waitUntilIdle()
        #expect(stage.sent == [Self.link, "https://next.example/"])
    }

    /// Whatever changes the click voids its confirmation.
    @Test(arguments: ["back", "click", "offline", "real", "reset", "render", "device"])
    func aStaleConfirmationSendsNothing(how: String) async throws {
        let stage = Stage()
        await stage.render()
        stage.click()
        stage.session.requestFollowRedirects()
        let confirmation = try #require(stage.session.followConfirmation)
        switch how {
        case "back": stage.session.returnToApp()
        case "click": stage.click()
        case "offline": stage.session.useOfflineMode()
        case "real": enterRealMode(stage.session)
        case "reset": stage.session.reset()
        case "render": stage.session.render()
        default: stage.session.device = RendererFixtures.phone
        }
        #expect(stage.session.followConfirmation == nil, "the question goes away")
        stage.session.confirmFollowRedirects(confirmation)
        try await Task.sleep(for: .milliseconds(100))
        #expect(stage.sent.filter { $0.contains("jump.example") }.isEmpty, "\(how): \(stage.sent)")
        stage.session.reset()
    }

    @Test func onlySimulatedModeOffersIt() async throws {
        let offline = Stage()
        offline.monitor.offline = true
        await offline.render()
        offline.click()
        #expect(offline.session.foreground != nil && !offline.session.canFollowRedirects, "Offline loads nothing")
        offline.session.requestFollowRedirects()
        #expect(offline.session.followConfirmation == nil)

        let tv = Stage(device: RendererFixtures.tv)
        await tv.render()
        tv.click()
        #expect(!tv.session.canFollowRedirects)

        let store = Stage(click: Self.play)
        await store.render()
        store.click()
        #expect(store.isStore && !store.session.canFollowRedirects, "nothing to follow")
    }

    /// What stops a chain stops a confirmed one.
    @Test(arguments: ["back", "offline", "reset"])
    func aConfirmedChainIsStopped(how: String) async throws {
        let stage = Stage()
        stage.redirect(Self.link, to: "https://next.example/", delay: .seconds(60))
        await stage.render()
        stage.click()
        stage.session.requestFollowRedirects()
        try stage.confirm()
        try #require(await stage.eventually { stage.sent == [Self.link] })
        let request = try #require(stage.navigations.last)
        switch how {
        case "back": stage.session.returnToApp()
        case "offline": stage.session.useOfflineMode()
        default: stage.session.reset()
        }
        try #require(await stage.eventually { stage.monitor.entry(id: request.id)?.state != .pending })
        #expect(stage.sent == [Self.link])
    }

    /// A chain that ends on an intent's browser fallback goes on under the same confirmation.
    @Test func oneConfirmationCoversTheWholeChain() async throws {
        let stage = Stage()
        stage.redirect(Self.link, to: "intent://p#Intent;scheme=shop;package=com.shop;S.browser_fallback_url=https%3A%2F%2Ffb.example%2F;end")
        stage.redirect("https://fb.example/", to: Self.play)
        stage.session.appsInstalled = false
        await stage.render()
        stage.click()
        stage.session.requestFollowRedirects()
        try stage.confirm()
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.sent == [Self.link, "https://fb.example/"])
    }

    /// The reported click server, from Simulated mode: one request, then the page's own redirect.
    @Test func aPageThatRedirectsItselfIsCoveredToo() async throws {
        let stage = Stage()
        stage.transport.answer(Self.link, ScriptedTransport.Answer(status: 200, headers: ["Content-Type": "text/html"], body: "<script>"))
        stage.pages.redirects[Self.link] = [PageRedirect(url: Self.play, method: "GET")]
        await stage.render()
        stage.click()
        stage.session.requestFollowRedirects()
        try stage.confirm()
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.sent == [Self.link])
    }

    /// A link the creative opened itself carries nothing of the request.
    @Test func aCreativesOwnLinkCanBeFollowed() async throws {
        let stage = Stage()
        stage.redirect("https://creative.example/", to: Self.play)
        await stage.render()
        stage.session.navigate(to: "https://creative.example/", trigger: "mraid.open", source: "creative")
        stage.session.requestFollowRedirects()
        #expect(stage.session.followConfirmation?.withholdsIdentifiers == false)
        try stage.confirm()
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.sent == ["https://creative.example/"])
    }
}

/// The button on the device and what the question says.
@MainActor
@Suite("Follow redirects: button and question")
struct FollowQuestionTests {
    @Test func theQuestionNamesTheHostAndWhatIsWithheld() {
        func message(_ withholds: Bool) -> String {
            FollowConfirmationAlert.message(FollowConfirmation(foregroundID: UUID(), url: "https://jump.example/c", host: "jump.example",
                                                               withholdsIdentifiers: withholds))
        }
        #expect(message(false).contains("jump.example") && message(false).contains("counts a click") && !message(false).contains("-1"))
        #expect(message(true).contains("sent as -1"))
    }

    /// A real click on the button asks. Only the button is clicked, and it is no AppKit control: on macOS 15 a mouse-down on
    /// one (a bordered button, selectable text) waits in its own event loop for a mouse-up the test sends only afterwards.
    @Test func theButtonAsks() async throws {
        var asked = 0
        let window = ClickWindow(FollowRedirectsButton { asked += 1 }, size: CGSize(width: 240, height: 80))
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(300))
        window.click(x: 120, y: 40)
        #expect(await Wait.until(timeout: .seconds(60)) { asked == 1 })
    }

    @Test func theButtonIsDrawnOnlyWhereItIsOffered() async throws {
        let layout = ScreenLayout(device: RendererFixtures.android, landscape: false, folded: false, spanned: false)
        let size = CGSize(width: 412, height: 500)
        func picture(offered: Bool) async throws -> Data {
            let window = ClickWindow(AppJumpView(foreground: DeviceForeground(screen: .browser(WebPage(url: "https://jump.example/", host: "jump.example", parameters: [])),
                                                                              platform: .android, usedFallback: false, openedOnMac: false),
                                                 layout: layout, size: size, publisherApp: "P", onBack: {}, onFollow: offered ? {} : nil), size: size)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(300))
            let content = try #require(window.window.contentView)
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            return try #require(bitmap.tiffRepresentation)
        }
        let without = try await picture(offered: false), with = try await picture(offered: true)
        #expect(with != without, "no dead button where it is not offered")
    }
}
