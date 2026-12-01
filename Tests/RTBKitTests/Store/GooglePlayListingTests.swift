import Foundation
import Testing
@testable import RTBKit

@Suite("Google Play listings")
struct GooglePlayListingTests {
    private func parse(_ data: Data) -> StoreListing? { GooglePlayListingParser.parse(data) }
    private func parse(_ html: String) -> StoreListing? { parse(Data(html.utf8)) }

    @Test func theStructuredDataIsTheSource() throws {
        let listing = try #require(parse(StoreFixtures.page()))
        #expect(listing.name == "Paper Boats: Fold&Sail")
        #expect(listing.developer == "Harbour & Sons")
        #expect(listing.summary == "Fold a boat. It's quick.")
        #expect(listing.category == "Role playing" && listing.isGame)
        #expect(listing.contentRating == "Rated for 12+")
        #expect(listing.rating.map { abs($0 - 4.93396) < 0.001 } == true && listing.ratingCount == 12258)
        #expect(listing.price == nil, "free")
        #expect(listing.icon == "https://play-lh.googleusercontent.com/icon-token=w240-h240")
        #expect(listing.details == nil)
    }

    /// What is only written on the page: read from its text, never from its scripts or from what follows the app's own part.
    @Test func theVisiblePageAddsDownloadsAdsAndScreenshots() throws {
        let listing = try #require(parse(StoreFixtures.page()))
        #expect(listing.downloads == "1M+")
        #expect(listing.containsAds && listing.inAppPurchases)
        #expect(listing.screenshots == ["https://play-lh.googleusercontent.com/shot-1=w960-h540", "https://play-lh.googleusercontent.com/shot-2=w960-h540"],
                "https only, at the size asked for")

