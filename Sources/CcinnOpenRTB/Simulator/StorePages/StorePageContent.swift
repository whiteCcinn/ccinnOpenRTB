import Foundation
import RTBKit

/// What a store page shows: the listing's words once loaded, else what the click's link says.
struct StorePageContent: Equatable {
    var page: StorePage
    var listing: StoreListing?
    var isLoading = false
    /// Why there is no listing.
    var note: String?
    var canRetry = false
    var usedFallback = false
    private var screenshots: [String] = []
    private var images: [String: StoreListingPage.Picture] = [:]

    init(page: StorePage, listing shown: StoreListingPage?, usedFallback: Bool = false) {
        self.page = page
        self.usedFallback = usedFallback
        guard let shown else { return }
        listing = shown.listing
        isLoading = shown.state == .loading
        note = shown.state.note
        canRetry = shown.state.canRetry
        screenshots = shown.screenshots
        images = shown.images
    }

    var name: String { listing?.name ?? nameInTheLink }

    private var nameInTheLink: String {
        guard !page.appID.isEmpty else { return "App" }
        return switch page.store {
        case .googlePlay: ClickThroughResolver.appName(package: page.appID)
        case .appStore: "App \(page.appID)"
        }
    }

    // MARK: Pictures

    struct Picture: Equatable, Identifiable {
        var url: String
        /// `nil`: loading.
        var image: StoreImage?
        var id: String { url }
    }

    /// `nil`: none, or it did not load.
    var icon: Picture? { listing?.icon.flatMap(picture) }

    /// The screenshots that load or have loaded.
    var pictures: [Picture] { screenshots.compactMap(picture) }

    private func picture(_ url: String) -> Picture? {
        switch images[url] {
        case .loading?: Picture(url: url)
        case let .loaded(image)?: Picture(url: url, image: image)
        case .failed?, nil: nil
        }
    }

    // MARK: The click's link

    /// A page with nothing else to show shows the link at once.
    var showsLinkDetails: Bool { listing == nil && !isLoading }

    var linkRows: [(label: String, value: String)] {
        [(label: page.store.rawValue + " link", value: page.url), (label: "App", value: page.appID)] + LinkDetails.parameters(page.parameters)
    }

    // MARK: Google Play

    struct GooglePlayFact: Equatable {
        enum Kind: Equatable { case rating, downloads, contentRating }
        var kind: Kind
        var value: String
        var label: String
    }

    var googlePlayFacts: [GooglePlayFact] {
        guard let listing else { return [] }
        var facts: [GooglePlayFact] = []
        if let rating = listing.rating {
            facts.append(GooglePlayFact(kind: .rating, value: StoreCount.rating(rating), label: listing.ratingCount.map { StoreCount.googlePlay($0) + " reviews" } ?? "Rating"))
        }
        if let downloads = listing.downloads { facts.append(GooglePlayFact(kind: .downloads, value: downloads, label: "Downloads")) }
        if let rating = listing.contentRating { facts.append(GooglePlayFact(kind: .contentRating, value: StoreContentRating.glyph(rating), label: rating)) }
        return facts
    }

