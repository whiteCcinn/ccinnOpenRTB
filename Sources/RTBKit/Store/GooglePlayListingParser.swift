import Foundation

/// Reads an app's listing from Google Play's web page (`StoreApp.listingURL`, English). Pure and linear.
///
/// The schema.org data of the page (JSON-LD, `SoftwareApplication`) is the source; the `og:` tags stand in for it. Only the
/// visible page says the installs ("1M+" before "Downloads"), "Contains ads", "In-app purchases" and the screenshots: read
/// from its text and its images' descriptions, never from class names, which change with every build of the page.
public enum GooglePlayListingParser {
    /// A page is over 1 MB; a larger one than this is not read.
    public static let maxBytes = 8 << 20
    static let maxStructuredDataBytes = 512 << 10
    static let maxStructuredDataBlocks = 8
    /// The sizes asked for: a 72–96 pt icon and a strip of 220–280 pt screenshots, on a Retina Mac.
    private static let iconSide = 240
    private static let screenshotSize = (width: 960, height: 540)

    /// `nil`: the page names no app.
    public static func parse(_ data: Data) -> StoreListing? {
        guard data.count <= maxBytes else { return nil }
        var page = Page()
        HTMLScan.run([UInt8](data)[...], attributesOf: ["meta", "img", "script"]) { page.read($0) }
        return page.listing
    }

    /// What the page says, in its order.
    private struct Page {
        private var app: JSONValue?
        private var blocks = 0
        private var metaTitle: String?
        private var metaSummary: String?
        private var metaImage: String?
        private var downloads: String?
        private var containsAds = false
        private var inAppPurchases = false
        private var screenshots: [String] = []
        private var previousText = ""
        /// What follows "About this app" is its description, others' reviews and other apps.
        private var pastTheHeader = false

        mutating func read(_ token: HTMLScan.Token) {
            switch token {
            case let .startTag(tag) where tag.name == "meta": meta(tag.attributes)
            case let .startTag(tag) where tag.name == "img": image(tag.attributes)
            case .startTag: break
            case let .text(text): visible(text)
            case let .rawText(tag, contents): structuredData(tag, contents)
            }
        }

        private mutating func meta(_ attributes: [String: String]) {
            switch attributes["property"] {
            case "og:title": metaTitle = metaTitle ?? attributes["content"]
            case "og:description": metaSummary = metaSummary ?? attributes["content"]
            case "og:image": metaImage = metaImage ?? attributes["content"]
            default: break
            }
        }

        private mutating func image(_ attributes: [String: String]) {
            guard attributes["alt"] == "Screenshot image", screenshots.count < StoreListing.maxScreenshots,
                  let url = StoreImageURL.accepted(attributes["src"]) else { return }
            let sized = GooglePlayListingParser.sized(url, width: screenshotSize.width, height: screenshotSize.height)
            if !screenshots.contains(sized) { screenshots.append(sized) }
        }

        private mutating func visible(_ text: String) {
            guard !pastTheHeader else { return }
            switch text {
            case "About this app", "About this game": pastTheHeader = true
            case "Contains ads": containsAds = true
            case "In-app purchases": inAppPurchases = true
            case "Downloads" where downloads == nil && GooglePlayListingParser.isInstallCount(previousText): downloads = previousText
            default: break
            }
            previousText = text
        }

        private mutating func structuredData(_ tag: HTMLScan.Tag, _ contents: ArraySlice<UInt8>) {
            guard app == nil, tag.name == "script", tag.attributes["type"]?.lowercased() == "application/ld+json", blocks < maxStructuredDataBlocks,
                  contents.count <= maxStructuredDataBytes else { return }
            blocks += 1
            guard let value = try? JSONValue.parse(Data(contents)) else { return }
            app = GooglePlayListingParser.application(in: value)
        }

