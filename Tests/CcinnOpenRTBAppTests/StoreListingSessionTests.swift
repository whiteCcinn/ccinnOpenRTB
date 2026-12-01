import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// A click-through that opens a store, in a session with the real kit: the app's listing is the only thing it adds to what
/// is sent.
@MainActor
@Suite("Store listings (session)")
struct StoreListingSessionTests {
    private static let jump = "https://jump.example/click/1"

    /// A VAST bid whose ClickThrough is `click`, and a pasted request with identifiers.
    @MainActor
    private final class Stage {
        let transport = StoreTransport()
        let monitor: NetworkMonitor
        let session: AdSession

        init(click: String, device: DeviceProfile = RendererFixtures.android, ifa: String = "6032fc13-b01d-4ff2-b874-4e42bd851b82", ifaType: String = "aaid",
             opensOnMac: Bool = false) {
            monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
            monitor.requestTimeout = 300  // nothing here ends by a timeout
            session = AdSession(services: .live, monitor: monitor, clock: ManualSessionClock(), browser: RecordingBrowser(),
                                opensClickThroughs: { opensOnMac }, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() },
                                makePageRunner: { FakePages().make() })
            session.device = device
            let vast = "<VAST version=\\\"3.0\\\"><Ad id=\\\"a\\\"><InLine><AdSystem>D</AdSystem><AdTitle>T</AdTitle>"
                + "<Impression><![CDATA[https://imp.example/i]]></Impression><Creatives><Creative><Linear><Duration>00:00:15</Duration>"
                + "<VideoClicks><ClickThrough><![CDATA[\(click)]]></ClickThrough><ClickTracking><![CDATA[https://track.example/c]]></ClickTracking></VideoClicks>"
                + "<MediaFiles><MediaFile delivery=\\\"progressive\\\" type=\\\"video/mp4\\\" width=\\\"320\\\" height=\\\"480\\\">"
                + "<![CDATA[ccinn-sample://media/sample-15s.mp4]]></MediaFile></MediaFiles></Linear></Creative></Creatives></InLine></Ad></VAST>"
            session.responseText = #"{"id":"r","seatbid":[{"bid":[{"id":"b","impid":"1","price":1,"mtype":2,"adm":""# + vast + #""}]}],"cur":"USD"}"#
            session.requestText = #"{"id":"r","imp":[{"id":"1","video":{"mimes":["video/mp4"],"w":320,"h":480}}],"app":{"bundle":"com.pub"},"device":{"ifa":""#
                + ifa + #"","ip":"45.231.253.66","ext":{"ifa_type":""# + ifaType + #""}}}"#
            StoreAnswers.serve(transport)
            transport.answer(StoreListingSessionTests.jump, StoreTransport.Answer(status: 302))
        }

        func render(real: Bool = false) async {
            await session.parseNow()
            if real {
                session.requestRealMode()
                if let confirmation = session.realModeConfirmation { session.confirmRealMode(confirmation) }
            }
            session.render()
            _ = await eventually { self.session.phase == .ready }
        }

        func click() { session.fireManually(.videoClick(adIndex: 0)) }
        func eventually(_ condition: () -> Bool) async -> Bool { await Wait.until(timeout: .seconds(60), condition) }
        func settled() async -> Bool {
            await eventually {
                self.state != .loading && self.session.storeListings.page?.images.values.contains(.loading) != true && self.monitor.inFlightCount == 0
            }
        }

