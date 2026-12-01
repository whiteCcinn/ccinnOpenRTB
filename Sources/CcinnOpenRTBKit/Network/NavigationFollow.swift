import Foundation

/// A click-through being followed (`NetworkMonitor.followNavigation`).
public struct NavigationFollow: Sendable {
    /// The navigation's root entry; its hops are its children.
    public let entryID: UUID
    public let outcome: Task<NavigationOutcome, Never>
}

/// Where following a click-through's redirects ended.
public struct NavigationOutcome: Sendable, Hashable {
    public enum End: Sendable, Hashable {
        /// The page at `url` answered (any status): the browser stays there.
        case page(status: Int)
        /// `url` is the device's to open (a store's page, an app's link); it was not requested.
        case handedOver
        /// The chain went no further than `url`, and why.
        case stopped(String)
    }

    public var url: String
    /// Redirects followed (the one handed over included).
    public var redirects: Int
    public var end: End

    public init(url: String, redirects: Int, end: End) {
        self.url = url
        self.redirects = redirects
        self.end = end
    }
}
