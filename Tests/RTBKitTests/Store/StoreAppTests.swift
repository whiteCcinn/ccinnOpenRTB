import Foundation
import Testing
@testable import RTBKit

/// The only part of a click a store listing is asked for with: an app id that is nothing but one.
@Suite("Store app ids")
struct StoreAppTests {
    @Test func aListingIsAskedForByTheAppIDAlone() throws {
        let play = try #require(StoreApp(StorePage(store: .googlePlay, appID: "com.example.Boats_2",
                                                   url: "https://play.google.com/store/apps/details?id=com.example.Boats_2&referrer=utm_source%3Dad",
                                                   parameters: [LinkParameter("referrer", "utm_source=ad")])))
        #expect(play.listingURL == "https://play.google.com/store/apps/details?id=com.example.Boats_2&hl=en")
        let apple = try #require(StoreApp(StorePage(store: .appStore, appID: "id1234567890", url: "itms-apps://apps.apple.com/app/id1234567890?ct=ad&pt=9",
                                                    parameters: [LinkParameter("ct", "ad")])))
        #expect(apple.id == "1234567890")
        #expect(apple.listingURL == "https://itunes.apple.com/lookup?id=1234567890&country=us")
    }

    /// Android's application id rules: two or more segments, each a letter first, then letters, digits and `_`.
    @Test(arguments: ["", "app", "com.", ".com", "com..a", "com.1a", "1com.a", "com.a b", "com.a&referrer=x", "com.a%26x", "com.a#x", "com.a/../b", "com.a-b",
                      "com.á", "com.a\u{0}", "com.a\n", "com.ａ", "[IFA]", "com.a?x", "38400000-8cf0-11bd-b23e-10b96e40000d"])
    func anythingElseIsNoPackage(_ id: String) {
        #expect(StoreApp(store: .googlePlay, appID: id) == nil, "\(id)")
    }

    @Test(arguments: ["", "id", "1 2", "id12a", "idid12", "١٢٣٤", "id１２", "-1", "12.5", "12&country=my", "id12/"])
    func anythingElseIsNoAppStoreID(_ id: String) {
        #expect(StoreApp(store: .appStore, appID: id) == nil, "\(id)")
    }

    @Test func idsAreBounded() {
        #expect(StoreApp(store: .googlePlay, appID: "com." + String(repeating: "a", count: 250)) != nil)
        #expect(StoreApp(store: .googlePlay, appID: "com." + String(repeating: "a", count: 260)) == nil)
        #expect(StoreApp(store: .appStore, appID: String(repeating: "9", count: 20)) == nil)
        #expect(StoreApp(store: .appStore, appID: "0000000000000001") != nil)
    }

    /// The images are the store's own: nothing a listing names makes the app contact another host.
    @Test func imagesComeFromTheStoresImageHosts() {
        let play = StoreFixtures.play, apple = StoreFixtures.appStore
        #expect(play?.servesImage("https://play-lh.googleusercontent.com/x=w240-h240") == true)
        #expect(play?.servesImage("https://lh3.ggpht.com/x") == true)
        #expect(apple?.servesImage("https://is1-ssl.mzstatic.com/image/thumb/x/512x512bb.jpg") == true)
        for url in ["http://play-lh.googleusercontent.com/x", "https://googleusercontent.com.evil.example/x", "https://evilgoogleusercontent.com/x",
                    "https://play-lh.googleusercontent.com@evil.example/x", "https://u:p@play-lh.googleusercontent.com/x",
                    "https://play-lh.googleusercontent.com:8443/x", "https://is1-ssl.mzstatic.com/x", "data:image/png;base64,AA==", "", "https://",
                    "https://evil.example/play-lh.googleusercontent.com", "https://evil.example\\@play-lh.googleusercontent.com/x"] {
            #expect(play?.servesImage(url) == false, "\(url)")
        }
        #expect(apple?.servesImage("https://play-lh.googleusercontent.com/x") == false)
    }
}
