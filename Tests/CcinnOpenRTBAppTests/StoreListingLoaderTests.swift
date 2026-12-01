import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// A store screen's public listing: what is asked for, when, and what becomes of late, wrong or missing answers.
@MainActor
@Suite("Store listings (loader)")
struct StoreListingLoaderTests {
    @MainActor
    private final class Stage {
        let transport = StoreTransport()
        let monitor: NetworkMonitor
        let loader: StoreListingLoader
        let android = RendererFixtures.android
        let click: UUID

        init(parse: @escaping StoreListingLoader.Parse = { StoreListing.parse($0, of: $1) }) {
            monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
            monitor.requestTimeout = 300  // nothing here ends by a timeout
            loader = StoreListingLoader(monitor: monitor, parse: parse)
            click = monitor.recordNavigation(url: StoreAnswers.playClick, trigger: "click", source: "bid b", parentID: nil)
        }

        func foreground(_ appID: String = StoreAnswers.package, store: StorePage.Store = .googlePlay, requiresRealMode: Bool = false) -> DeviceForeground {
            let page = StorePage(store: store, appID: appID, url: StoreAnswers.playClick, parameters: [LinkParameter("referrer", "utm_source=ad&click=42")])
            return DeviceForeground(screen: .store(page), platform: store == .googlePlay ? .android : .apple, usedFallback: false, openedOnMac: false,
                                    listing: StoreListingSource(.store(page), requiresRealMode: requiresRealMode, clickEntryID: click))
        }

        @discardableResult
        func open(_ foreground: DeviceForeground? = nil, on device: DeviceProfile? = nil) -> DeviceForeground {
            let foreground = foreground ?? self.foreground()
            loader.deviceShows(foreground, on: device ?? android)
            return foreground
        }

        func close() { loader.deviceShows(nil, on: android) }

        var state: StoreListingPage.State? { loader.page?.state }
        var listing: StoreListing? { loader.page?.listing }
        func eventually(_ condition: () -> Bool) async -> Bool { await Wait.until(timeout: .seconds(60), condition) }

        /// Until nothing is in flight and no state is pending.
        func settled() async -> Bool {
            await eventually { self.state != .loading && self.loader.page?.images.values.contains(.loading) != true && self.monitor.inFlightCount == 0 }
        }

        var content: [NetworkEntry] { monitor.liveEntries.filter { $0.category == .content } }
    }

