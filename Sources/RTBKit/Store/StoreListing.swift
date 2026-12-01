import Foundation

/// What a store says about an app in its public listing. Whatever the listing does not say is `nil` or empty.
public struct StoreListing: Sendable, Hashable {
    public static let maxScreenshots = 8
    public static let maxLanguages = 200

    public var name: String
    public var developer: String?
    /// Google Play's short description.
    public var summary: String?
    /// The App Store's description.
    public var details: String?
    public var icon: String?
    public var screenshots: [String] = []
    /// The App Store's iPad screenshots.
    public var tabletScreenshots: [String] = []
    /// Above 0, at most 5.
    public var rating: Double?
    public var ratingCount: Int?
    /// Google Play's installs: "1M+".
    public var downloads: String?
    /// "Rated for 12+", "Everyone", "12+".
    public var contentRating: String?
    public var category: String?
    public var isGame = false
    /// `nil`: free (or not said).
    public var price: String?
    public var containsAds = false
    public var inAppPurchases = false
    /// ISO 639-1 codes, upper-case.
    public var languages: [String] = []
    public var sizeInBytes: Int?

    public init(name: String) {
        self.name = name
    }

    /// Reads the answer to `app.listingURL`; `nil`: it is not that app's listing.
    public static func parse(_ data: Data, of app: StoreApp) -> StoreListing? {
        switch app.store {
        case .googlePlay: GooglePlayListingParser.parse(data)
        case .appStore: AppStoreListingParser.parse(data, id: app.id)
        }
    }

    /// The screenshots for a tablet's or a phone's screen, or the other's when the listing has no others.
    public func screenshots(tablet: Bool) -> [String] {
        let (own, other) = tablet ? (tabletScreenshots, screenshots) : (screenshots, tabletScreenshots)
        return own.isEmpty ? other : own
    }
}

/// A listing's text as it may be shown: bounded (in Unicode scalars: one character can be arbitrarily long), without
/// control characters or direction overrides, character references decoded.
enum StoreText {
    static let lineLimit = 200
    static let paragraphLimit = 4000

    /// One line, white space folded; `nil` when nothing is left.
    static func line(_ text: String?) -> String? { plain(text, limit: lineLimit, newlines: 0) }

    /// Lines kept, with at most one empty line between two.
    static func paragraph(_ text: String?) -> String? { plain(text, limit: paragraphLimit, newlines: 2) }

    private static func plain(_ text: String?, limit: Int, newlines: Int) -> String? {
        guard let text else { return nil }
        var result = String.UnicodeScalarView()
        var count = 0
        var space = false, lines = 0
        var previousWasReturn = false
        // A character reference takes several scalars: a longer prefix is decoded than is kept.
        for scalar in HTMLCharacterReferences.decode(String(text.unicodeScalars.prefix(limit * 12))).unicodeScalars {
            defer { previousWasReturn = scalar == "\r" }
            if isNewline(scalar) {
                if scalar == "\n", previousWasReturn { continue }
                lines += 1
                continue
            }
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .control {
                space = true
                continue
            }
            if isDirectionOverride(scalar) { continue }
            let breaks = newlines == 0 ? 0 : min(lines, newlines)
            let gap = count == 0 ? 0 : (breaks > 0 ? breaks : (space || lines > 0 ? 1 : 0))
            guard count + gap < limit else { break }
            if gap > 0 { result.append(contentsOf: repeatElement(breaks > 0 ? "\n" : " ", count: gap)) }
            result.append(scalar)
            count += gap + 1
            (space, lines) = (false, 0)
        }
        return result.isEmpty ? nil : String(result)
    }

    private static func isNewline(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\n" || scalar == "\r" || scalar == "\u{2028}" || scalar == "\u{2029}"
    }

    /// U+202A–202E and U+2066–2069 reorder the text around them.
    private static func isDirectionOverride(_ scalar: Unicode.Scalar) -> Bool {
        (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value)
    }
}

/// A listing's numbers, when they can be what they are said to be.
enum StoreNumber {
    static func rating(_ value: JSONValue?) -> Double? {
        guard let rating = value?.doubleValue, rating.isFinite, rating > 0, rating <= 5 else { return nil }
        return rating
    }

    static func count(_ value: JSONValue?) -> Int? {
        guard let count = value?.intValue, count > 0 else { return nil }
        return Int(exactly: count)
    }
}
