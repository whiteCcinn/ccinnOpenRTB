import Foundation

/// Compares advertiser domains as block and allow lists mean them: by host, whatever the case, `www.` or a scheme; an entry
/// covers its subdomains.
struct AdvertiserDomains {
    /// The longest DNS name (RFC 1035 §2.3.4); a longer text is only compared whole.
    private static let longestName = 253

    private let hosts: Set<String>
    private let registrable: Set<String>

    init(_ domains: [String]) {
        hosts = Set(domains.map(Self.host))
        registrable = Set(hosts.filter { $0.utf8.count <= Self.longestName }.map(CookieSite.registrableDomain).filter { !CookieSite.isPublicSuffix($0) })
    }

    /// The entry that is `domain` or a parent of it. A public suffix (`com`, `co.uk`) covers nothing but itself.
    func entry(covering domain: String) -> String? {
        let host = Self.host(domain)
        if hosts.contains(host) { return host }
        guard host.utf8.count <= Self.longestName else { return nil }
        var rest = Substring(host)
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            let parent = String(rest)
            if hosts.contains(parent), !CookieSite.isPublicSuffix(parent) { return parent }
        }
        return nil
    }

    /// An entry of the same site (registrable domain) as `domain`.
    func hasRelative(of domain: String) -> Bool {
        let host = Self.host(domain)
        return host.utf8.count <= Self.longestName && registrable.contains(CookieSite.registrableDomain(of: host))
    }

    /// `https://WWW.Ford.com/cars` → `ford.com`.
    static func host(_ domain: String) -> String {
        var text = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()[...]
        if let scheme = text.range(of: "://") { text = text[scheme.upperBound...] }
        text = text.prefix { $0 != "/" && $0 != "?" && $0 != "#" && $0 != ":" }
        while text.last == "." { text = text.dropLast() }
        if text.hasPrefix("www."), text.dropFirst(4).contains(".") { text = text.dropFirst(4) }
        return String(text)
    }
}
