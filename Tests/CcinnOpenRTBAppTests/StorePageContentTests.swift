import AppKit
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// What a store page says, in each store's own words.
@MainActor
@Suite("Store page content")
struct StorePageContentTests {
    private let page = StorePage(store: .googlePlay, appID: "com.example.paperboats", url: StoreAnswers.playClick,
                                 parameters: [LinkParameter("referrer", "utm_source=ad&click=42")])

    private func content(_ state: StoreListingPage.State?, store: StorePage.Store = .googlePlay, appID: String? = nil) -> StorePageContent {
        var page = page
        page.store = store
        if let appID { page.appID = appID }
        return StorePageContent(page: page, listing: state.map { StoreListingPage(foregroundID: UUID(), state: $0) })
    }

    @Test func theListingsWordsOrWhatTheLinkSays() {
        var listing = StoreListing(name: "Paper Boats")
        listing.developer = "Harbour & Sons"
        let loaded = content(.loaded(listing))
        #expect(loaded.name == "Paper Boats" && !loaded.isLoading && loaded.note == nil && !loaded.canRetry && !loaded.showsLinkDetails)
        let loading = content(.loading)
        #expect(loading.isLoading && loading.note == nil && !loading.showsLinkDetails)
        for state in [StoreListingPage.State.unavailable(.offline), .unavailable(.failed("Timed out after 15 s."))] {
            let failed = content(state)
            #expect(failed.name == "Paperboats" && failed.note != nil && failed.canRetry && failed.listing == nil)
            #expect(failed.showsLinkDetails, "what is known is shown at once")
        }
        #expect(content(nil).note == nil && content(nil).name == "Paperboats" && content(nil).showsLinkDetails)
        #expect(content(.unavailable(.noApp), appID: "").name == "App")
        #expect(content(.unavailable(.offline), store: .appStore, appID: "id1234567890").name == "App id1234567890")
    }

    @Test func linkDetailsAreTheClicksLinkAndItsParameters() {
        let rows = content(.loading).linkRows
        #expect(rows.map(\.label) == ["Google Play link", "App", "referrer"])
        #expect(rows.map(\.value) == [StoreAnswers.playClick, "com.example.paperboats", "utm_source=ad&click=42"])
    }

    @Test(arguments: [(1, "1"), (999, "999"), (1000, "1K"), (1049, "1.05K"), (12258, "12.3K"), (99_950, "100K"), (623_415, "623K"), (999_499, "999K"), (999_500, "1M"),
                      (1_234_567, "1.23M"), (12_345_678, "12.3M"), (2_100_000_000, "2.1B"), (Int.max, "9223372037B")])
    func googlePlayCounts(count: Int, text: String) {
        #expect(StoreCount.googlePlay(count) == text)
    }

    @Test(arguments: [(1, "1"), (999, "999"), (1000, "1K"), (1550, "1.6K"), (12258, "12K"), (623_415, "623K"), (999_700, "1M"), (1_234_567, "1.2M"), (12_345_678, "12M")])
    func appStoreCounts(count: Int, text: String) {
        #expect(StoreCount.appStore(count) == text)
    }

    @Test func impossibleCountsDoNotTrap() {
        for count in [0, -1, Int.min] {
            _ = StoreCount.googlePlay(count)
            _ = StoreCount.appStore(count)
        }
    }

    @Test(arguments: [("Rated for 12+", "12+"), ("Everyone", "E"), ("Everyone 10+", "10+"), ("PEGI 3", "3"), ("Mature 17+", "17+"), ("teen", "T"), ("", ""), ("🧸 All", "🧸"),
                      ("Rated for 1234567+", "R")])
    func contentRatingGlyphs(rating: String, glyph: String) {
        #expect(StoreContentRating.glyph(rating) == glyph)
    }

    @Test func googlePlayFactsAreTheOnesTheListingHas() {
        var listing = StoreListing(name: "A")
        #expect(content(.loaded(listing)).googlePlayFacts.isEmpty)
        listing.rating = 4.86
        listing.ratingCount = 12258
        listing.downloads = "1M+"
        listing.contentRating = "Rated for 12+"
        let facts = content(.loaded(listing)).googlePlayFacts
        #expect(facts.map(\.value) == ["4.9", "1M+", "12+"] && facts.map(\.label) == ["12.3K reviews", "Downloads", "Rated for 12+"])
        listing.ratingCount = nil
        listing.downloads = nil
        #expect(content(.loaded(listing)).googlePlayFacts.map(\.label) == ["Rating", "Rated for 12+"])
    }

    @Test func appStoreFactsAreTheOnesTheListingHas() {
        var listing = StoreListing(name: "A")
        #expect(content(.loaded(listing), store: .appStore).appStoreFacts.isEmpty)
        listing.rating = 4.74
        listing.ratingCount = 623_415
        listing.contentRating = "12+"
        listing.category = "Games"
        listing.developer = "Harbour"
        listing.languages = ["EN", "MS", "ZH"]
        listing.sizeInBytes = 118_018_048
        let facts = content(.loaded(listing), store: .appStore).appStoreFacts
        #expect(facts.map(\.title) == ["623K Ratings", "Age", "Category", "Developer", "Language", "Size"])
        #expect(facts.map(\.caption) == [nil, "Years Old", "Games", "Harbour", "+ 2 More", "MB"])
        #expect(facts.map(\.value) == [.rating(4.74), .text("12+"), .symbol("gamecontroller"), .symbol("person.crop.square"), .text("EN"), .text("118")])
        listing.languages = ["EN"]
        #expect(content(.loaded(listing), store: .appStore).appStoreFacts.first { $0.title == "Language" }?.caption == "English")
        listing.languages = ["?"]
        #expect(content(.loaded(listing), store: .appStore).appStoreFacts.contains { $0.title == "Language" })
    }

    @Test(arguments: [(1, "1", "KB"), (950_000, "950", "KB"), (1_500_000, "1.5", "MB"), (118_018_048, "118", "MB"), (2_345_000_000, "2.3", "GB")])
    func sizes(bytes: Int, value: String, unit: String) {
        let size = StoreSize(bytes: bytes)
        #expect(size.value == value && size.unit == unit)
    }

    @Test func everyCategorysSymbolExists() {
        for category in AppStoreCategory.names + ["A category of tomorrow"] {
            #expect(NSImage(systemSymbolName: AppStoreCategory.symbol(category), accessibilityDescription: nil) != nil, "\(category)")
        }
        #expect(AppStoreCategory.symbol("A category of tomorrow") == "square.grid.2x2")
    }

    /// What failed is not shown; what is loading keeps its place.
    @Test func picturesThatDoNotLoadLeaveNoGap() {
        let image = StoreImage(data: StoreAnswers.picture().body)
        var listing = StoreListingPage(foregroundID: UUID(), state: .loaded(StoreListing(name: "A")), screenshots: ["a", "b", "c"])
        listing.images = ["a": .failed, "b": .loading, "c": image.map { .loaded($0) } ?? .failed]
        #expect(StorePageContent(page: page, listing: listing).pictures.map(\.url) == ["b", "c"])
        listing.images = ["a": .failed, "b": .failed, "c": .failed]
        #expect(StorePageContent(page: page, listing: listing).pictures.isEmpty)
    }
}