    /// "Contains ads · In-app purchases".
    var monetization: String? {
        let parts = [listing?.containsAds == true ? "Contains ads" : nil, listing?.inAppPurchases == true ? "In-app purchases" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: App Store

    struct AppStoreFact: Equatable {
        enum Value: Equatable {
            case rating(Double)
            case text(String)
            case symbol(String)
        }

        var title: String
        var value: Value
        var caption: String?
    }

    var appStoreFacts: [AppStoreFact] {
        guard let listing else { return [] }
        var facts: [AppStoreFact] = []
        if let rating = listing.rating {
            facts.append(AppStoreFact(title: listing.ratingCount.map { StoreCount.appStore($0) + " Ratings" } ?? "Ratings", value: .rating(rating)))
        }
        if let age = listing.contentRating { facts.append(AppStoreFact(title: "Age", value: .text(age), caption: "Years Old")) }
        if let category = listing.category {
            facts.append(AppStoreFact(title: "Category", value: .symbol(AppStoreCategory.symbol(category)), caption: category))
        }
        if let developer = listing.developer {
            facts.append(AppStoreFact(title: "Developer", value: .symbol("person.crop.square"), caption: developer))
        }
        if let first = listing.languages.first {
            let caption = listing.languages.count > 1 ? "+ \(listing.languages.count - 1) More"
                : Locale(identifier: "en").localizedString(forLanguageCode: first.lowercased())
            facts.append(AppStoreFact(title: "Language", value: .text(first), caption: caption))
        }
        if let bytes = listing.sizeInBytes {
            let size = StoreSize(bytes: bytes)
            facts.append(AppStoreFact(title: "Size", value: .text(size.value), caption: size.unit))
        }
        return facts
    }
}

/// A store's short counts.
enum StoreCount {
    /// Three significant digits: "999", "12.3K", "1.23M".
    static func googlePlay(_ count: Int) -> String { text(count) { $0 < 10 ? 2 : ($0 < 100 ? 1 : 0) } }

    /// Two, or the whole number: "1.6K", "12K", "623K".
    static func appStore(_ count: Int) -> String { text(count) { $0 < 10 ? 1 : 0 } }

    static func rating(_ rating: Double) -> String { String(format: "%.1f", rating) }

    private static func text(_ count: Int, decimals: (Double) -> Int) -> String {
        guard count >= 1000 else { return String(count) }
        let units = ["K", "M", "B"]
        var value = Double(count) / 1000
        var unit = 0
        // What rounds to 1000 is 1 of the next unit.
        while unit < units.count - 1, value >= 999.5 {
            value /= 1000
            unit += 1
        }
        var number = String(format: "%.\(decimals(value))f", value)
        if number.contains(".") {
            while number.hasSuffix("0") { number.removeLast() }
            if number.hasSuffix(".") { number.removeLast() }
        }
        return number + units[unit]
    }
}

/// An app's size, in the units the App Store uses (powers of ten).
struct StoreSize: Equatable {
    var value: String
    var unit: String

    init(bytes: Int) {
        let kilobytes = max(1, Double(bytes) / 1000)
        let (scaled, unit) = kilobytes < 1000 ? (kilobytes, "KB") : (kilobytes < 1_000_000 ? (kilobytes / 1000, "MB") : (kilobytes / 1_000_000, "GB"))
        value = scaled >= 100 || scaled.rounded() == scaled ? String(format: "%.0f", scaled) : String(format: "%.1f", scaled)
        self.unit = unit
    }
}

enum StoreContentRating {
    /// What fits a small box: the age in the rating, else its initial.
    static func glyph(_ rating: String) -> String {
        let age = rating.split(separator: " ").first { $0.first?.isNumber == true && $0.count <= 3 }
        return age.map { String($0) } ?? rating.prefix(1).uppercased()
    }
}

enum AppStoreCategory {
    private static let symbols = [
        "Books": "book", "Business": "briefcase", "Developer Tools": "hammer", "Education": "graduationcap", "Entertainment": "popcorn", "Finance": "banknote",
        "Food & Drink": "fork.knife", "Games": "gamecontroller", "Graphics & Design": "paintbrush", "Health & Fitness": "heart", "Kids": "teddybear",
        "Lifestyle": "chair.lounge", "Magazines & Newspapers": "magazine", "Medical": "cross.case", "Music": "music.note", "Navigation": "location", "News": "newspaper",
        "Photo & Video": "camera", "Productivity": "paperplane", "Reference": "books.vertical", "Shopping": "bag", "Social Networking": "bubble.left.and.bubble.right",
        "Sports": "sportscourt", "Travel": "airplane", "Utilities": "wrench.and.screwdriver", "Weather": "cloud.sun",
    ]

    static var names: [String] { Array(symbols.keys) }

    static func symbol(_ category: String) -> String { symbols[category] ?? "square.grid.2x2" }
}
