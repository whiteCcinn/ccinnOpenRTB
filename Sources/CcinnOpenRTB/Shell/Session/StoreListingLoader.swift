import CcinnOpenRTBKit
import Foundation
import Observation
import RTBKit

/// What a store screen's listing is asked for by: the app's id, which says nothing of the click.
struct StoreListingSource: Equatable {
    var app: StoreApp
    /// The id may hold values of the pasted request: it is sent in Real mode only.
    var requiresRealMode: Bool
    /// The click's Network entry: the listing's parent.
    var clickEntryID: UUID?

    /// `nil`: not a store's screen, or its link names no app.
    init?(_ screen: ClickThroughScreen?, requiresRealMode: Bool, clickEntryID: UUID?) {
        guard case let .store(page)? = screen, let app = StoreApp(page) else { return nil }
        self.app = app
        self.requiresRealMode = requiresRealMode
        self.clickEntryID = clickEntryID
    }
}

/// What one store screen shows of the app's public listing.
struct StoreListingPage: Equatable {
    enum State: Equatable {
        case loading
        case loaded(StoreListing)
        case unavailable(Reason)
    }

    /// Why the screen shows only what the link says.
    enum Reason: Equatable {
        case noApp
        case offline
        case withheld
        /// The store's answer is not the app's listing.
        case noListing(StorePage.Store)
        case failed(String)
    }

    enum Picture: Equatable {
        case loading
        case loaded(StoreImage)
        case failed
    }

    /// The screen it is for.
    let foregroundID: UUID
    var state: State
    /// The screenshots the device shows, in order.
    var screenshots: [String] = []
    var images: [String: Picture] = [:]

    var listing: StoreListing? {
        if case let .loaded(listing) = state { listing } else { nil }
    }
}

extension StoreListingPage.State {
    /// What the page says when it has no listing.
    var note: String? {
        guard case let .unavailable(reason) = self else { return nil }
        return switch reason {
        case .noApp: "The link names no app."
        case .offline: "Offline: the store's listing was not loaded."
        case .withheld: "The link may name the app with values of the pasted request: its listing is loaded in Real mode only."
        case .noListing(.appStore): "The App Store (US) has no listing for this app."
        case .noListing(.googlePlay): "Google Play's answer has no listing of this app."
        case let .failed(message): "The store's listing did not load. \(message)"
        }
    }

    var canRetry: Bool {
        switch self {
        case .unavailable(.offline), .unavailable(.noListing), .unavailable(.failed): true
        case .loading, .loaded, .unavailable(.noApp), .unavailable(.withheld): false
        }
    }
}

/// Loads the public listing of the app whose store page a click-through opened, for the simulated store to look like it.
///
/// - The request is built from the app's id alone (`StoreApp.listingURL`), never from the click's link: a `referrer` or a
///   campaign token could attribute an install. It is content: sent in Simulated and Real mode, recorded and not sent when
///   Offline, always through the monitor, as a child of the click's entry; its pictures are its children.
/// - The pictures come from the store's image hosts only, at most `StoreListing.maxScreenshots` and the icon.
/// - The app-install sample's app has its listing here (`SampleStoreListings`): its store is not asked, in any mode, and its
///   pictures are drawn on the Mac, children of the click's entry.
/// - Closing the screen (Back, Render, Reset, another click) cancels it; a late answer changes nothing.
/// - The last few apps are remembered for the session; a failure is not.
@MainActor
@Observable
final class StoreListingLoader {
    static let maxRememberedApps = 5
    nonisolated static let trigger = "store listing"
    nonisolated static let imageTrigger = "store listing image"

    /// The store screen on the device.
    private(set) var page: StoreListingPage?

    typealias Parse = @Sendable (Data, StoreApp) async -> StoreListing?

    @ObservationIgnored private let monitor: NetworkMonitor
    @ObservationIgnored private let parse: Parse
    @ObservationIgnored private var shown: (source: StoreListingSource, device: DeviceProfile)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var remembered: [StoreApp: Remembered] = [:]
    /// Oldest first.
    @ObservationIgnored private var order: [StoreApp] = []

    private struct Remembered {
        var listing: StoreListing
        /// What its pictures hang under: the listing's entry, or the click's when the listing was not asked for.
        var parentID: UUID?
        var images: [String: StoreImage] = [:]
    }

    /// - Parameter parse: reads a listing off the main actor (tests hold it).
    init(monitor: NetworkMonitor, parse: @escaping Parse = { StoreListing.parse($0, of: $1) }) {
        self.monitor = monitor
        self.parse = parse
    }

    /// The device's screen changed (`nil`: it is back in the publisher app).
    func deviceShows(_ foreground: DeviceForeground?, on device: DeviceProfile) {
        guard page?.foregroundID != foreground?.id else { return }
        task?.cancel()
        (task, shown, page) = (nil, nil, nil)
        guard let foreground, case .store = foreground.screen else { return }
        guard let source = foreground.listing else {
            page = StoreListingPage(foregroundID: foreground.id, state: .unavailable(.noApp))
            return
        }
        shown = (source, device)
        load(source, on: device, for: foreground.id)
    }

