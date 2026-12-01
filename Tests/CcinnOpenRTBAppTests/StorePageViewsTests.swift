import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The stores' pages on the device: what is drawn in each state, that loading moves nothing, and that the link's details are
/// a tap away. With `CCINN_STORE_SNAPSHOTS=<dir>` every page is written as a PNG, for looking at it (and, with
/// `CCINN_STORE_SAMPLES=<dir>`, the listings captured there: `play.html`, `itunes.json`).
@MainActor
@Suite("Store page views", .serialized)
struct StorePageViewsTests {
    enum Answer {
        case loaded, loading, failed, offline
    }

    @MainActor
    private final class Stage {
        let transport = StoreTransport()
        let monitor: NetworkMonitor
        let session: AdSession

        init(_ answer: Answer = .loaded) {
            monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
            monitor.requestTimeout = 300  // nothing here ends by a timeout
            session = AdSession(services: Fixtures.services(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]), recorder: KitRecorder()),
                                monitor: monitor, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() })
            switch answer {
            case .loaded, .offline: StoreAnswers.serve(transport)
            case .loading: StoreAnswers.serve(transport, held: true)
            case .failed:
                transport.answer(StoreAnswers.playListing, StoreTransport.Answer(status: 503))
                transport.answer(StoreAnswers.appStoreListing, StoreTransport.Answer(status: 503))
            }
            monitor.offline = answer == .offline
        }

        func open(_ url: String, on deviceID: String, landscape: Bool = false, folded: Bool = false) async throws {
            session.device = try #require(DeviceCatalog.device(id: deviceID))
            session.landscape = landscape
            session.folded = folded
            session.responseText = "response"
            await session.parseNow()
            session.placement = .interstitial
            session.render()
            try #require(await Wait.until(timeout: .seconds(60)) { self.session.phase == .ready })
            session.navigate(to: url, trigger: "mraid.open", source: "creative")
            try #require(session.foreground != nil)
        }

        func settled(_ answer: Answer) async -> Bool {
            await Wait.until(timeout: .seconds(60)) {
                let page = self.session.storeListings.page
                return answer == .loading ? page?.state == .loading && !self.transport.sent.isEmpty
                    : page?.state != .loading && page?.images.values.contains(.loading) != true
            }
        }
    }

    private func picture(of session: AdSession, dark: Bool = false) async throws -> NSBitmapImageRep {
        let size = DeviceFrameStyle(layout: session.layout).outerSize
        let harness = WindowHarness(DeviceView(session: session).background(Color(nsColor: .windowBackgroundColor)), size: size)
        defer { harness.close() }
        harness.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        harness.hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let bitmap = try #require(harness.hosting.bitmapImageRepForCachingDisplay(in: harness.hosting.bounds))
        harness.hosting.cacheDisplay(in: harness.hosting.bounds, to: bitmap)
        return bitmap
    }

    @Test(arguments: [(StoreAnswers.playClick, "pixel-8"), (StoreAnswers.appStoreClick, "iphone-18-pro")])
    func everyStateIsDrawn(url: String, device: String) async throws {
        var drawn: [Data] = []
        for answer in [Answer.loaded, .loading, .failed, .offline] {
            let stage = Stage(answer)
            try await stage.open(url, on: device)
            try #require(await stage.settled(answer))
            drawn.append(try #require(try await picture(of: stage.session).representation(using: .png, properties: [:])))
            stage.session.returnToApp()
            drawn.append(try #require(try await picture(of: stage.session).representation(using: .png, properties: [:])))
            for url in [StoreAnswers.playListing, StoreAnswers.appStoreListing] { stage.transport.release(url) }
        }
        #expect(Set([0, 2, 4, 6].map { drawn[$0] }).count == 4, "each state looks different")
        #expect(drawn[0] != drawn[1], "and covers the app until Back")
    }

    // MARK: Layout

    private func height(_ view: some View, width: CGFloat = 364) -> CGFloat {
        NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true)).fittingSize.height
    }

    /// The page under the header and the facts does not move when the listing arrives, with a one-line or a two-line title.
    @Test(arguments: ["Paper Boats", "Paper Boats: Fold, Sail and Find Your Way Home"])
    func loadingMovesNothing(name: String) throws {
        var listing = StoreListing(name: name)
        listing.developer = "Harbour & Sons"
        listing.summary = name + ", a short description"
        listing.containsAds = true
        (listing.rating, listing.ratingCount, listing.downloads, listing.contentRating) = (4.8, 12258, "1M+", "Everyone")
        (listing.category, listing.sizeInBytes, listing.languages) = ("Games", 1_000_000, ["EN"])
        for store in [StorePage.Store.googlePlay, .appStore] {
            let page = StorePage(store: store, appID: "com.a.b", url: "market://details?id=com.a.b", parameters: [])
            func content(_ state: StoreListingPage.State) -> StorePageContent {
                StorePageContent(page: page, listing: StoreListingPage(foregroundID: UUID(), state: state))
            }
            let loading = content(.loading), loaded = content(.loaded(listing))
            for isWide in [false, true] {
                switch store {
                case .googlePlay:
                    #expect(height(GooglePlayHeader(content: loading, isWide: isWide)) == height(GooglePlayHeader(content: loaded, isWide: isWide)), "\(name) \(isWide)")
                    #expect(height(GooglePlayFacts(content: loading, isWide: isWide)) == height(GooglePlayFacts(content: loaded, isWide: isWide)))
                    #expect(height(GooglePlayAbout(content: loading)) == height(GooglePlayAbout(content: loaded)))
                case .appStore:
                    #expect(height(AppStoreHeader(content: loading, isWide: isWide)) == height(AppStoreHeader(content: loaded, isWide: isWide)), "\(name) \(isWide)")
                    #expect(height(AppStoreFacts(content: loading, leading: 20, trailing: 20, isWide: isWide))
                        == height(AppStoreFacts(content: loaded, leading: 20, trailing: 20, isWide: isWide)))
                }
            }
        }
        // Screenshots keep the strip's height from the first placeholder to the last picture.
        let image = try #require(StoreImage(data: StoreAnswers.picture(CGSize(width: 90, height: 30)).body))
        func strip(_ pictures: [StorePageContent.Picture], isLoading: Bool) -> some View {
            StoreScreenshotStrip(pictures: pictures, isLoading: isLoading, height: 216, placeholderRatio: 0.5, cornerRadius: 10, spacing: 10, leading: 24, trailing: 24)
        }
        #expect(height(strip([], isLoading: true)) == 216)
        #expect(height(strip([StorePageContent.Picture(url: "a"), StorePageContent.Picture(url: "b", image: image)], isLoading: false)) == 216)
        #expect(height(strip([], isLoading: false)) == 0, "no screenshots, no gap")
    }

    @Test func aListingWithoutAnythingButItsNameIsDrawn() {
        let page = StorePage(store: .googlePlay, appID: "", url: "", parameters: [])
        for size in [CGSize(width: 320, height: 568), CGSize(width: 844, height: 390), CGSize(width: 1194, height: 834), .zero] {
            for store in [StorePage.Store.googlePlay, .appStore] {
                var page = page
                page.store = store
                let shown = StoreListingPage(foregroundID: UUID(), state: .loaded(StoreListing(name: String(repeating: "Nombre ", count: 28))))
                let view = StoreScreen(page: page, listing: shown, usedFallback: true, showsClose: true, insets: EdgeInsets(top: 40, leading: 0, bottom: 20, trailing: 0),
                                       size: size, onBack: {}, onRetry: {})
                let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width <= max(size.width, 1))
            }
        }
    }

    // MARK: Scrolling

    /// The wheel over a strip of screenshots scrolls the page, not only beside it.
    @Test(arguments: [StorePage.Store.googlePlay, .appStore])
    func theWheelOverTheScreenshotsScrollsThePage(store: StorePage.Store) async throws {
        var listing = StoreListingPage(foregroundID: UUID(), state: .loaded(StoreListing(name: "Paper Boats")), screenshots: (0..<8).map { "s\($0)" })
        for url in listing.screenshots { listing.images[url] = .loading }
        let page = StorePage(store: store, appID: "com.a.b", url: String(repeating: "https://a.example/", count: 60), parameters: [])
        // Shorter than the page on every system.
        let size = CGSize(width: 380, height: 300)
        let window = ClickWindow(StoreScreen(page: page, listing: listing, usedFallback: false, showsClose: true, insets: EdgeInsets(), size: size, onBack: {}, onRetry: nil),
                                 size: size)
        defer { window.close() }
        func nested(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] + ($0.documentView.map(nested) ?? []) } ?? view.subviews.flatMap(nested) }
        let content = try #require(window.window.contentView)
        try #require(await Wait.until(timeout: .seconds(60)) { nested(content).count >= 2 })
        let outer = try #require(nested(content).first), strip = try #require(nested(content).last)
        #expect(outer !== strip)
        let before = outer.contentView.bounds.origin.y
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -60, wheel2: 0, wheel3: 0).flatMap { NSEvent(cgEvent: $0) })
        for _ in 0..<40 where outer.contentView.bounds.origin.y == before {
            strip.scrollWheel(with: event)
            _ = await Wait.until(timeout: .milliseconds(200)) { outer.contentView.bounds.origin.y != before }
        }
        #expect(outer.contentView.bounds.origin.y != before)
        #expect(strip.contentView.bounds.origin.x == 0, "the strip stays")
    }

    // MARK: Taps

    /// "Link details" is folded away under a listing, one tap from the click's link.
    @Test func theLinksDetailsAreOneTapAway() async throws {
        let page = StorePage(store: .googlePlay, appID: "com.example.paperboats", url: StoreAnswers.playClick, parameters: [LinkParameter("referrer", "a=1")])
        let shown = StoreListingPage(foregroundID: UUID(), state: .loaded(StoreListing(name: "Paper Boats")))
        let heights = HeightLog()
        let window = ClickWindow(
            VStack(spacing: 0) {
                StoreLinkSection(content: StorePageContent(page: page, listing: shown))
                    .background { GeometryReader { proxy in Color.clear.onChange(of: proxy.size.height, initial: true) { heights.last = proxy.size.height } } }
                Spacer(minLength: 0)
            }, size: CGSize(width: 380, height: 500))
        defer { window.close() }
        try #require(await Wait.until(timeout: .seconds(60)) { heights.last > 0 })
        let folded = heights.last
        #expect(folded < 60)
        for _ in 0..<40 where heights.last <= folded {
            window.click(x: 100, y: folded / 2)
            _ = await Wait.until(timeout: .milliseconds(400)) { heights.last > folded }
        }
        #expect(heights.last > folded + 80, "the link and its parameters")
    }

    @MainActor
    private final class HeightLog {
        var last: CGFloat = 0
    }

    @Test func tryAgainAsksAgain() async throws {
        let stage = Stage(.failed)
        try await stage.open(StoreAnswers.playClick, on: "pixel-8")
        try #require(await stage.settled(.failed))
        let page = try #require(stage.session.storeListings.page)
        guard case let .store(storePage)? = stage.session.foreground?.screen else { return }
        var retries = 0
        let window = ClickWindow(VStack(spacing: 0) {
            StoreNote(content: StorePageContent(page: storePage, listing: page), accent: .green) { retries += 1 }
            Spacer(minLength: 0)
        }, size: CGSize(width: 380, height: 200))
        defer { window.close() }
        for _ in 0..<40 where retries == 0 {
            window.click(x: 50, y: 40)
            _ = await Wait.until(timeout: .milliseconds(300)) { retries > 0 }
        }
        #expect(retries > 0)
        StoreAnswers.serve(stage.transport)
        stage.session.storeListings.retry()
        try #require(await stage.settled(.loaded))
        #expect(stage.session.storeListings.page?.listing != nil)
    }

    // MARK: Snapshots

    private struct Shot {
        var name: String
        var device: String
        var url: String
        var answer = Answer.loaded
        var dark = false
        var landscape = false
        var folded = false
    }

    private static let sheet = "https://apps.apple.com/us/app/paper-boats/id1234567890?ct=ad-42&pt=9"

    private var shots: [Shot] {
        let play = StoreAnswers.playClick, apple = StoreAnswers.appStoreClick
        return [
            Shot(name: "play-loaded", device: "pixel-8", url: play),
            Shot(name: "play-loaded-dark", device: "pixel-8", url: play, dark: true),
            Shot(name: "play-loading", device: "pixel-8", url: play, answer: .loading),
            Shot(name: "play-failed", device: "pixel-8", url: play, answer: .failed),
            Shot(name: "play-failed-dark", device: "pixel-8", url: play, answer: .failed, dark: true),
            Shot(name: "play-offline", device: "pixel-8", url: play, answer: .offline),
            Shot(name: "play-small", device: "galaxy-s24", url: play),
            Shot(name: "play-landscape", device: "pixel-8", url: play, landscape: true),
            Shot(name: "play-foldable", device: "galaxy-z-fold", url: play),
            Shot(name: "play-foldable-landscape-dark", device: "pixel-fold", url: play, dark: true),
            Shot(name: "play-folded", device: "galaxy-z-fold", url: play, folded: true),
            Shot(name: "play-duo", device: "surface-duo", url: play),
            Shot(name: "appstore-app", device: "iphone-18-pro", url: apple),
            Shot(name: "appstore-app-dark", device: "iphone-18-pro", url: apple, dark: true),
            Shot(name: "appstore-sheet", device: "iphone-18-pro", url: Self.sheet),
            Shot(name: "appstore-sheet-dark", device: "iphone-18-pro", url: Self.sheet, dark: true),
            Shot(name: "appstore-loading", device: "iphone-18-pro", url: apple, answer: .loading),
            Shot(name: "appstore-failed", device: "iphone-18-pro", url: apple, answer: .failed),
            Shot(name: "appstore-offline", device: "iphone-18-pro", url: Self.sheet, answer: .offline),
            Shot(name: "appstore-offline-dark", device: "iphone-18-pro", url: apple, answer: .offline, dark: true),
            Shot(name: "appstore-landscape", device: "iphone-18-pro", url: apple, landscape: true),
            Shot(name: "appstore-ipad", device: "ipad-10", url: apple),
            Shot(name: "appstore-ipad-sheet-dark", device: "ipad-10", url: Self.sheet, dark: true),
            Shot(name: "appstore-ipad-loading", device: "ipad-10", url: apple, answer: .loading),
            Shot(name: "appstore-foldable", device: "iphone-duo", url: apple),
        ]
    }

    private static func directory(_ variable: String) -> URL? {
        ProcessInfo.processInfo.environment[variable].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CCINN_STORE_SNAPSHOTS"] != nil))
    func snapshots() async throws {
        let directory = try #require(Self.directory("CCINN_STORE_SNAPSHOTS"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for shot in shots {
            let stage = Stage(shot.answer)
            try await stage.open(shot.url, on: shot.device, landscape: shot.landscape, folded: shot.folded)
            try #require(await stage.settled(shot.answer), "\(shot.name)")
            try await write(stage.session, dark: shot.dark, to: directory.appendingPathComponent(shot.name + ".png"))
            for url in [StoreAnswers.playListing, StoreAnswers.appStoreListing] { stage.transport.release(url) }
        }
    }

    /// The listings captured in `CCINN_STORE_SAMPLES` (their pictures are drawn here: nothing is fetched).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CCINN_STORE_SNAPSHOTS"] != nil && ProcessInfo.processInfo.environment["CCINN_STORE_SAMPLES"] != nil))
    func capturedListings() async throws {
        let directory = try #require(Self.directory("CCINN_STORE_SNAPSHOTS")), samples = try #require(Self.directory("CCINN_STORE_SAMPLES"))
        let play = try Data(contentsOf: samples.appendingPathComponent("play.html")), lookup = try Data(contentsOf: samples.appendingPathComponent("itunes.json"))
        let number = try #require(try JSONValue.parse(lookup)["results"]?[0]?["trackId"]?.intValue)
        for dark in [false, true] {
            for (name, device, url) in [("captured-play", "pixel-8", StoreAnswers.playClick), ("captured-appstore", "iphone-18-pro", "itms-apps://apps.apple.com/app/id\(number)"),
                                        ("captured-appstore-ipad", "ipad-10", "https://apps.apple.com/app/id\(number)")] {
                let stage = Stage()
                let appStore = "https://itunes.apple.com/lookup?id=\(number)&country=us"
                stage.transport.answer(StoreAnswers.playListing, StoreTransport.Answer(body: play))
                stage.transport.answer(appStore, StoreTransport.Answer(type: "text/javascript", body: lookup))
                let listings = [GooglePlayListingParser.parse(play), AppStoreListingParser.parse(lookup, id: String(number))].compactMap { $0 }
                for listing in listings {
                    if let icon = listing.icon { stage.transport.answer(icon, StoreAnswers.picture(hue: 0.08)) }
                    for (index, url) in listing.screenshots.enumerated() { stage.transport.answer(url, StoreAnswers.picture(CGSize(width: 46, height: 100), hue: CGFloat(index) * 0.13)) }
                    for (index, url) in listing.tabletScreenshots.enumerated() {
                        stage.transport.answer(url, StoreAnswers.picture(CGSize(width: 75, height: 100), hue: CGFloat(index) * 0.13))
                    }
                }
                try await stage.open(url, on: device)
                try #require(await stage.settled(.loaded))
                try await write(stage.session, dark: dark, to: directory.appendingPathComponent(name + (dark ? "-dark" : "") + ".png"))
            }
        }
    }

    private func write(_ session: AdSession, dark: Bool, to file: URL) async throws {
        try #require(try await picture(of: session, dark: dark).representation(using: .png, properties: [:])).write(to: file)
    }
}