        var state: StoreListingPage.State? { session.storeListings.page?.state }
        var navigations: [NetworkEntry] { monitor.liveEntries.filter { $0.category == .navigation } }
        var listings: [NetworkEntry] { monitor.liveEntries.filter { $0.trigger == StoreListingLoader.trigger } }
        var sentToStores: [String] { transport.sent.filter { $0.contains("google") || $0.contains("apple") || $0.contains("mzstatic") } }
    }

    @Test func inSimulatedModeOnlyTheListingIsSent() async throws {
        let stage = Stage(click: StoreAnswers.playClick)
        await stage.render()
        stage.click()
        try #require(await stage.settled())
        #expect(stage.session.storeListings.page?.listing?.name == "Paper Boats")
        #expect(stage.transport.sent.count == 7 && stage.transport.sent.first == StoreAnswers.playListing, "\(stage.transport.sent)")
        #expect(!stage.transport.sent.contains { $0.contains("referrer") || $0.contains("track.example") || $0.contains("imp.example") })
        // The listing hangs under the click, its pictures under the listing.
        let click = try #require(stage.navigations.first), listing = try #require(stage.listings.first)
        #expect(click.url == StoreAnswers.playClick && click.delivery == .simulated && listing.parentID == click.id)
        let tree = NetworkTree.build(stage.monitor.liveEntries)
        let clickNode = try #require(tree.first { $0.id == click.id })
        #expect(clickNode.children?.map(\.id) == [listing.id] && clickNode.children?.first?.children?.count == 6)
    }

    @Test func anIPhonesAppStoreSheetAsksTheLookup() async throws {
        let stage = Stage(click: "https://apps.apple.com/us/app/paper-boats/id1234567890?pt=1&ct=campaign-42&mt=8", device: RendererFixtures.phone)
        await stage.render()
        stage.click()
        try #require(await stage.settled())
        #expect(stage.session.storeListings.page?.listing?.name == "Paper Boats | Sail")
        #expect(stage.transport.sent.first == StoreAnswers.appStoreListing && !stage.transport.sent.contains { $0.contains("campaign") })
    }

    @Test func offlineNothingIsSent() async throws {
        let stage = Stage(click: StoreAnswers.playClick)
        stage.session.choose(.offline)
        await stage.render()
        stage.click()
        try #require(await stage.settled())
        #expect(stage.state == .unavailable(.offline) && stage.transport.sent.isEmpty)
        #expect(stage.listings.map(\.delivery) == [.offline])
    }

    /// Whatever ends the screen ends its listing; the answer on its way changes nothing.
    @Test(arguments: ["back", "render", "reset", "lose", "device", "click"])
    func theListingEndsWithItsScreen(how: String) async throws {
        let stage = Stage(click: StoreAnswers.playClick)
        StoreAnswers.serve(stage.transport, held: true)
        await stage.render()
        stage.click()
        try #require(await stage.eventually { stage.transport.count(StoreAnswers.playListing) == 1 })
        #expect(stage.state == .loading)
        switch how {
        case "back": stage.session.returnToApp()
        case "render": stage.session.render()
        case "reset": stage.session.reset()
        case "lose": stage.session.lose(.lostToHigherBid)
        case "device": stage.session.device = RendererFixtures.phone
        default: stage.session.navigate(to: "https://landing.example/", trigger: "mraid.open", source: "creative")
        }
        #expect(stage.session.storeListings.page == nil, "at once")
        try #require(await stage.eventually { stage.transport.cancelled == [StoreAnswers.playListing] }, "the request is stopped")
        let sent = stage.transport.sent
        stage.transport.release(StoreAnswers.playListing)
        try #require(await stage.eventually { stage.monitor.inFlightCount == 0 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(stage.session.storeListings.page == nil && stage.transport.sent == sent)
        let entry = try #require(stage.listings.first)
        #expect(entry.state != .pending, "its entry is finished: \(entry.state)")
    }

    // MARK: Chains

    @Test func aConfirmedChainEndsInTheStoresListing() async throws {
        let stage = Stage(click: Self.jump)
        stage.transport.answer(Self.jump, StoreTransport.Answer(status: 302))
        await stage.render()
        stage.click()
        #expect(stage.session.storeListings.page == nil, "the browser is no store")
        stage.session.requestFollowRedirects()
        stage.transport.answer(Self.jump, StoreTransport.Answer(status: 302, location: StoreAnswers.playClick))
        stage.session.confirmFollowRedirects(try #require(stage.session.followConfirmation))
        try #require(await stage.eventually { stage.session.storeListings.page?.listing != nil })
        try #require(await stage.settled())
        #expect(stage.transport.sent.prefix(2) == [Self.jump, StoreAnswers.playListing], "the chain, then the listing: never the store's link")
        let followed = try #require(stage.navigations.first { $0.url == Self.jump && $0.delivery == .network })
        #expect(stage.listings.first?.parentID == followed.id, "under the request that led to the store")
    }

    @Test func aRealModeChainEndsInTheStoresListing() async throws {
        let stage = Stage(click: Self.jump)
        stage.transport.answer(Self.jump, StoreTransport.Answer(status: 302, location: StoreAnswers.playClick))
        await stage.render(real: true)
        stage.click()
        try #require(await stage.eventually { stage.session.storeListings.page?.listing != nil })
        #expect(stage.session.foreground?.clickedURL == Self.jump)
        #expect(!stage.transport.sent.contains(StoreAnswers.playClick))
    }

    /// What a Real-mode chain led to may carry the request's values: once Real mode is left, nothing more is asked for.
    @Test func leavingRealModeStopsAChainsListing() async throws {
        let stage = Stage(click: Self.jump)
        stage.transport.answer(Self.jump, StoreTransport.Answer(status: 302, location: StoreAnswers.playClick))
        stage.transport.answer(StoreAnswers.playListing, StoreTransport.Answer(status: 503))
        await stage.render(real: true)
        stage.click()
        try #require(await stage.eventually { stage.state?.canRetry == true })
        stage.session.choose(.simulated)
        stage.session.storeListings.retry()
        try #require(await stage.settled())
        #expect(stage.state == .unavailable(.withheld) && stage.transport.count(StoreAnswers.playListing) == 1)
    }

    // MARK: The pasted request's values

    /// An app id made of the pasted request's identifiers leaves the Mac in Real mode only.
    @Test func anIDMadeOfTheRequestsIdentifiersIsWithheld() async throws {
        let cases: [(click: String, device: DeviceProfile, listing: String)] = [
            ("market://details?id=com.example.[IFATYPE]", RendererFixtures.android, "https://play.google.com/store/apps/details?id=com.example.aaid&hl=en"),
            ("itms-apps://apps.apple.com/app/id[IFA]", RendererFixtures.phone, "https://itunes.apple.com/lookup?id=987654321&country=us"),
        ]
        for (click, device, listing) in cases {
            let stage = Stage(click: click, device: device, ifa: "987654321")
            await stage.render()
            stage.click()
            guard case .store? = stage.session.foreground?.screen else {
                Issue.record("\(click): no store")
                continue
            }
            try #require(await stage.settled())
            #expect(stage.state == .unavailable(.withheld), "\(click)")
            #expect(stage.transport.sent.isEmpty, "\(stage.transport.sent)")

            let real = Stage(click: click, device: device, ifa: "987654321")
            await real.render(real: true)
            real.click()
            try #require(await real.eventually { real.transport.count(listing) == 1 }, "\(real.transport.sent)")
        }
    }

    /// The other values of the link do not matter: they are not sent.
    @Test func identifiersElsewhereInTheLinkWithholdNothing() async throws {
        let stage = Stage(click: "market://details?id=\(StoreAnswers.package)&referrer=[IFA]%26ip%3D[DEVICEIP]")
        await stage.render()
        stage.click()
        try #require(await stage.settled())
        #expect(stage.session.storeListings.page?.listing != nil && stage.transport.sent.first == StoreAnswers.playListing)
        #expect(!stage.transport.sent.contains { $0.contains("6032fc13") || $0.contains("45.231") })
    }

    /// An app id made of the pasted request's identifiers is for Real mode: once it is left, neither a listing in flight nor
    /// a remembered one leads to another request.
    @Test(arguments: ["in flight", "remembered"])
    func nothingOfAWithheldListingAfterRealMode(listing: String) async throws {
        let transport = StoreTransport()
        let monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
        monitor.requestTimeout = 300
        let session = AdSession(services: .live, monitor: monitor, clock: ManualSessionClock(), browser: RecordingBrowser(),
                                opensClickThroughs: { false }, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() }, makePageRunner: { FakePages().make() })
        session.device = RendererFixtures.phone
        let click = "itms-apps://apps.apple.com/app/id[IFA]"
        let vast = "<VAST version=\\\"3.0\\\"><Ad id=\\\"a\\\"><InLine><AdSystem>D</AdSystem><AdTitle>T</AdTitle>"
            + "<Impression><![CDATA[https://imp.example/i]]></Impression><Creatives><Creative><Linear><Duration>00:00:15</Duration>"
            + "<VideoClicks><ClickThrough><![CDATA[\(click)]]></ClickThrough></VideoClicks>"
            + "<MediaFiles><MediaFile delivery=\\\"progressive\\\" type=\\\"video/mp4\\\" width=\\\"320\\\" height=\\\"480\\\">"
            + "<![CDATA[ccinn-sample://media/sample-15s.mp4]]></MediaFile></MediaFiles></Linear></Creative></Creatives></InLine></Ad></VAST>"
        session.responseText = #"{"id":"r","seatbid":[{"bid":[{"id":"b","impid":"1","price":1,"mtype":2,"adm":""# + vast + #""}]}],"cur":"USD"}"#
        session.requestText = #"{"id":"r","imp":[{"id":"1","video":{"mimes":["video/mp4"],"w":320,"h":480}}],"app":{"bundle":"com.pub"},"device":{"ifa":"1234567890"}}"#
        StoreAnswers.serve(transport, held: false)
        var held = StoreAnswers.lookup(shots: 5)
        held.isHeld = listing == "in flight"
        transport.answer(StoreAnswers.appStoreListing, held)
        await session.parseNow()
        session.requestRealMode()
        if let confirmation = session.realModeConfirmation { session.confirmRealMode(confirmation) }
        session.render()
        _ = await Wait.until(timeout: .seconds(60)) { session.phase == .ready }
        session.fireManually(.videoClick(adIndex: 0))
        _ = await Wait.until(timeout: .seconds(60)) { transport.count(StoreAnswers.appStoreListing) == 1 }
        if listing == "remembered" {
            // Pictures of which one failed are asked for again when the page is opened again.
            _ = await Wait.until(timeout: .seconds(60)) { session.storeListings.page?.listing != nil && monitor.inFlightCount == 0 }
            session.returnToApp()
        }
        let before = transport.sent.count
        session.choose(.simulated)
        if listing == "in flight" {
            transport.release(StoreAnswers.appStoreListing)
        } else {
            session.fireManually(.videoClick(adIndex: 0))
        }
        let withheld = await Wait.until(timeout: .seconds(60)) { session.storeListings.page?.state == .unavailable(.withheld) || session.storeListings.page == nil }
        #expect(withheld, "\(String(describing: session.storeListings.page?.state))")
        await monitor.waitUntilIdle()
        #expect(transport.sent.count == before, "\(Array(transport.sent.dropFirst(before)))")
    }
}