    /// Asks again for a listing that did not load.
    func retry() {
        guard let page, page.state.canRetry, let shown else { return }
        load(shown.source, on: shown.device, for: page.foregroundID)
    }

    // MARK: Loading

    private func load(_ source: StoreListingSource, on device: DeviceProfile, for id: UUID) {
        task?.cancel()
        guard mayAsk(source) else {
            page = StoreListingPage(foregroundID: id, state: .unavailable(.withheld))
            return
        }
        if let sample = SampleStoreListings.listing(of: source.app) {
            remember(Remembered(listing: sample, parentID: source.clickEntryID, images: remembered[source.app]?.images ?? [:]), of: source.app)
        }
        if let known = remembered[source.app] {
            page = StoreListingPage(foregroundID: id, state: .loading)
            show(known, of: source.app, on: device, for: id)
            task = Task { [weak self] in await self?.loadPictures(of: source.app, parentID: known.parentID, on: device, for: id) }
            return
        }
        page = StoreListingPage(foregroundID: id, state: .loading)
        task = Task { [weak self] in await self?.fetch(source, on: device, for: id) }
    }

    /// An id that may hold values of the pasted request, and everything it leads to, is for Real mode, while it lasts.
    private func mayAsk(_ source: StoreListingSource) -> Bool { monitor.mode == .real || !source.requiresRealMode }

    /// The screen `id` is still shown, and this load is its current one.
    private func isCurrent(_ id: UUID) -> Bool { page?.foregroundID == id && !Task.isCancelled }

    private func fetch(_ source: StoreListingSource, on device: DeviceProfile, for id: UUID) async {
        guard isCurrent(id) else { return }
        let app = source.app
        do {
            let (data, entryID) = try await monitor.fetchContent(app.listingURL, category: .content, trigger: Self.trigger, source: Self.label(app),
                                                                 parentID: source.clickEntryID, userAgent: device.userAgent)
            let listing = await Task.detached(priority: .userInitiated) { [parse] in await parse(data, app) }.value
            guard isCurrent(id) else { return }
            guard mayAsk(source) else {
                page?.state = .unavailable(.withheld)
                return
            }
            guard let listing else {
                page?.state = .unavailable(.noListing(app.store))
                return
            }
            let loaded = Remembered(listing: listing, parentID: entryID)
            remember(loaded, of: app)
            show(loaded, of: app, on: device, for: id)
            await loadPictures(of: app, parentID: entryID, on: device, for: id)
        } catch {
            guard isCurrent(id) else { return }
            page?.state = .unavailable(Self.reason(error))
        }
    }

    private func show(_ known: Remembered, of app: StoreApp, on device: DeviceProfile, for id: UUID) {
        let screenshots = known.listing.screenshots(tablet: device.family == .tablet)
        var images: [String: StoreListingPage.Picture] = [:]
        for url in [known.listing.icon].compactMap({ $0 }) + screenshots {
            images[url] = known.images[url].map { .loaded($0) } ?? (Self.mayLoad(url, of: app) ? .loading : .failed)
        }
        page = StoreListingPage(foregroundID: id, state: .loaded(known.listing), screenshots: screenshots, images: images)
    }

    private func loadPictures(of app: StoreApp, parentID: UUID?, on device: DeviceProfile, for id: UUID) async {
        guard isCurrent(id), let page, let listing = page.listing else { return }
        var wanted: [(url: String, label: String)] = listing.icon.map { [($0, "icon")] } ?? []
        wanted += page.screenshots.enumerated().map { ($1, "screenshot \($0 + 1)") }
        await withTaskGroup(of: Void.self) { group in
            for (url, label) in wanted where page.images[url] == .loading {
                group.addTask { [weak self] in
                    await self?.loadPicture(url, label: label, of: app, parentID: parentID, userAgent: device.userAgent, for: id)
                }
            }
        }
    }

    private func loadPicture(_ url: String, label: String, of app: StoreApp, parentID: UUID?, userAgent: String, for id: UUID) async {
        guard isCurrent(id), let shown, mayAsk(shown.source) else { return }
        let image: StoreImage?
        do {
            let data = try await monitor.fetchContent(url, category: .content, trigger: Self.imageTrigger, source: Self.label(app) + " › " + label,
                                                      parentID: parentID, userAgent: userAgent).data
            image = await Task.detached(priority: .utility) { StoreImage(data: data) }.value
        } catch {
            image = nil
        }
        guard isCurrent(id) else { return }
        page?.images[url] = image.map { .loaded($0) } ?? .failed
        remembered[app]?.images[url] = image
    }

    private static func mayLoad(_ url: String, of app: StoreApp) -> Bool {
        app.servesImage(url) || SampleStoreListings.servesImage(url, of: app)
    }

    private func remember(_ loaded: Remembered, of app: StoreApp) {
        remembered[app] = loaded
        order.removeAll { $0 == app }
        order.append(app)
        while order.count > Self.maxRememberedApps { remembered[order.removeFirst()] = nil }
    }

    private static func label(_ app: StoreApp) -> String { app.store.rawValue + " › " + app.id }

    private static func reason(_ error: any Error) -> StoreListingPage.Reason {
        if case .offline? = error as? NetworkMonitorError { return .offline }
        return .failed(error.localizedDescription)
    }
}
