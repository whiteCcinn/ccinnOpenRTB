import Foundation
import Testing
@testable import RTBKit

/// The app-install sample's own store listing: for exactly its two ids, and complete.
@Suite("Sample store listings")
struct SampleStoreListingTests {
    private static let links: [(url: String, platform: DevicePlatform, store: StorePage.Store, id: String)] = [
        ("https://play.google.com/store/apps/details?id=com.example.ccinn.paperharbor&referrer=utm_source%3Dccinn", .android, .googlePlay,
         "com.example.ccinn.paperharbor"),
        ("https://apps.apple.com/us/app/paper-harbor/id0000000001", .apple, .appStore, "id0000000001"),
    ]

    /// The sample's links, clicked on their platform, lead to a listing with everything its page shows.
    @Test func theSamplesLinksLeadToACompleteListing() throws {
        for link in Self.links {
            guard case let .store(page)? = ClickThroughResolver.resolve(link.url, fallback: nil, platform: link.platform, appsInstalled: false).screen else {
                Issue.record("\(link.url) opens no store")
                continue
            }
            #expect(page.store == link.store && page.appID == link.id)
            let app = try #require(StoreApp(page))
            let listing = try #require(SampleStoreListings.listing(of: app), "\(link.url)")
            #expect(listing.name == "Paper Harbor" && listing.developer == "Ccinn Sample Games" && listing.rating == 4.6)
            #expect(listing.isGame && listing.containsAds && (listing.ratingCount ?? 0) > 0 && (listing.sizeInBytes ?? 0) > 0 && !listing.languages.isEmpty)
            #expect(listing.summary?.isEmpty == false && listing.details?.contains("not a real game") == true)
            #expect(listing.category != nil && listing.contentRating != nil && (listing.downloads != nil) == (link.store == .googlePlay))
            let pictures = [try #require(listing.icon)] + listing.screenshots
            #expect(listing.screenshots.count == 3 && Set(pictures).count == 4 && listing.screenshots(tablet: true) == listing.screenshots)
            #expect(pictures.allSatisfy { $0.hasPrefix("ccinn-sample://image/") && SampleStoreListings.servesImage($0, of: app) && !app.servesImage($0) })
        }
    }

    @Test(arguments: ["com.example.ccinn.paperharbor2", "com.example.ccinn.paperharbo", "com.example.ccinn.paperharbor.x", "a.com.example.ccinn.paperharbor",
                      "com.example.ccinn.PaperHarbor", "com.example.ccinn", "com.example.paperboats"])
    func aLookAlikePackageHasNone(_ id: String) throws {
        let app = try #require(StoreApp(store: .googlePlay, appID: id))
        #expect(SampleStoreListings.listing(of: app) == nil && !SampleStoreListings.servesImage("ccinn-sample://image/game-icon.png", of: app))
    }

    @Test(arguments: ["id1", "1", "01", "id00000000001", "id000000001", "id0000000002", "id1000000000"])
    func aLookAlikeNumberHasNone(_ id: String) throws {
        let app = try #require(StoreApp(store: .appStore, appID: id))
        #expect(SampleStoreListings.listing(of: app) == nil && !SampleStoreListings.servesImage("ccinn-sample://image/game-icon.png", of: app))
    }

    /// Each id belongs to its store.
    @Test func anIDOfTheOtherStoreHasNone() {
        #expect(StoreApp(store: .appStore, appID: "com.example.ccinn.paperharbor") == nil && StoreApp(store: .googlePlay, appID: "id0000000001") == nil)
    }

    /// Only the listing's own pictures, even for the sample's app.
    @Test func noOtherPictureIsServed() throws {
        let app = try #require(StoreApp(store: .googlePlay, appID: "com.example.ccinn.paperharbor"))
        for url in ["ccinn-sample://image/main.png", "ccinn-sample://image/game-4.png", "ccinn-sample://image/game-1.png?x=1", "CCINN-SAMPLE://image/game-1.png",
                    "ccinn-sample://media/sample-15s.mp4", "https://tracker.example/game-1.png", ""] {
            #expect(!SampleStoreListings.servesImage(url, of: app), "\(url)")
        }
    }

    /// What a store answers never names one: its parsers take https only.
    @Test func noRealListingNamesASamplePicture() {
        let data = #"{"@type":"SoftwareApplication","name":"A","image":"ccinn-sample://image/game-icon.png"}"#
        let html = #"<meta property="og:image" content="ccinn-sample://image/game-icon.png"><img alt="Screenshot image" src="ccinn-sample://image/game-1.png">"#
            + #"<script type="application/ld+json">"# + data + "</script>"
        let play = GooglePlayListingParser.parse(Data(html.utf8))
        #expect(play?.name == "A" && play?.icon == nil && play?.screenshots == [])
        let lookup = #"{"results":[{"kind":"software","trackId":1,"trackName":"A","artworkUrl512":"ccinn-sample://image/game-icon.png","#
            + #""screenshotUrls":["ccinn-sample://image/game-1.png"]}]}"#
        let apple = AppStoreListingParser.parse(Data(lookup.utf8), id: "1")
        #expect(apple?.name == "A" && apple?.icon == nil && apple?.screenshots == [])
    }
}
