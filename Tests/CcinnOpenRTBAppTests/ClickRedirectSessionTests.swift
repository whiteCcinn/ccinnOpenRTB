import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// A click-through's redirects on the device: what opens at their end, and what is (not) sent on the way. A page the chain
/// ends on is shown live in Real mode (`LandingPageTests`); where a page redirects itself without reaching anything — the
/// runner — is what Simulated mode does after "Follow redirects…" (`confirms`).
@MainActor
@Suite("Click-through redirects (session)")
struct ClickRedirectSessionTests {
    private static let link = "https://jump.example/click/1?t=a.b"
    private static let play = "https://play.google.com/store/apps/details?id=com.example.shorts&referrer=source%3DDSP%26c%3D1"

    @MainActor
    private final class Stage {
        let transport = ScriptedTransport()
        let monitor: NetworkMonitor
        let browser = RecordingBrowser()
        let pages = FakePages()
        let session: AdSession
        /// Simulated mode, each click followed at the user's word.
        let confirms: Bool

        init(click url: String, fallback: String? = nil, device: DeviceProfile, opensOnMac: Bool = false, confirms: Bool = false) {
            self.confirms = confirms
            monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
            var services = Fixtures.services(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]), recorder: KitRecorder())
            let base = services.trackingRequests
            services.trackingRequests = { event, candidate, native, vast, context, options in
                base(event, candidate, native, vast, context, options).map { request in
                    guard request.category == .navigation else { return request }
                    var navigation = request
                    navigation.url = url
                    navigation.template = url
                    navigation.fallback = fallback
                    return navigation
                }
            }
            session = AdSession(services: services, monitor: monitor, clock: ManualSessionClock(), browser: browser,
                                opensClickThroughs: { opensOnMac }, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() },
                                makePageRunner: { [pages] in pages.make() })
            session.device = device
        }

        func redirect(_ url: String, to location: String, delay: Duration? = nil) {
            transport.answer(url, ScriptedTransport.Answer(status: 302, headers: ["Location": location], delay: delay))
        }

        func page(_ url: String, status: Int = 200) {
            transport.answer(url, ScriptedTransport.Answer(status: status, headers: ["Content-Type": "text/html"], body: "<html>"))
        }

        func render(real: Bool? = nil) async {
            let real = real ?? !confirms
            session.responseText = "response"
            await session.parseNow()
            if real {
                session.requestRealMode()
                if let confirmation = session.realModeConfirmation { session.confirmRealMode(confirmation) }
            }
            session.render()
            _ = await Wait.until(timeout: .seconds(60)) { self.session.phase == .ready }
        }

        func click() {
            session.fireManually(.click(assetID: nil))
            guard confirms else { return }
            session.requestFollowRedirects()
            if let question = session.followConfirmation { session.confirmFollowRedirects(question) }
        }

        /// The requests that were not the ad's own trackers, nor the public listing a store screen asks for.
        func navigated(to hosts: [String]) -> [String] {
            transport.requests.map(\.url.absoluteString).filter { url in hosts.contains { url.contains($0) } && !StoreAnswers.isListing(url) }
        }

        var navigations: [NetworkEntry] { monitor.liveEntries.filter { $0.category == .navigation } }
        func eventually(_ condition: () -> Bool) async -> Bool { await Wait.until(timeout: .seconds(60), condition) }
        var isStore: Bool { if case .store = session.foreground?.screen { true } else { false } }
        var load: DeviceForeground.PageLoad? { session.foreground?.load }
    }

    /// The reported bid's chain: a click server, then Google Play.
    @Test func onAndroidAClickServerEndsInGooglePlay() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: Self.play)
        await stage.render()
        stage.click()
        #expect(stage.load == .following, "the browser is at work")
        #expect(stage.session.renderRequest?.covered == true)
        try #require(await stage.eventually { stage.isStore })
        guard case let .store(page)? = stage.session.foreground?.screen else { return }
        #expect(page.store == .googlePlay && page.appID == "com.example.shorts")
        #expect(page.parameters.first { $0.name == "referrer" }?.value == "source=DSP&c=1")
        #expect(stage.navigated(to: ["jump.example", "play.google.com"]) == [Self.link], "one request: Google Play is the store's")
        #expect(stage.navigations.count == 2)
        let root = try #require(stage.navigations.first), hop = try #require(stage.navigations.last)
        #expect(root.url == Self.link && root.state == .completed(status: 302) && hop.parentID == root.id && hop.delivery == .simulated)
        #expect(root.note?.contains("opens Google Play (com.example.shorts)") == true, "\(root.note ?? "")")
        #expect(stage.session.lifecycleLog.contains { $0.origin == "device" && $0.label.contains("opens Google Play") })
        #expect(stage.transport.requests.first { $0.url.absoluteString == Self.link }?.headers["User-Agent"] == RendererFixtures.android.userAgent)
    }

    @Test func onAniPhoneGooglePlayIsAWebPage() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.phone)
        stage.redirect(Self.link, to: Self.play)
        stage.page(Self.play)
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.load == .shown(status: 200, redirects: 1) && stage.session.landing != nil })
        if case let .browser(page)? = stage.session.foreground?.screen { #expect(page.url == Self.play) } else { Issue.record("not the browser") }
        #expect(stage.session.foreground?.clickedURL == Self.link)
    }

    @Test(arguments: [("market://details?id=com.example.shorts", "opens Google Play"), ("lazada://product/1", "Lazada"),
                      ("intent://p/1#Intent;scheme=shop;package=com.shop.app;end", "com.shop.app")])
    func aDeviceLinkAtTheEndOpens(target: String, said: String) async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: target)
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.load == nil && stage.session.foreground != nil })
        if case .browser? = stage.session.foreground?.screen { Issue.record("still the browser") }
        #expect(stage.navigations.first?.note?.contains(said) == true, "\(stage.navigations.first?.note ?? "")")
        #expect(stage.navigated(to: ["jump.example"]) == [Self.link])
    }

    @Test func nothingOpensAMarketLinkOnAniPhone() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.phone)
        stage.redirect(Self.link, to: "market://details?id=com.a")
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.session.clickThroughNotice != nil })
        #expect(stage.session.foreground == nil)
        #expect(stage.session.clickThroughNotice?.text.contains("No app on iOS opens market: links") == true)
    }

    /// An intent whose app is missing sends the browser to its fallback page, whose redirects are followed in turn.
    @Test func anIntentsBrowserFallbackIsFollowed() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: "intent://p#Intent;scheme=shop;package=com.shop;S.browser_fallback_url=https%3A%2F%2Ffb.example%2F;end")
        stage.redirect("https://fb.example/", to: Self.play)
        stage.session.appsInstalled = false
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.navigated(to: ["jump.example", "fb.example", "play.google.com"]) == [Self.link, "https://fb.example/"])
    }

    /// Intents that fall back to each other's pages for ever stop.
    @Test func endlessFallbacksStop() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: "intent://p#Intent;scheme=shop;package=com.shop;S.browser_fallback_url=https%3A%2F%2Fjump.example%2Fclick%2F1%3Ft%3Da.b;end")
        stage.session.appsInstalled = false
        await stage.render()
        stage.click()
        try #require(await stage.eventually { if case .stopped = stage.load { true } else { false } })
        #expect(stage.navigated(to: ["jump.example"]) == [Self.link], "a click server is requested once per click")
        if case let .stopped(reason, _)? = stage.load { #expect(reason.contains("already requested")) }
    }

    /// The link's app is missing: the bid's fallback opens, and its redirects are followed; the link is recorded too.
    @Test func theBidsFallbackIsFollowed() async throws {
        let stage = Stage(click: "lazada://product/1", fallback: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: Self.play)
        stage.session.appsInstalled = false
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.session.foreground?.usedFallback == true)
        let deepLink = try #require(stage.navigations.first { $0.url == "lazada://product/1" })
        #expect(stage.navigations.first { $0.url == Self.link }?.parentID == deepLink.id)
    }

    /// The fallback is tried once: a chain that started on it and ends where nothing opens must not request it again (a
    /// second click).
    @Test func theBidsFallbackIsNotRequestedTwice() async throws {
        let stage = Stage(click: "lazada://product/1", fallback: Self.link, device: RendererFixtures.phone)
        stage.redirect(Self.link, to: "market://details?id=com.a")
        stage.session.appsInstalled = false
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.session.clickThroughNotice != nil })
        await stage.monitor.waitUntilIdle()
        #expect(stage.navigated(to: ["jump.example"]) == [Self.link])
        #expect(stage.session.foreground == nil)
    }

    /// The link opens and redirects to an app that is missing: the bid's fallback, not used yet, opens.
    @Test func anUnusedFallbackCatchesTheEndOfTheChain() async throws {
        let stage = Stage(click: Self.link, fallback: "https://fb.example/", device: RendererFixtures.android)
        stage.redirect(Self.link, to: "lazada://product/1")
        stage.page("https://fb.example/")
        stage.session.appsInstalled = false
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.load == .shown(status: 200, redirects: 1) })
        #expect(stage.session.foreground?.usedFallback == true && stage.session.foreground?.clickedURL == Self.link)
        #expect(stage.navigated(to: ["jump.example", "fb.example"]) == [Self.link, "https://fb.example/"])
    }

    @Test func failuresAreSaidOnTheDevice() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: "https://dead.example/x")
        await stage.render()
        stage.click()
        try #require(await stage.eventually { if case .stopped = stage.load { true } else { false } })
        if case let .browser(page)? = stage.session.foreground?.screen { #expect(page.url == "https://dead.example/x") }
        if case let .stopped(reason, redirects)? = stage.load { #expect(redirects == 1 && !reason.isEmpty) }
    }

    @Test(arguments: [true, false])
    func simulatedAndOfflineSendNothing(offline: Bool) async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: Self.play)
        if offline { stage.monitor.offline = true }
        await stage.render(real: false)
        stage.click()
        await stage.monitor.waitUntilIdle()
        #expect(stage.transport.requests.isEmpty)
        #expect(stage.load == nil && stage.navigations.map(\.url) == [Self.link])
        if case let .browser(page)? = stage.session.foreground?.screen { #expect(page.url == Self.link) } else { Issue.record("not the browser") }
    }

    /// The Mac's browser opens the link and follows it; the simulator requesting it too would be a second click.
    @Test func whatTheMacsBrowserOpensIsNotRequestedToo() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android, opensOnMac: true)
        stage.redirect(Self.link, to: Self.play)
        await stage.render()
        stage.click()
        await stage.monitor.waitUntilIdle()
        #expect(stage.browser.opened == [URL(string: Self.link)])
        #expect(stage.navigated(to: ["jump.example", "play.google.com"]).isEmpty)
        #expect(stage.session.foreground?.openedOnMac == true)
    }

    @Test func aConnectedTVFollowsNothing() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.tv)
        await stage.render()
        stage.click()
        stage.session.navigate(to: Self.link, trigger: "mraid.open", source: "creative")
        await stage.monitor.waitUntilIdle()
        #expect(stage.navigated(to: ["jump.example"]).isEmpty)
    }

    /// What ends a chain early: no further hop is sent, and the late answer changes nothing on the device.
    @Test(arguments: ["back", "simulated", "reset", "render"])
    func stoppedOnTheWay(how: String) async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: "https://next.example/", delay: .seconds(60))
        stage.page("https://next.example/")
        await stage.render()
        stage.click()
        try #require(await stage.eventually { !stage.navigated(to: ["jump.example"]).isEmpty })
        switch how {
        case "back": stage.session.returnToApp()
        case "simulated": stage.session.useSimulatedMode()
        case "reset": stage.session.reset()
        default: stage.session.render()
        }
        let root = try #require(stage.navigations.first)
        try #require(await stage.eventually { stage.monitor.entry(id: root.id)?.state != .pending })
        if case .failed? = stage.monitor.entry(id: root.id)?.state {} else { Issue.record("\(String(describing: stage.monitor.entry(id: root.id)?.state))") }
        #expect(stage.navigated(to: ["next.example"]).isEmpty)
        if how == "simulated" {
            try #require(await stage.eventually { if case .stopped = stage.load { true } else { false } })
        } else {
            #expect(stage.session.foreground == nil)
        }
    }

    /// Another click replaces the chain: the browser leaves the first page for the second.
    @Test func anotherClickReplacesTheChain() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: "https://next.example/", delay: .seconds(60))
        await stage.render()
        stage.click()
        try #require(await stage.eventually { !stage.navigated(to: ["jump.example"]).isEmpty })
        stage.page("https://second.example/")
        stage.session.navigate(to: "https://second.example/", trigger: "mraid.open", source: "creative")
        try #require(await stage.eventually { stage.load == .shown(status: 200, redirects: 0) })
        if case let .browser(page)? = stage.session.foreground?.screen { #expect(page.url == "https://second.example/") }
        if case .failed? = stage.navigations.first?.state {} else { Issue.record("the first chain goes on") }
    }

    /// The replaced chain's answer (its cancellation) arrives while the second page is still loading: it changes nothing.
    @Test func aReplacedChainsAnswerIsNobodys() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: "https://next.example/", delay: .seconds(60))
        stage.redirect("https://second.example/", to: "https://third.example/", delay: .seconds(60))
        await stage.render()
        stage.click()
        try #require(await stage.eventually { !stage.navigated(to: ["jump.example"]).isEmpty })
        let first = try #require(stage.navigations.first)
        stage.session.navigate(to: "https://second.example/", trigger: "mraid.open", source: "creative")
        try #require(await stage.eventually { stage.monitor.entry(id: first.id)?.state != .pending && !stage.navigated(to: ["second.example"]).isEmpty })
        try await Task.sleep(for: .milliseconds(200))
        #expect(stage.load == .following)
        if case let .browser(page)? = stage.session.foreground?.screen { #expect(page.url == "https://second.example/") } else { Issue.record("not the browser") }
        stage.session.reset()
    }

    /// The ad's viewability stays paused behind the browser, the store and the app, through the whole chain.
    @Test func theAdStaysCoveredThroughTheChain() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.redirect(Self.link, to: Self.play)
        await stage.render()
        stage.click()
        #expect(stage.session.exposedFraction == 0)
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.session.exposedFraction == 0)
        stage.session.returnToApp()
        #expect(stage.session.exposedFraction == 1)
    }

    // MARK: A page that redirects itself

    /// The reported click server: HTTP 200 and a script.
    @Test func aPageThatRedirectsItselfContinuesTheClick() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android, confirms: true)
        stage.page(Self.link)
        stage.pages.redirects[Self.link] = [PageRedirect(url: Self.play, method: "GET")]
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.isStore })
        guard case let .store(page)? = stage.session.foreground?.screen else { return }
        #expect(page.appID == "com.example.shorts" && page.parameters.first { $0.name == "referrer" }?.value == "source=DSP&c=1")
        #expect(stage.pages.ran == [NavigationDocument(url: Self.link, html: "<html>")], "the page received, not requested again")
        #expect(stage.navigated(to: ["jump.example", "play.google.com"]) == [Self.link])
        #expect(stage.navigations.first?.note == "The page redirects itself → A Google Play link: opens Google Play (com.example.shorts)")
        #expect(stage.navigations.last?.url == Self.play && stage.navigations.last?.delivery == .simulated && stage.navigations.last?.parentID == stage.navigations.first { $0.delivery == .network }?.id, "under the request that was sent")
        #expect(stage.session.foreground?.clickedURL == Self.link)
    }

    @Test func theDeviceSaysThePageRuns() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android, confirms: true)
        stage.redirect(Self.link, to: "https://page.example/")
        stage.page("https://page.example/")
        stage.pages.holding = ["https://page.example/"]
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.load == .running(status: 200, redirects: 1) && !stage.pages.ran.isEmpty })
        if case let .browser(page)? = stage.session.foreground?.screen { #expect(page.url == "https://page.example/") }
        stage.pages.go(nil)
        #expect(stage.load == .page(status: 200, redirects: 1), "it stays")
    }

    /// Pages and redirects in turn, each requested once.
    @Test func aPageCanGoToAnotherPage() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android, confirms: true)
        stage.page(Self.link)
        stage.pages.redirects[Self.link] = [PageRedirect(url: "https://two.example/", method: "GET")]
        stage.redirect("https://two.example/", to: "https://three.example/")
        stage.page("https://three.example/")
        stage.pages.redirects["https://three.example/"] = [PageRedirect(url: "market://details?id=com.a", method: "GET")]
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.navigated(to: ["jump.example", "two.example", "three.example"]) == [Self.link, "https://two.example/", "https://three.example/"])
        #expect(stage.navigations.first?.note?.hasPrefix("The page redirects itself → 1 redirect → The page redirects itself → ") == true,
                "\(stage.navigations.first?.note ?? "")")
    }

    /// The click server's page reloading itself, or a later page going back to it, would be a second click.
    @Test(arguments: [true, false])
    func aPageNeverRequestsTheClickAgain(directly: Bool) async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android, confirms: true)
        stage.page(Self.link)
        if directly {
            stage.pages.redirects[Self.link] = [PageRedirect(url: Self.link, method: "GET")]
        } else {
            stage.pages.redirects[Self.link] = [PageRedirect(url: "https://two.example/", method: "GET")]
            stage.page("https://two.example/")
            stage.pages.redirects["https://two.example/"] = [PageRedirect(url: Self.link, method: "GET")]
        }
        await stage.render()
        stage.click()
        try #require(await stage.eventually { if case .stopped = stage.load { true } else { false } })
        #expect(stage.navigated(to: ["jump.example"]) == [Self.link])
        if case let .stopped(reason, _)? = stage.load { #expect(reason.contains("already requested")) }
    }

    @Test func endlessPagesStop() async throws {
        let stage = Stage(click: "https://endless.example/0", device: RendererFixtures.android, confirms: true)
        for index in 0...AdSession.maxFollowedPages + 2 {
            stage.page("https://endless.example/\(index)")
            stage.pages.redirects["https://endless.example/\(index)"] = [PageRedirect(url: "https://endless.example/\(index + 1)", method: "GET")]
        }
        await stage.render()
        stage.click()
        try #require(await stage.eventually { if case .stopped = stage.load { true } else { false } })
        #expect(stage.navigated(to: ["endless.example"]).count == AdSession.maxFollowedPages)
    }

    @Test func theRefreshHeaderIsFollowedWithoutRunningThePage() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.transport.answer(Self.link, ScriptedTransport.Answer(status: 200, headers: ["Content-Type": "text/html", "Refresh": "0; url=" + Self.play], body: "<p>"))
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.isStore })
        #expect(stage.pages.ran.isEmpty && stage.navigated(to: ["jump.example"]) == [Self.link])
    }

    /// A page that tries the app's link, which nothing opens, then the web.
    @Test func aLinkNothingOpensIsPassedOver() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android, confirms: true)
        stage.page(Self.link)
        stage.pages.redirects[Self.link] = [PageRedirect(url: "shop://p/1", method: "GET"), PageRedirect(url: Self.play, method: "GET")]
        stage.session.appsInstalled = false
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.isStore })

        let installed = Stage(click: Self.link, device: RendererFixtures.android, confirms: true)
        installed.page(Self.link)
        installed.pages.redirects = stage.pages.redirects
        await installed.render()
        installed.click()
        try #require(await installed.eventually { if case .app = installed.session.foreground?.screen { true } else { false } })
    }

    @Test func onlyALinkNothingOpens() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.phone, confirms: true)
        stage.page(Self.link)
        stage.pages.redirects[Self.link] = [PageRedirect(url: "market://details?id=com.a", method: "GET")]
        await stage.render()
        stage.click()
        try #require(await stage.eventually { if case .stopped = stage.load { true } else { false } })
        if case let .stopped(reason, _)? = stage.load { #expect(reason.contains("No app on iOS opens market: links")) }
        #expect(stage.session.clickThroughNotice == nil, "the browser keeps its page")

        // The bid's fallback, when it has one, opens instead.
        let fallback = Stage(click: Self.link, fallback: "https://fb.example/", device: RendererFixtures.phone, confirms: true)
        fallback.page(Self.link)
        fallback.page("https://fb.example/")
        fallback.pages.redirects = stage.pages.redirects
        await fallback.render()
        fallback.click()
        try #require(await fallback.eventually { if case .page = fallback.load { true } else { false } })
        #expect(fallback.session.foreground?.usedFallback == true && fallback.navigated(to: ["fb.example"]) == ["https://fb.example/"])
    }

    @Test func aFormIsNotFollowed() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android, confirms: true)
        stage.page(Self.link)
        stage.pages.redirects[Self.link] = [PageRedirect(url: "https://next.example/", method: "POST")]
        await stage.render()
        stage.click()
        try #require(await stage.eventually { if case .stopped = stage.load { true } else { false } })
        if case let .stopped(reason, _)? = stage.load { #expect(reason.contains("form (POST)")) }
        #expect(stage.navigated(to: ["next.example"]).isEmpty)
    }

    @Test func onlyHTMLRuns() async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android)
        stage.transport.answer(Self.link, ScriptedTransport.Answer(status: 200, headers: ["Content-Type": "application/json"], body: "{}"))
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.load == .page(status: 200, redirects: 0) })
        #expect(stage.pages.ran.isEmpty)
    }

    /// What ends a chain ends a running page, and where it goes afterwards is nobody's.
    @Test(arguments: ["back", "offline", "reset", "render", "click"])
    func aRunningPageIsStopped(how: String) async throws {
        let stage = Stage(click: Self.link, device: RendererFixtures.android, confirms: true)
        stage.page(Self.link)
        stage.pages.holding = [Self.link]
        await stage.render()
        stage.click()
        try #require(await stage.eventually { !stage.pages.ran.isEmpty })
        switch how {
        case "back": stage.session.returnToApp()
        case "simulated": stage.session.useSimulatedMode()
        case "offline": stage.session.useOfflineMode()
        case "reset": stage.session.reset()
        case "click": stage.session.navigate(to: "lazada://p", trigger: "mraid.open", source: "creative")
        default: stage.session.render()
        }
        #expect(stage.pages.stops >= 1, "\(how): the page is taken down at once")
        stage.pages.go(Self.play)
        #expect(!stage.isStore, "\(how)")
        if how == "offline" {
            if case .stopped? = stage.load {} else { Issue.record("\(how): \(String(describing: stage.load))") }
        }
    }
}
