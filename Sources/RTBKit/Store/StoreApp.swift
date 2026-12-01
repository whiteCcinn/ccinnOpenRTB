import Foundation

/// An app in a store, named by an id that is nothing but one: it goes into a URL as it is, and carries nothing else of the
/// link it came from (pure).
public struct StoreApp: Sendable, Hashable {
    public let store: StorePage.Store
    /// The package (Google Play), or the number (App Store).
    public let id: String

    public init?(_ page: StorePage) {
        self.init(store: page.store, appID: page.appID)
    }

    /// - Parameter appID: a package, or a number with or without its `id`.
    public init?(store: StorePage.Store, appID: String) {
        switch store {
        case .googlePlay:
            guard Self.isPackage(appID) else { return nil }
            id = appID
        case .appStore:
            let number = appID.hasPrefix("id") ? String(appID.dropFirst(2)) : appID
            guard Self.isNumber(number) else { return nil }
            id = number
        }
        self.store = store
    }

    /// The app's public listing: Google Play's web page, or Apple's iTunes Lookup. Never the click's own URL: its `referrer`
    /// (Google Play) or campaign tokens (App Store) could attribute an install.
    public var listingURL: String {
        switch store {
        case .googlePlay: "https://play.google.com/store/apps/details?id=\(id)&hl=en"
        case .appStore: "https://itunes.apple.com/lookup?id=\(id)&country=us"
        }
    }

    /// Whether `url` is on the store's image hosts (https): the only other hosts a listing is loaded from.
    public func servesImage(_ url: String) -> Bool {
        switch store {
        case .googlePlay: StoreImageURL.isGoogle(url)
        case .appStore: StoreImageURL.isApple(url)
        }
    }

    /// Android's application ID: two or more segments, each a letter, then letters, digits and `_`
    /// (developer.android.com, "Set the application ID").
    private static func isPackage(_ text: String) -> Bool {
        guard text.utf8.count <= 255 else { return false }
        let segments = text.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        return segments.count >= 2 && segments.allSatisfy { segment in
            guard let first = segment.first, isLetter(first) else { return false }
            return segment.allSatisfy { isLetter($0) || isDigit($0) || $0 == UInt8(ascii: "_") }
        }
    }

    private static func isNumber(_ text: String) -> Bool {
        (1...19).contains(text.utf8.count) && text.utf8.allSatisfy(isDigit)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }
}

/// The image URLs a listing names.
enum StoreImageURL {
    static let maxLength = 2048

    /// `text` when it is a plain https URL.
    static func accepted(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), host(of: text) != nil else { return nil }
        return text
    }

    static func isGoogle(_ url: String) -> Bool { isOn(["googleusercontent.com", "ggpht.com"], url) }
    static func isApple(_ url: String) -> Bool { isOn(["mzstatic.com"], url) }

    private static func isOn(_ domains: [String], _ url: String) -> Bool {
        guard let host = host(of: url) else { return false }
        return domains.contains { host.hasSuffix("." + $0) }
    }

    /// The host of an https URL without a user or a port, written in URL characters only (so that every URL parser reads
    /// the same host).
    private static func host(of url: String) -> String? {
        guard url.utf8.count <= maxLength, url.utf8.allSatisfy(isURLByte), let parts = URLComponents(string: url), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil, let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        return host
    }

    /// RFC 3986 §2: unreserved, reserved and `%`.
    private static func isURLByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "\""), UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: "\\"), UInt8(ascii: "^"), UInt8(ascii: "`"), UInt8(ascii: "{"),
             UInt8(ascii: "|"), UInt8(ascii: "}"):
            false
        default:
            byte > 0x20 && byte < 0x7F
        }
    }
}
