import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The app-install sample: ad, click, store, Back, and nothing that leaves the Mac.
@MainActor
@Suite("App-install sample", .serialized)
struct AppInstallSampleTests {
    private nonisolated static let sampleID = "ortb26-app-install"
    private nonisolated static let playLink = "https://play.google.com/store/apps/details?id=com.example.ccinn.paperharbor&referrer=utm_source%3Dccinn"
    private nonisolated static let appStoreLink = "https://apps.apple.com/us/app/paper-harbor/id0000000001"
    private nonisolated static let package = "com.example.ccinn.paperharbor"
    private nonisolated static let pictures = ["game-icon", "game-1", "game-2", "game-3"].map { "ccinn-sample://image/\($0).png" }

    struct Case: CustomTestStringConvertible, Sendable {
        var device: String
        var link: String
        var mode: SessionMode
        var testDescription: String { "\(device) \(mode)" }
    }

    nonisolated static let cases: [Case] = [SessionMode.simulated, .offline, .real].flatMap { mode in
        [Case(device: "pixel-8", link: playLink, mode: mode), Case(device: "iphone-17-pro", link: appStoreLink, mode: mode)]
    }

    private static func settled(_ session: AdSession) async -> Bool {
        await Wait.until(timeout: .seconds(60)) {
            session.storeListings.page.map { $0.listing != nil && !$0.images.values.contains(.loading) } ?? false
        }
    }

    private static func isLoaded(_ page: StoreListingPage?) -> Bool {
        pictures.allSatisfy { if case .loaded? = page?.images[$0] { true } else { false } }
    }

    // MARK: The journey

