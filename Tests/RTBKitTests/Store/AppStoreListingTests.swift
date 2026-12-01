import Foundation
import Testing
@testable import RTBKit

@Suite("App Store listings")
struct AppStoreListingTests {
    private func parse(_ json: String, id: String = "1234567890") -> StoreListing? { AppStoreListingParser.parse(Data(json.utf8), id: id) }

    private func app(_ members: String) -> String {
        #"{"resultCount":1,"results":[{"kind":"software","trackId":1234567890,"trackName":"A"\#(members.isEmpty ? "" : "," + members)}]}"#
    }

    @Test func theLookupIsRead() throws {
        let listing = try #require(parse(StoreFixtures.lookup))
        #expect(listing.name == "Paper Boats | Sail" && listing.developer == "Harbour & Sons Pte")
        #expect(listing.rating.map { abs($0 - 4.743) < 0.001 } == true && listing.ratingCount == 623_415)
        #expect(listing.icon == "https://is1-ssl.mzstatic.com/a/512x512bb.jpg")
        #expect(listing.contentRating == "12+" && listing.category == "Shopping" && listing.price == nil)
        #expect(listing.details == "Fold a boat.\n\n\u{2022} Quick\n\u{2022} Dry", "paragraphs kept, blank lines folded")
        #expect(listing.sizeInBytes == 118_018_048 && listing.languages == ["EN", "MS", "ZH"])
        #expect(listing.downloads == nil && !listing.containsAds && !listing.inAppPurchases && listing.summary == nil)
    }

    /// The lookup names its screenshots at 1× (`320x480bb`): they are asked for at twice that; a URL of another form as it is.
    @Test func screenshotsAreAskedForAtTwiceTheSize() throws {
        let listing = try #require(parse(StoreFixtures.lookup))
        #expect(listing.screenshots == ["https://is1-ssl.mzstatic.com/s/1.jpg/640x960bb.jpg", "https://is1-ssl.mzstatic.com/s/2.png"])
        #expect(listing.tabletScreenshots == ["https://is1-ssl.mzstatic.com/p/1.jpg/720x960bb.jpg"])
        func doubled(_ url: String) -> String { AppStoreListingParser.doubled(url) }
        for url in ["https://is1-ssl.mzstatic.com/a/99999999999999999999x480bb.jpg", "https://is1-ssl.mzstatic.com/a/1500x1500bb.jpg",
                    "https://is1-ssl.mzstatic.com/a/0x480bb.jpg", "https://img.example/a/320x480bb.jpg", "https://is1-ssl.mzstatic.com/a/320x480.jpg",
                    "https://is1-ssl.mzstatic.com/320x480bb.jpg?q=/1x1bb.jpg", "https://is1-ssl.mzstatic.com/", ""] {
            #expect(doubled(url) == url)
        }
    }

    @Test func thePriceIsTheStores() {
        #expect(parse(app(#""price":4.99,"formattedPrice":"$4.99""#))?.price == "$4.99")
        #expect(parse(app(#""price":0,"formattedPrice":"Gratis""#))?.price == nil, "free in any words")
        #expect(parse(app(#""formattedPrice":"Free""#))?.price == nil)
        #expect(parse(app(#""price":4.99"#))?.price == nil, "a number without a currency is no price")
    }

    @Test func anythingButTheAppIsNoListing() {
        for json in ["", "{", "[]", "null", "{}", #"{"results":[]}"#, #"{"results":{}}"#, #"{"results":[null,1,"a"]}"#, #"{"resultCount":0,"results":[]}"#,
                     #"{"results":[{"kind":"song","trackId":1234567890,"trackName":"A"}]}"#, #"{"results":[{"kind":"software","trackId":1,"trackName":"A"}]}"#,
                     #"{"results":[{"kind":"software","trackId":1234567890,"trackName":" "}]}"#, #"{"results":[{"kind":"software","trackName":"A"}]}"#] {
            #expect(parse(json) == nil, "\(json)")
        }
        #expect(parse(#"{"results":[{"kind":"song","trackId":1234567890,"trackName":"No"},{"wrapperType":"software","trackId":1234567890,"trackName":"Yes"}]}"#)?.name == "Yes")
        #expect(AppStoreListingParser.parse(Data(StoreFixtures.lookup.utf8) + Data(repeating: 0x20, count: AppStoreListingParser.maxBytes), id: "1234567890") == nil)
    }

    /// Any JSON type in any field.
    @Test func hostileValuesNeverTrap() throws {
        let fields = ["trackName", "artistName", "averageUserRating", "userRatingCount", "artworkUrl512", "screenshotUrls", "ipadScreenshotUrls", "price",
                      "formattedPrice", "contentAdvisoryRating", "primaryGenreName", "description", "fileSizeBytes", "languageCodesISO2A", "kind"]
        let root = try JSONValue.parse(StoreFixtures.lookup)
        let base = try #require(root["results"]?[0]?.objectValue)
        for field in fields {
            for value in RobustnessTests.hostileValues {
                var members = base
                members[field] = value
                let json = JSONValue.object(["results": .array([.object(members)])]).serialized()
                if let listing = parse(json) {
                    #expect(listing.screenshots.count <= StoreListing.maxScreenshots && listing.languages.count <= StoreListing.maxLanguages)
                    #expect(listing.rating.map { (0...5).contains($0) } ?? true)
                    #expect((listing.ratingCount ?? 1) > 0 && (listing.sizeInBytes ?? 1) > 0)
                }
            }
        }
        for length in 0..<StoreFixtures.lookup.utf8.count { _ = AppStoreListingParser.parse(Data(StoreFixtures.lookup.utf8.prefix(length)), id: "1234567890") }
    }

    @Test func theStoreDecidesTheParser() throws {
        let play = try #require(StoreFixtures.play), apple = try #require(StoreFixtures.appStore)
        #expect(StoreListing.parse(StoreFixtures.page(), of: play)?.downloads == "1M+")
        #expect(StoreListing.parse(Data(StoreFixtures.lookup.utf8), of: apple)?.category == "Shopping")
        #expect(StoreListing.parse(StoreFixtures.page(), of: apple) == nil && StoreListing.parse(Data(StoreFixtures.lookup.utf8), of: play) == nil)
    }

    /// An iPad shows the iPad's screenshots, when the app has any.
    @Test func eachScreenHasItsScreenshots() throws {
        var listing = try #require(parse(StoreFixtures.lookup))
        #expect(listing.screenshots(tablet: true) == listing.tabletScreenshots && listing.screenshots(tablet: false) == listing.screenshots)
        listing.tabletScreenshots = []
        #expect(listing.screenshots(tablet: true) == listing.screenshots)
        listing = StoreListing(name: "A")
        listing.tabletScreenshots = ["https://a.example/"]
        #expect(listing.screenshots(tablet: false) == ["https://a.example/"])
    }
}
