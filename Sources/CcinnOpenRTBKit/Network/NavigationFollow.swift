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
    /// The page that answered, when it is HTML and complete: it may redirect itself.
    public var document: NavigationDocument?

    public init(url: String, redirects: Int, end: End, document: NavigationDocument? = nil) {
        self.url = url
        self.redirects = redirects
        self.end = end
        self.document = document
    }
}

/// An HTML page a click-through ended on.
public struct NavigationDocument: Sendable, Hashable {
    public var url: String
    public var html: String
    /// Where its `Refresh` header goes, resolved against `url`.
    public var refreshTarget: String?

    public init(url: String, html: String, refreshTarget: String? = nil) {
        self.url = url
        self.html = html
        self.refreshTarget = refreshTarget
    }

    /// The target of a `Refresh` header (`0; url=/next`, quoted or not), absolute; `nil` when it names none (a reload).
    public static func refreshTarget(header: String?, base: URL?) -> String? {
        guard let header, let separator = header.firstIndex(where: { $0 == ";" || $0 == "," }) else { return nil }
        var rest = header[header.index(after: separator)...].trimmingCharacters(in: .whitespaces)
        guard rest.lowercased().hasPrefix("url") else { return nil }
        rest = rest.dropFirst(3).trimmingCharacters(in: .whitespaces)
        guard rest.hasPrefix("=") else { return nil }
        rest = rest.dropFirst().trimmingCharacters(in: .whitespaces)
        if let quote = rest.first, quote == "\"" || quote == "'" {
            rest = String(rest.dropFirst().prefix { $0 != quote })
        }
        guard !rest.isEmpty else { return nil }
        return URL(string: rest, relativeTo: base)?.absoluteString ?? rest
    }
}