        let quiet = try #require(parse(StoreFixtures.page(body: "<body><h2>About this app</h2><p>Contains ads</p><p>In-app purchases</p>")))
        #expect(!quiet.containsAds && !quiet.inAppPurchases && quiet.downloads == nil && quiet.screenshots.isEmpty)
    }

    @Test func withoutStructuredDataTheMetaTagsAreRead() throws {
        for broken in [nil, "", "{", "[]", "null", #"{"@type":"Organization","name":"Not it"}"#, #"{"@type":"SoftwareApplication"}"#] as [String?] {
            let listing = try #require(parse(StoreFixtures.page(structuredData: broken)), "\(broken ?? "none")")
            #expect(listing.name == "Paper Boats & Sail", "\(broken ?? "none")")
            #expect(listing.summary == #"From the "meta" tags."#)
            #expect(listing.icon == "https://play-lh.googleusercontent.com/og-token=w240-h240")
            #expect(listing.rating == nil && listing.developer == nil && listing.downloads == "1M+")
        }
    }

    @Test func structuredDataInOtherShapes() throws {
        let graph = #"{"@graph":[{"@type":"WebPage","name":"No"},{"@type":["Thing","MobileApplication"],"name":"Yes","image":{"url":"https://img.example/i"},"#
            + #""author":[{"name":"A"}],"aggregateRating":{"ratingValue":3,"ratingCount":7},"offers":{"price":4.5,"priceCurrency":"SGD"}}]}"#
        for text in [graph, "[" + graph + "]"] {
            let listing = try #require(parse(StoreFixtures.page(structuredData: text)))
            #expect(listing.name == "Yes" && listing.developer == "A" && listing.rating == 3 && listing.ratingCount == 7)
            #expect(listing.icon == "https://img.example/i", "another host's image keeps its URL")
            #expect(listing.price == "SGD 4.50")
        }
    }

    @Test func aPageWithoutAnAppIsNoListing() {
        for html in ["", "   ", "<html>", "<html><body>We're sorry, the requested URL was not found.</body></html>", "{\"a\":1}",
                     "<meta property=\"og:title\" content=\" \">", #"<script type="application/ld+json">{"@type":"SoftwareApplication","name":"\u0007 "}</script>"#] {
            #expect(parse(html) == nil, "\(html.prefix(40))")
        }
    }

    /// Anything the page says is shown, so it is bounded and free of control and direction-override characters.
    @Test func textIsBoundedAndPlain() throws {
        let long = String(repeating: "e\u{301}", count: 5000)
        let data = #"{"@type":"SoftwareApplication","name":"A‮b\u0007c\n\n d ⁦e","description":"\#(long)","author":{"name":"\#(long)"}}"#
        let listing = try #require(parse(StoreFixtures.page(structuredData: data)))
        #expect(listing.name == "Ab c d e")
        #expect((listing.developer?.unicodeScalars.count ?? 0) <= StoreText.lineLimit)
        #expect((listing.summary?.unicodeScalars.count ?? 0) <= StoreText.paragraphLimit)
        #expect(listing.developer?.isEmpty == false && listing.summary?.isEmpty == false)
    }

    @Test(arguments: ["\"nan\"", "\"inf\"", "-1", "5.1", "1e400", "{}", "\"4.5x\"", "0"])
    func anImpossibleRatingIsNone(_ value: String) {
        let data = #"{"@type":"SoftwareApplication","name":"A","aggregateRating":{"ratingValue":\#(value),"ratingCount":1}}"#
        #expect(parse(StoreFixtures.page(structuredData: data))?.rating == nil, "\(value)")
    }

    @Test(arguments: ["-5", "0", "\"1e9\"", "1.5", "99999999999999999999", "\"\"", "null", "[]"])
    func anImpossibleRatingCountIsNone(_ count: String) {
        let data = #"{"@type":"SoftwareApplication","name":"A","aggregateRating":{"ratingValue":4,"ratingCount":\#(count)}}"#
        #expect(parse(StoreFixtures.page(structuredData: data))?.ratingCount == nil, "\(count)")
    }

    @Test(arguments: [("1M+", true), ("10K+", true), ("500+", true), ("1,000+", true), ("5B+", true), ("1.5M+", true), ("1000", true), ("", false), ("M+", false), ("New", false),
                      ("1M+ now", false), ("+", false), ("1MM+", false), ("٥+", false), ("1+1", false), (String(repeating: "1", count: 40), false)])
    func downloadsAreACount(_ text: String, accepted: Bool) {
        let listing = parse(StoreFixtures.page(body: "<p>\(text)</p><div>\n Downloads </div>"))
        #expect(listing != nil && listing?.downloads == (accepted ? text : nil), "\(text)")
    }

    @Test(arguments: [("ENTERTAINMENT", "Entertainment"), ("HEALTH_AND_FITNESS", "Health & fitness"), ("GAME_ACTION", "Action"), ("FAMILY", "Family"), ("GAME", "Game"), ("_", nil)]
        as [(String, String?)])
    func categoriesAreWords(code: String, shown: String?) {
        let data = #"{"@type":"SoftwareApplication","name":"A","applicationCategory":"\#(code)"}"#
        #expect(parse(StoreFixtures.page(structuredData: data))?.category == shown)
    }

    @Test func screenshotsAreCounted() throws {
        let shots = (0..<40).map { "<img alt=\"Screenshot image\" src=\"https://play-lh.googleusercontent.com/s\($0)\">" }.joined()
        #expect(try #require(parse(StoreFixtures.page(body: shots + shots))).screenshots.count == StoreListing.maxScreenshots)
        let twice = "<img alt=\"Screenshot image\" src=\"https://play-lh.googleusercontent.com/s=w1-h1\">"
            + "<img alt=\"Screenshot image\" src=\"https://play-lh.googleusercontent.com/s=s0\">"
        #expect(try #require(parse(StoreFixtures.page(body: twice))).screenshots.count == 1, "the same picture once")
    }

    @Test func imageSizesReplaceTheOnesInTheURL() {
        func sized(_ url: String) -> String { GooglePlayListingParser.sized(url, width: 10, height: 20) }
        #expect(sized("https://play-lh.googleusercontent.com/a") == "https://play-lh.googleusercontent.com/a=w10-h20")
        #expect(sized("https://play-lh.googleusercontent.com/a=s0-br30=w600-h300-pc0xffffff-pd") == "https://play-lh.googleusercontent.com/a=w10-h20")
        #expect(sized("https://play-lh.googleusercontent.com/a?x=1") == "https://play-lh.googleusercontent.com/a?x=1", "not the CDN's form: left alone")
        #expect(sized("https://img.example/a=s1") == "https://img.example/a=s1")
        #expect(sized("https://play-lh.googleusercontent.com/") == "https://play-lh.googleusercontent.com/")
    }

    // MARK: Hostile input

    @Test func brokenMarkupNeverTraps() {
        let whole = StoreFixtures.page()
        for length in stride(from: 0, to: whole.count, by: 7) { _ = parse(whole.prefix(length)) }
        for start in stride(from: 0, to: whole.count, by: 11) { _ = parse(whole.dropFirst(start)) }  // a slice: indices do not start at 0
        for html in ["<", "</", "<!", "<!-", "<!--", "<!-->", "<a", "<a ", "<a b", "<a b=", "<a b='", "<a b=\"x", "<a/", "<meta", "<meta property",
                     "<img alt=\"Screenshot image\" src=", "<script", "<script type=\"application/ld+json\">", "<script type='application/ld+json'>{",
                     "<script></script", "</script>", "<title>", "&", "&#", "&#x;", "&#xD800;", "&#99999999999;", "<p>&#0;</p>", "<?xml", "<![CDATA["] {
            _ = parse(html)
            _ = parse(StoreFixtures.head + html)
        }
    }

    @Test func mutatedPagesNeverTrap() {
        var random = SeededGenerator(seed: 20_261_201)
        let whole = [UInt8](StoreFixtures.page())
        let interesting = [UInt8](#"<>"'=/&;!-{}[]\0"#.utf8) + [0, 0xFF, 0xC3, 0x80]
        for _ in 0..<600 {
            var bytes = whole
            for _ in 0..<Int.random(in: 1...30, using: &random) {
                let at = Int.random(in: 0..<bytes.count, using: &random)
                switch Int.random(in: 0..<3, using: &random) {
                case 0: bytes[at] = interesting.randomElement(using: &random) ?? 0
                case 1: bytes.remove(at: at)
                default: bytes.insert(contentsOf: bytes[at..<min(bytes.count, at + 40)], at: Int.random(in: 0...bytes.count, using: &random))
                }
            }
            if let listing = parse(Data(bytes)) {
                #expect(!listing.name.isEmpty && listing.screenshots.count <= StoreListing.maxScreenshots)
                #expect(([listing.icon].compactMap { $0 } + listing.screenshots).allSatisfy { $0.hasPrefix("https://") })
            }
        }
    }

    @Test func deepOrHugeStructuredDataIsSkipped() throws {
        let deep = #"{"@type":"SoftwareApplication","name":"# + String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000) + "}"
        #expect(try #require(parse(StoreFixtures.page(structuredData: deep))).name == "Paper Boats & Sail")
        let huge = #"{"@type":"SoftwareApplication","name":"Huge","x":""# + String(repeating: "x", count: GooglePlayListingParser.maxStructuredDataBytes) + #""}"#
        #expect(try #require(parse(StoreFixtures.page(structuredData: huge))).name == "Paper Boats & Sail")
        // The first few blocks only: a page of nothing but them costs no more.
        let many = String(repeating: #"<script type="application/ld+json">{"@type":"Thing"}</script>"#, count: 5000)
        #expect(try #require(parse(StoreFixtures.page(body: many))).name == "Paper Boats & Sail")
    }

    /// One pass over the bytes, whatever they are: a quadratic scan of any of these takes minutes. (A hang guard, not a target.)
    @Test(arguments: ["<", "<!--", "<!-- --", "<a \"", "<a b='", "<a b=c ", "<script>", "<script><!--<script>", "</script", "<title>", "&", "&#x",
                      "<img alt=\"Screenshot image\" src=x>", "<p>Downloads</p>", "a<b>", "<meta property=og:title content=\"",
                      "<script type=application/ld+json>{", "\"", "<a a", " \n"])
    func hugePagesAreReadInOnePass(_ unit: String) {
        let count = 3_000_000 / unit.utf8.count
        var bytes = [UInt8]()
        bytes.reserveCapacity(3_100_000)
        for _ in 0..<count { bytes.append(contentsOf: unit.utf8) }
        let elapsed = ContinuousClock().measure { _ = parse(Data(bytes)) }
        #expect(elapsed < .seconds(60), "\(unit): \(elapsed)")
    }

    @Test func aPageLargerThanTheLimitIsNotRead() {
        #expect(parse(StoreFixtures.page() + Data(repeating: 0x20, count: GooglePlayListingParser.maxBytes)) == nil)
    }
}