    @Test func theListingIsAskedForByTheAppsIDAndItsPicturesHangUnderIt() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport)
        let foreground = stage.open()
        #expect(stage.state == .loading && stage.loader.page?.foregroundID == foreground.id)
        try #require(await stage.settled())
        let listing = try #require(stage.listing)
        #expect(listing.name == "Paper Boats" && listing.downloads == "1M+" && listing.containsAds && listing.inAppPurchases)

        let shots = (0..<5).map(StoreAnswers.playShot)
        #expect(Set(stage.transport.sent) == Set([StoreAnswers.playListing, StoreAnswers.playIcon] + shots) && stage.transport.sent.count == 7)
        #expect(stage.loader.page?.screenshots == shots)
        for url in [StoreAnswers.playIcon] + shots {
            if case .loaded? = stage.loader.page?.images[url] {} else { Issue.record("\(url) is not shown") }
        }
        // Never the click's own link, its referrer or its parameters.
        #expect(!stage.transport.sent.contains { $0.contains("referrer") || $0.contains("click") || $0.contains("utm") })
        #expect(stage.transport.requests.allSatisfy { $0.headers["User-Agent"] == stage.android.userAgent && $0.headers["Cookie"] == nil && $0.headers["Referer"] == nil })

        let root = try #require(stage.content.first)
        #expect(root.url == StoreAnswers.playListing && root.parentID == stage.click && root.trigger == "store listing" && root.delivery == .network)
        #expect(root.source == "Google Play \u{203A} com.example.paperboats", "\(root.source)")
        let pictures = stage.content.dropFirst()
        #expect(pictures.count == 6 && pictures.allSatisfy { $0.parentID == root.id && $0.trigger == "store listing image" })
        #expect(pictures.contains { $0.source.hasSuffix("icon") } && pictures.contains { $0.source.hasSuffix("screenshot 5") })
    }

    @Test func anAppStoreScreenAsksTheLookup() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport)
        stage.open(stage.foreground("id1234567890", store: .appStore), on: RendererFixtures.phone)
        try #require(await stage.settled())
        #expect(stage.listing?.name == "Paper Boats | Sail")
        #expect(stage.transport.sent.first == StoreAnswers.appStoreListing)
        #expect(stage.loader.page?.screenshots == (0..<5).map(StoreAnswers.appStoreShot))
        // An iPad shows the iPad's pictures; the listing is remembered.
        let tablet = try #require(DeviceCatalog.all.first { $0.family == .tablet })
        stage.open(stage.foreground("id1234567890", store: .appStore), on: tablet)
        try #require(await stage.settled())
        #expect(stage.loader.page?.screenshots == (0..<5).map(StoreAnswers.appStoreTabletShot))
        #expect(stage.transport.count(StoreAnswers.appStoreListing) == 1 && stage.transport.count(StoreAnswers.appStoreIcon) == 1)
    }

    /// One listing per app for the session: opening it again asks for nothing.
    @Test func aListingIsRemembered() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport)
        stage.open()
        try #require(await stage.settled())
        let sent = stage.transport.sent.count
        stage.close()
        #expect(stage.loader.page == nil)
        let again = stage.open()
        #expect(stage.listing?.name == "Paper Boats" && stage.loader.page?.foregroundID == again.id, "at once")
        #expect(stage.loader.page?.images[StoreAnswers.playIcon] != .loading)
        try #require(await stage.settled())
        #expect(stage.transport.sent.count == sent)
    }

    @Test func aListingKeepsTheLastFewAppsOnly() async throws {
        let stage = Stage()
        let packages = (0...StoreListingLoader.maxRememberedApps).map { "com.example.app\($0)" }
        func url(_ package: String) -> String { "https://play.google.com/store/apps/details?id=\(package)&hl=en" }
        for package in packages { stage.transport.answer(url(package), StoreAnswers.playPage(name: package, shots: 0)) }
        for package in packages {
            stage.open(stage.foreground(package))
            try #require(await stage.eventually { stage.listing?.name == package })
        }
        stage.open(stage.foreground(packages[packages.count - 1]))
        stage.open(stage.foreground(packages[0]))
        try #require(await stage.eventually { stage.listing?.name == packages[0] })
        #expect(stage.transport.count(url(packages[0])) == 2, "forgotten")
        #expect(stage.transport.count(url(packages[packages.count - 1])) == 1, "remembered")
    }

    @Test func offlineNothingIsAskedForAndThePageSaysSo() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport)
        stage.monitor.offline = true
        stage.open()
        try #require(await stage.settled())
        #expect(stage.state == .unavailable(.offline) && stage.transport.sent.isEmpty)
        #expect(stage.state?.note?.contains("Offline") == true)
        let entry = try #require(stage.content.first)
        #expect(stage.content.count == 1 && entry.delivery == .offline && entry.parentID == stage.click)

        // Going Offline while it loads.
        let late = Stage()
        StoreAnswers.serve(late.transport, held: true)
        late.open()
        try #require(await late.eventually { late.transport.count(StoreAnswers.playListing) == 1 })
        late.monitor.offline = true
        late.transport.release(StoreAnswers.playListing)
        try #require(await late.eventually { late.state != .loading })
        #expect(late.listing == nil && late.state?.note != nil)
        #expect(late.transport.sent == [StoreAnswers.playListing], "and no picture")
    }

    @Test func aListingThatDoesNotLoadLeavesANoteAndMayBeTriedAgain() async throws {
        let stage = Stage()
        for (answer, said) in [(StoreTransport.Answer(status: 404), "404"), (StoreTransport.Answer(body: Data("<html>Before you continue</html>".utf8)), "no listing")] {
            stage.transport.answer(StoreAnswers.playListing, answer)
            stage.open()
            try #require(await stage.settled())
            let state = try #require(stage.state)
            #expect(state.note?.contains(said) == true, "\(state.note ?? "")")
            #expect(state.canRetry)
        }
        StoreAnswers.serve(stage.transport)
        stage.loader.retry()
        #expect(stage.state == .loading)
        try #require(await stage.settled())
        #expect(stage.listing?.name == "Paper Boats")
        stage.loader.retry()
        #expect(stage.listing != nil, "there is nothing to try again")
        #expect(stage.transport.count(StoreAnswers.playListing) == 3)
    }

    @Test func aLinkThatNamesNoAppAsksForNothing() async throws {
        let stage = Stage()
        for id in ["", "com.a&referrer=x", "not-a-package"] {
            stage.open(stage.foreground(id))
            #expect(stage.state == .unavailable(.noApp) && stage.state?.canRetry == false, "\(id)")
        }
        try #require(await stage.settled())
        #expect(stage.transport.sent.isEmpty && stage.content.isEmpty)
    }

    /// An id made of the pasted request's values is asked for in Real mode only — and not after it.
    @Test func anIDWithTheRequestsValuesNeedsRealMode() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport)
        stage.open(stage.foreground(requiresRealMode: true))
        try #require(await stage.settled())
        #expect(stage.state == .unavailable(.withheld) && stage.transport.sent.isEmpty && stage.content.isEmpty)
        stage.loader.retry()
        #expect(stage.state == .unavailable(.withheld))

        stage.transport.answer(StoreAnswers.playListing, StoreTransport.Answer(status: 500))
        stage.monitor.mode = .real
        stage.open(stage.foreground(requiresRealMode: true))
        try #require(await stage.settled())
        #expect(stage.transport.sent == [StoreAnswers.playListing] && stage.state?.canRetry == true)
        stage.monitor.mode = .simulated
        stage.loader.retry()
        try #require(await stage.settled())
        #expect(stage.state == .unavailable(.withheld) && stage.transport.sent.count == 1, "Real mode ended")
    }

    // MARK: Late answers

    @Test func anAnswerForAScreenThatIsGoneChangesNothing() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport, held: true)
        stage.open()
        try #require(await stage.eventually { stage.transport.count(StoreAnswers.playListing) == 1 })
        stage.close()
        #expect(stage.loader.page == nil)
        stage.transport.release(StoreAnswers.playListing)
        try #require(await stage.eventually { stage.monitor.inFlightCount == 0 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(stage.loader.page == nil && stage.transport.sent == [StoreAnswers.playListing], "no picture is asked for")
    }

    @Test func anAnswerForAnotherScreenChangesNothing() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport, held: true)
        var other = StoreAnswers.playPage(name: "Other", shots: 0, icon: "")
        other.isHeld = true
        let otherURL = "https://play.google.com/store/apps/details?id=com.example.other&hl=en"
        stage.transport.answer(otherURL, other)
        stage.open()
        try #require(await stage.eventually { stage.transport.count(StoreAnswers.playListing) == 1 })
        let second = stage.open(stage.foreground("com.example.other"))
        try #require(await stage.eventually { stage.transport.count(otherURL) == 1 })
        stage.transport.release(StoreAnswers.playListing)
        try await Task.sleep(for: .milliseconds(50))
        #expect(stage.state == .loading && stage.loader.page?.foregroundID == second.id)
        stage.transport.release(otherURL)
        try #require(await stage.settled())
        #expect(stage.listing?.name == "Other" && stage.loader.page?.images.isEmpty == true)
    }

    /// Closed, or another opened, while the answer is being read.
    @Test func aListingReadForAScreenThatIsGoneChangesNothing() async throws {
        let gate = ResolutionGate()
        let stage = Stage { data, app in
            if app.id == StoreAnswers.package { await gate.wait() }
            return StoreListing.parse(data, of: app)
        }
        StoreAnswers.serve(stage.transport)
        let otherURL = "https://play.google.com/store/apps/details?id=com.example.other&hl=en"
        stage.transport.answer(otherURL, StoreAnswers.playPage(name: "Other", shots: 0, icon: ""))
        stage.open()
        try #require(await stage.eventually { gate.isWaiting })
        stage.open(stage.foreground("com.example.other"))
        try #require(await stage.eventually { stage.listing?.name == "Other" })
        gate.open()
        try await Task.sleep(for: .milliseconds(100))
        #expect(stage.listing?.name == "Other" && stage.transport.sent == [StoreAnswers.playListing, otherURL], "\(stage.transport.sent)")
    }

    /// Closed while its pictures load: the listing is kept, and its missing pictures are asked for the next time.
    @Test func picturesInFlightAreCancelledAndAskedForAgain() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport)
        var slow = StoreAnswers.picture()
        slow.isHeld = true
        stage.transport.answer(StoreAnswers.playShot(1), slow)
        stage.open()
        try #require(await stage.eventually { stage.monitor.inFlightCount == 1 && stage.loader.page?.images.values.filter { $0 == .loading }.count == 1 })
        stage.close()
        stage.transport.release(StoreAnswers.playShot(1))
        try #require(await stage.eventually { stage.monitor.inFlightCount == 0 })
        stage.open()
        try #require(await stage.settled())
        #expect(stage.transport.count(StoreAnswers.playListing) == 1 && stage.transport.count(StoreAnswers.playShot(1)) == 2 && stage.transport.count(StoreAnswers.playIcon) == 1)
        if case .loaded? = stage.loader.page?.images[StoreAnswers.playShot(1)] {} else { Issue.record("not loaded") }
    }

    /// Opened and closed in one turn: nothing is sent.
    @Test func aScreenClosedAtOnceAsksForNothing() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport)
        stage.open()
        stage.close()
        try await Task.sleep(for: .milliseconds(50))
        #expect(stage.transport.sent.isEmpty && stage.content.isEmpty)
    }

    /// The screen's own later changes (the clicked link, the browser's state) do not start it again.
    @Test func theSameScreenIsNotLoadedTwice() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport, held: true)
        var foreground = stage.open()
        try #require(await stage.eventually { stage.transport.count(StoreAnswers.playListing) == 1 })
        foreground.clickedURL = "https://jump.example/"
        stage.open(foreground)
        try await Task.sleep(for: .milliseconds(50))
        #expect(stage.state == .loading && stage.transport.cancelled.isEmpty)
        StoreAnswers.serve(stage.transport)
        stage.transport.release(StoreAnswers.playListing)
        try #require(await stage.settled())
        #expect(stage.listing != nil && stage.transport.count(StoreAnswers.playListing) == 1)
    }

    @Test func clearingTheLogMeanwhileIsAFailure() async throws {
        let stage = Stage()
        StoreAnswers.serve(stage.transport, held: true)
        stage.open()
        try #require(await stage.eventually { stage.transport.count(StoreAnswers.playListing) == 1 })
        stage.monitor.clear()
        stage.transport.release(StoreAnswers.playListing)
        try #require(await stage.eventually { stage.state != .loading })
        #expect(stage.state?.canRetry == true && stage.listing == nil)
    }

    // MARK: Pictures

    /// The listing's pictures come from the store's image hosts; any other it names is not contacted.
    @Test func aPictureOnAnotherHostIsNotAskedFor() async throws {
        let stage = Stage()
        stage.transport.answer(StoreAnswers.playListing,
                               StoreAnswers.playPage(shots: 1, icon: "https://tracker.example/icon.png",
                                                     extra: #"<img alt="Screenshot image" src="https://play-lh.googleusercontent.com@tracker.example/x">"#))
        stage.transport.answer(StoreAnswers.playShot(0), StoreAnswers.picture())
        stage.open()
        try #require(await stage.settled())
        #expect(stage.transport.sent == [StoreAnswers.playListing, StoreAnswers.playShot(0)])
        #expect(stage.loader.page?.images["https://tracker.example/icon.png"] == .failed)
    }

    @Test func whatIsNoPictureFails() async throws {
        let stage = Stage()
        stage.transport.answer(StoreAnswers.playListing, StoreAnswers.playPage(shots: 3))
        stage.transport.answer(StoreAnswers.playIcon, StoreTransport.Answer(body: Data("<html>".utf8)))
        stage.transport.answer(StoreAnswers.playShot(0), StoreTransport.Answer(status: 404))
        stage.transport.answer(StoreAnswers.playShot(1), StoreTransport.Answer(type: "image/png", body: Data(repeating: 7, count: StoreImage.maxBytes + 1)))
        stage.transport.answer(StoreAnswers.playShot(2), StoreTransport.Answer(type: "image/png", body: Data()))
        stage.open()
        try #require(await stage.settled())
        #expect(stage.listing != nil)
        #expect(stage.loader.page?.images.values.allSatisfy { $0 == .failed } == true && stage.loader.page?.images.count == 4)
    }

    @Test func picturesAreBoundedInSizeAndNumber() async throws {
        let stage = Stage()
        stage.transport.answer(StoreAnswers.playListing, StoreAnswers.playPage(shots: 30))
        for index in 0..<30 { stage.transport.answer(StoreAnswers.playShot(index), StoreAnswers.picture()) }
        stage.transport.answer(StoreAnswers.playShot(0), StoreAnswers.picture(CGSize(width: 2000, height: 1000)))
        stage.transport.answer(StoreAnswers.playIcon, StoreAnswers.picture())
        stage.open()
        try #require(await stage.settled())
        #expect(stage.transport.sent.count == 2 + StoreListing.maxScreenshots)
        guard case let .loaded(large)? = stage.loader.page?.images[StoreAnswers.playShot(0)] else {
            Issue.record("not loaded")
            return
        }
        #expect(large.cgImage.width == StoreImage.maxPixels && large.cgImage.height == StoreImage.maxPixels / 2)
    }

    @Test func aPictureIsARasterImageOfABoundedSize() throws {
        let png = StoreAnswers.picture().body
        #expect(StoreImage(data: png) != nil && StoreImage(data: png + Data(count: 100)) != nil)
        #expect(StoreImage(data: png + Data(count: StoreImage.maxBytes)) == nil, "too many bytes")
        // A few kilobytes that unpack to 42 million pixels.
        #expect(StoreImage(data: try Self.blank(width: 7000, height: 6000)) == nil, "too many pixels")
        #expect(StoreImage(data: try Self.blank(width: 700, height: 600)) != nil)
        let tiff = try #require(NSBitmapImageRep(data: png)?.tiffRepresentation)
        #expect(StoreImage(data: tiff) == nil, "not what the stores serve")
        #expect(StoreImage(data: Data("<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'/>".utf8)) == nil)
        #expect(StoreImage(data: Data()) == nil && StoreImage(data: Data([0x89, 0x50, 0x4E, 0x47])) == nil)
    }

    private static func blank(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let image = try #require(context.makeImage())
        return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }
}
