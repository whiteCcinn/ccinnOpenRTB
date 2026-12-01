import Foundation

/// The store listings the app-install sample's click leads to, complete without any network: an invented game of an invented
/// developer (pure).
///
/// Neither id can be a real app's: Google Play accepts no package under `com.example`, and the App Store's numbers start with
/// no zero.
public enum SampleStoreListings {
    static let package = "com.example.ccinn.paperharbor"
    static let number = "0000000001"

    /// What the sample's click opens on Android, and everywhere else.
    static let googlePlayLink = "https://play.google.com/store/apps/details?id=\(package)&referrer=utm_source%3Dccinn"
    static let appStoreLink = "https://apps.apple.com/us/app/paper-harbor/id\(number)"

    /// The listing of the sample's app; `nil`: `app` is any other.
    public static func listing(of app: StoreApp) -> StoreListing? {
        switch (app.store, app.id) {
        case (.googlePlay, package): googlePlay
        case (.appStore, number): appStore
        default: nil
        }
    }

    /// Whether `url` is a picture of the sample app's own listing, drawn on the Mac.
    public static func servesImage(_ url: String, of app: StoreApp) -> Bool {
        listing(of: app).map { $0.icon == url || $0.screenshots.contains(url) } ?? false
    }

    private static let googlePlay: StoreListing = {
        var listing = game
        listing.downloads = "100K+"
        listing.contentRating = "Everyone"
        listing.category = "Casual"
        return listing
    }()

    private static let appStore: StoreListing = {
        var listing = game
        listing.contentRating = "4+"
        listing.category = "Games"
        return listing
    }()

    /// What both stores say.
    private static let game: StoreListing = {
        var listing = StoreListing(name: "Paper Harbor")
        listing.developer = "Ccinn Sample Games"
        listing.summary = "Fold a paper boat and sail it home, one quiet harbour at a time."
        listing.details = """
            Fold a paper boat and sail it home, one quiet harbour at a time.

            Every paper has its own wind: newsprint drifts, cardboard charges, foil flashes past the harbour wall.

            • Sixty harbours, from dawn to moonlight
            • Nine papers to fold
            • No timer and no hurry

            Paper Harbor is not a real game: it is one of CcinnOpenRTB's samples.
            """
        listing.icon = "ccinn-sample://image/game-icon.png"
        listing.screenshots = (1...3).map { "ccinn-sample://image/game-\($0).png" }
        listing.rating = 4.6
        listing.ratingCount = 12_480
        listing.isGame = true
        listing.containsAds = true
        listing.languages = ["EN"]
        listing.sizeInBytes = 86_400_000
        return listing
    }()
}
