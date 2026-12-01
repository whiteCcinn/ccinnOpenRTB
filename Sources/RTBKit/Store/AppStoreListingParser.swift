import Foundation

/// Reads an app's listing from Apple's iTunes Lookup answer (`StoreApp.listingURL`; Apple, "iTunes Search API"). Pure.
public enum AppStoreListingParser {
    public static let maxBytes = 2 << 20
    /// The longest side a screenshot is asked for at.
    private static let maxImageSide = 2000

    /// `nil`: the answer is not the app `id`'s (a song or a book can have the number asked for; another store country may
    /// have no such app).
    public static func parse(_ data: Data, id: String) -> StoreListing? {
        guard data.count <= maxBytes, let number = Int64(id), let root = try? JSONValue.parse(data),
              let app = root["results"]?.arrayValue?.first(where: { isApp($0, number: number) }),
              let name = StoreText.line(app["trackName"]?.stringValue) else { return nil }
        var listing = StoreListing(name: name)
        listing.developer = StoreText.line(app["artistName"]?.stringValue)
        listing.details = StoreText.paragraph(app["description"]?.stringValue)
        listing.icon = StoreImageURL.accepted(app["artworkUrl512"]?.stringValue) ?? StoreImageURL.accepted(app["artworkUrl100"]?.stringValue)
        listing.screenshots = screenshots(app["screenshotUrls"])
        listing.tabletScreenshots = screenshots(app["ipadScreenshotUrls"])
        listing.rating = StoreNumber.rating(app["averageUserRating"])
        listing.ratingCount = StoreNumber.count(app["userRatingCount"])
        listing.contentRating = StoreText.line(app["contentAdvisoryRating"]?.stringValue)
        listing.category = StoreText.line(app["primaryGenreName"]?.stringValue)
        listing.price = (app["price"]?.doubleValue ?? 0) > 0 ? StoreText.line(app["formattedPrice"]?.stringValue) : nil
        listing.languages = (app["languageCodesISO2A"]?.arrayValue ?? []).prefix(StoreListing.maxLanguages).compactMap { StoreText.line($0.stringValue) }
        listing.sizeInBytes = StoreNumber.count(app["fileSizeBytes"])
        return listing
    }

    private static func isApp(_ result: JSONValue, number: Int64) -> Bool {
        guard result["trackId"]?.intValue == number else { return false }
        return result["kind"]?.stringValue == "software" || (result["kind"] == nil && result["wrapperType"]?.stringValue == "software")
    }

    private static func screenshots(_ value: JSONValue?) -> [String] {
        var urls: [String] = []
        for element in value?.arrayValue ?? [] where urls.count < StoreListing.maxScreenshots {
            guard let url = StoreImageURL.accepted(element.stringValue).map(doubled), !urls.contains(url) else { continue }
            urls.append(url)
        }
        return urls
    }

    /// The lookup names screenshots at the size of a list (`…/320x480bb.jpg`: within it, proportions kept); twice that is
    /// what a product page draws on a Retina Mac. A URL of another form is left as it is.
    static func doubled(_ url: String) -> String {
        guard StoreImageURL.isApple(url), !url.contains("?"), !url.contains("#"), let slash = url.lastIndex(of: "/") else { return url }
        let name = url[url.index(after: slash)...]
        guard let marker = name.range(of: "bb."), let cross = name[..<marker.lowerBound].firstIndex(of: "x"),
              let width = Int(name[..<cross]), let height = Int(name[name.index(after: cross)..<marker.lowerBound]),
              width > 0, height > 0, width <= maxImageSide / 2, height <= maxImageSide / 2 else { return url }
        return url[...slash] + "\(width * 2)x\(height * 2)" + name[marker.lowerBound...]
    }
}