        var listing: StoreListing? {
            guard let name = StoreText.line(app?["name"]?.stringValue) ?? StoreText.line(metaTitle.map(GooglePlayListingParser.withoutSuffix)) else { return nil }
            var listing = StoreListing(name: name)
            listing.developer = StoreText.line(GooglePlayListingParser.one(app?["author"])?["name"]?.stringValue)
            listing.summary = StoreText.paragraph(app?["description"]?.stringValue) ?? StoreText.paragraph(metaSummary)
            let category = app?["applicationCategory"]?.stringValue
            listing.category = category.flatMap(GooglePlayListingParser.category)
            listing.isGame = category?.hasPrefix("GAME") == true
            listing.contentRating = StoreText.line(app?["contentRating"]?.stringValue)
            let image = GooglePlayListingParser.one(app?["image"])
            listing.icon = (StoreImageURL.accepted(image?.stringValue ?? image?["url"]?.stringValue) ?? StoreImageURL.accepted(metaImage))
                .map { GooglePlayListingParser.sized($0, width: iconSide, height: iconSide) }
            let rating = GooglePlayListingParser.one(app?["aggregateRating"])
            listing.rating = StoreNumber.rating(rating?["ratingValue"])
            listing.ratingCount = StoreNumber.count(rating?["ratingCount"])
            listing.price = GooglePlayListingParser.price(GooglePlayListingParser.one(app?["offers"]))
            listing.downloads = downloads
            listing.containsAds = containsAds
            listing.inAppPurchases = inAppPurchases
            listing.screenshots = screenshots
            return listing
        }
    }

    // MARK: Structured data

    /// The app in a JSON-LD document: the object, one of an array, or one of its `@graph`.
    private static func application(in value: JSONValue) -> JSONValue? {
        let candidates = (value.arrayValue ?? [value]).flatMap { [$0] + ($0["@graph"]?.arrayValue ?? []) }
        return candidates.first { candidate in
            let types = candidate["@type"].map { $0.arrayValue ?? [$0] } ?? []
            return types.contains { $0.stringValue == "SoftwareApplication" || $0.stringValue == "MobileApplication" }
        }
    }

    /// schema.org properties hold one value or several.
    private static func one(_ value: JSONValue?) -> JSONValue? {
        value?.arrayValue.map(\.first) ?? value
    }

    /// "Role playing" from `GAME_ROLE_PLAYING`, "Health & fitness" from `HEALTH_AND_FITNESS`.
    private static func category(_ code: String) -> String? {
        let genre = code.hasPrefix("GAME_") ? String(code.dropFirst(5)) : code
        let words = genre.lowercased().split(separator: "_").map { $0 == "and" ? "&" : String($0) }.joined(separator: " ")
        guard let line = StoreText.line(words), let first = line.first else { return nil }
        return first.uppercased() + line.dropFirst()
    }

    private static func price(_ offer: JSONValue?) -> String? {
        guard let price = offer?["price"]?.doubleValue, price.isFinite, price > 0, price < 1e7, let currency = offer?["priceCurrency"]?.stringValue,
              currency.utf8.count == 3, currency.utf8.allSatisfy({ $0 >= UInt8(ascii: "A") && $0 <= UInt8(ascii: "Z") }) else { return nil }
        return currency + " " + (price.rounded() == price ? String(Int(price)) : String(format: "%.2f", price))
    }

    private static func withoutSuffix(_ title: String) -> String {
        let suffix = " - Apps on Google Play"
        return title.hasSuffix(suffix) ? String(title.dropLast(suffix.count)) : title
    }

    // MARK: The visible page

    /// "1M+", "10,000+", "1.5M+": digits, then at most one unit and a plus.
    private static func isInstallCount(_ text: String) -> Bool {
        guard text.utf8.count <= 16 else { return false }
        var rest = text.utf8[...]
        if rest.last == UInt8(ascii: "+") { rest = rest.dropLast() }
        if let last = rest.last, "KMB".utf8.contains(last) { rest = rest.dropLast() }
        guard let first = rest.first, isDigit(first) else { return false }
        return rest.allSatisfy { isDigit($0) || $0 == UInt8(ascii: ",") || $0 == UInt8(ascii: ".") }
    }

    private static func isDigit(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") }

    /// Google's image CDN takes the size wanted at the end of the path (`=w240-h240`: within it, proportions kept),
    /// instead of any it has.
    static func sized(_ url: String, width: Int, height: Int) -> String {
        guard StoreImageURL.isGoogle(url), !url.contains("?"), !url.contains("#"), let slash = url.lastIndex(of: "/") else { return url }
        let token = url[url.index(after: slash)...].prefix { $0 != "=" }
        guard !token.isEmpty else { return url }
        return url[...slash] + token + "=w\(width)-h\(height)"
    }
}