    /// In every mode the store's page is complete and nothing is asked of a store, the first time and when it is opened again.
    @Test(arguments: cases)
    func theClickOpensACompleteStorePage(_ journey: Case) async throws {
        let transport = CountingTransport()
        let harness = AcceptanceSession(transport: transport), session = harness.session
        session.device = try #require(DeviceCatalog.device(id: journey.device))
        await session.load(try #require(SampleLibrary.sample(id: Self.sampleID)), render: false)
        switch journey.mode {
        case .real: try harness.confirmRealMode()
        case .offline, .simulated: session.choose(journey.mode)
        }
        session.render()
        await harness.waitUntilSettled()
        try #require(session.phase == .ready)
        #expect(session.placement == .interstitial)
        await harness.monitor.waitUntilIdle()
        let before = transport.requests.count

        var images: [String: StoreListingPage.Picture]?
        for round in 1...2 {
            session.navigate(to: journey.link, trigger: "mraid.open", source: "creative")
            guard case let .store(page)? = session.foreground?.screen else {
                Issue.record("no store: \(String(describing: session.foreground))")
                return
            }
            #expect(session.storeListings.page?.listing?.name == "Paper Harbor", "at once")
            try #require(await Self.settled(session))
            let shown = session.storeListings.page
            #expect(shown?.state.note == nil && shown?.screenshots == Array(Self.pictures.dropFirst()) && Self.isLoaded(shown))
            if let images { #expect(shown?.images == images, "remembered") }
            images = shown?.images
            let content = StorePageContent(page: page, listing: shown)
            #expect(content.name == "Paper Harbor" && content.icon?.image != nil && content.pictures.count == 3 && !content.showsLinkDetails)

            session.returnToApp()
            #expect(session.foreground == nil && session.storeListings.page == nil && session.phase == .ready, "back in the app, round \(round)")
        }
        await harness.monitor.waitUntilIdle()
        #expect(transport.requests.count == before, "\(transport.requests.map(\.url.absoluteString))")

        // Local entries of the first click; the second asks for nothing.
        let entries = harness.monitor.liveEntries
        let clicks = entries.filter { $0.category == .navigation && $0.url == journey.link }
        #expect(clicks.count == 2)
        let loads = entries.filter { $0.trigger == StoreListingLoader.imageTrigger }
        #expect(Set(loads.map(\.url)) == Set(Self.pictures) && loads.count == 4)
        #expect(loads.allSatisfy { $0.delivery == .local && $0.category == .content && $0.parentID == clicks.first?.id && $0.state == .completed(status: 200) },
                "\(loads.map(\.dumpLine))")
        #expect(!entries.contains { $0.trigger == StoreListingLoader.trigger }, "no listing is asked for")
    }

    /// The creative itself, in WebKit: its Install button opens the store of the device it is on.
    @Test(arguments: [("pixel-8", playLink), ("iphone-17-pro", appStoreLink), ("ipad-10", appStoreLink)])
    func theInstallButtonOpensTheDevicesStore(device: String, link: String) async throws {
        let sample = try #require(SampleLibrary.sample(id: Self.sampleID))
        let candidate = try #require(InputParser.parse(sample.response, request: sample.request).candidates.first)
        guard case let .html(markup) = candidate.markup else {
            Issue.record("no HTML")
            return
        }
        let host = RecordingHost()
        host.device = try #require(DeviceCatalog.device(id: device))
        let controller = CreativeWebController(host: host)
        defer { controller.teardown() }
        let events = ControllerEvents()
        events.attach(controller)
        let request = RendererFixtures.request(.html(markup), device: host.device, placement: .interstitial)
        controller.load(CreativeWebController.Content(document: HTMLDocumentBuilder.document(for: markup), mraid: MRAIDEnvironment(request: request), blocksNetwork: true,
                                                      disableScroll: true, networkParentID: nil, source: "bid 0.0 › adm"))
        try #require(await Wait.until(timeout: .seconds(60)) { events.loaded })
        func evaluate(_ script: String) async throws -> Any? {
            try await controller.webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
        }
        try #require(await Wait.until(timeout: .seconds(60)) { (try? await evaluate("return mraid.getState()")) as? String == "default" })
        controller.noteUserGesture()
        _ = try await evaluate("document.querySelector('button').click()")
        #expect(await Wait.until(timeout: .seconds(60)) { events.events.contains(.mraidOpen(url: link)) }, "\(events.events)")
        #expect(try await evaluate("return document.querySelector('#app img').complete") as? Bool == true)
    }

    // MARK: The loader

    @MainActor
    private final class Stage {
        let transport = CountingTransport()
        let monitor: NetworkMonitor
        let loader: StoreListingLoader

        init(parse: @escaping StoreListingLoader.Parse = { StoreListing.parse($0, of: $1) }) {
            monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
            loader = StoreListingLoader(monitor: monitor, parse: parse)
        }

        func open(_ appID: String, store: StorePage.Store = .googlePlay, requiresRealMode: Bool = false) {
            let page = StorePage(store: store, appID: appID, url: AppInstallSampleTests.playLink, parameters: [])
            loader.deviceShows(DeviceForeground(screen: .store(page), platform: .android, usedFallback: false, openedOnMac: false,
                                                listing: StoreListingSource(.store(page), requiresRealMode: requiresRealMode, clickEntryID: nil)),
                               on: RendererFixtures.android)
        }

        func settled() async -> Bool {
            await Wait.until(timeout: .seconds(60)) { self.loader.page?.state != .loading && self.loader.page?.images.values.contains(.loading) != true }
        }
    }

    /// An id that may hold values of the pasted request is for Real mode, whatever app it names.
    @Test func theWithheldRuleComesFirst() async throws {
        let stage = Stage()
        stage.open(Self.package, requiresRealMode: true)
        #expect(stage.loader.page?.state == .unavailable(.withheld) && stage.monitor.liveEntries.isEmpty)
        stage.monitor.mode = .real
        stage.open(Self.package, requiresRealMode: true)
        try #require(await stage.settled())
        #expect(Self.isLoaded(stage.loader.page))
        stage.monitor.mode = .simulated
        stage.open(Self.package, requiresRealMode: true)
        #expect(stage.loader.page?.state == .unavailable(.withheld), "remembered or not")
        #expect(stage.transport.requests.isEmpty)
    }

    /// Any other app asks its store, and a listing that names a sample's picture does not get it.
    @Test(arguments: ["com.example.ccinn.paperharbor2", "com.example.other"])
    func anotherAppsListingGetsNoSamplePicture(package: String) async throws {
        let stage = Stage { _, _ in
            var listing = StoreListing(name: "Look-alike")
            listing.icon = AppInstallSampleTests.pictures[0]
            listing.screenshots = Array(AppInstallSampleTests.pictures.dropFirst())
            return listing
        }
        stage.open(package)
        try #require(await stage.settled())
        #expect(stage.loader.page?.listing?.name == "Look-alike")
        #expect(stage.loader.page?.images == Dictionary(uniqueKeysWithValues: Self.pictures.map { ($0, .failed) }))
        #expect(stage.transport.requests.map(\.url.absoluteString) == ["https://play.google.com/store/apps/details?id=\(package)&hl=en"])
        #expect(stage.monitor.liveEntries.count == 1)
    }

    @Test func theNumberOneAppAsksTheAppStore() async throws {
        let stage = Stage()
        stage.open("id1", store: .appStore)
        try #require(await stage.settled())
        #expect(stage.transport.requests.map(\.url.absoluteString) == ["https://itunes.apple.com/lookup?id=1&country=us"])
        #expect(stage.loader.page?.state == .unavailable(.noListing(.appStore)))
    }

    /// What the Mac keeps of the sample's app makes room for others, and comes back without a request.
    @Test func theSampleIsCompleteAfterOtherApps() async throws {
        let stage = Stage { _, app in StoreListing(name: app.id) }
        stage.open(Self.package)
        try #require(await stage.settled())
        for index in 0...StoreListingLoader.maxRememberedApps {
            stage.open("com.example.app\(index)")
            try #require(await stage.settled())
        }
        let sent = stage.transport.requests.count
        stage.open(Self.package)
        #expect(stage.loader.page?.listing?.name == "Paper Harbor")
        try #require(await stage.settled())
        #expect(Self.isLoaded(stage.loader.page) && stage.transport.requests.count == sent)
    }
}
