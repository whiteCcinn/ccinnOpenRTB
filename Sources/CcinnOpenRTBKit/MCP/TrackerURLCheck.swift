import Foundation
import RTBKit

/// What can be told about a tracker's URL without requesting it (pure).
public struct TrackerFinding: Sendable, Hashable {
    public enum Severity: Int, Sendable, Hashable, Comparable {
        case note, warning, problem

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }

        public var name: String {
            switch self {
            case .note: "note"
            case .warning: "warning"
            case .problem: "problem"
            }
        }
    }

    public var severity: Severity
    public var code: String
    public var text: String

    public init(_ severity: Severity, _ code: String, _ text: String) {
        self.severity = severity
        self.code = code
        self.text = text
    }
}

public enum TrackerURLCheck {
    /// Longer URLs are refused by some servers and CDNs (many defaults are 8 KB of request line, some 2 KB).
    static let longURL = 2_048
    static let tooLongURL = 8_192
    /// A longer one is refused everywhere: nothing else is said of it.
    static let absurdURL = 64 << 10

    /// - Parameters:
    ///   - url: with macros expanded.
    ///   - isSecure: the impression asks for HTTPS (`imp.secure` 1); `nil`: the request does not say.
    ///   - isNavigation: a click-through's destination: any app's scheme is fine.
    public static func findings(template: String, url: String, unknownMacros: [String], isSecure: Bool?, isNavigation: Bool) -> [TrackerFinding] {
        var findings: [TrackerFinding] = []
        func add(_ severity: TrackerFinding.Severity, _ code: String, _ text: String) { findings.append(TrackerFinding(severity, code, text)) }

        if url.utf8.count > absurdURL { return [TrackerFinding(.problem, "too_long", "\(url.utf8.count) bytes: no server takes such a URL.")] }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [TrackerFinding(.problem, "empty", "The URL is empty.")] }
        if trimmed != url { add(.warning, "surrounding_space", "Spaces or line breaks around the URL; some SDKs do not trim them.") }
        if trimmed.contains(where: \.isWhitespace) { add(.problem, "whitespace", "The URL contains a space or a line break: many HTTP stacks refuse it.") }

        let scheme = URLText.scheme(trimmed)
        switch scheme {
        case "https"?: break
        case "http"?:
            if isSecure == true {
                add(.problem, "insecure", "http: on an impression with `secure` 1: exchanges and SDKs refuse it.")
            } else if !isNavigation {
                add(.warning, "insecure", "http: iOS (App Transport Security) and Android 9+ block cleartext requests unless the app allows them, and an https page blocks it as mixed content.")
            }
        case nil:
            add(.problem, trimmed.hasPrefix("//") ? "scheme_relative" : "no_scheme",
                trimmed.hasPrefix("//") ? "No scheme (`//…`): a native SDK has no page to take it from." : "Not an absolute URL (no scheme).")
        case let other?:
            if !isNavigation { add(.problem, "scheme", "\(other): cannot be requested as a tracker.") }
        }
        if scheme == "http" || scheme == "https" { findings += hostFindings(trimmed) }

        if !unknownMacros.isEmpty {
            let names = unknownMacros.prefix(6).joined(separator: ", ")
            let encoded = unknownMacros.contains { $0.hasPrefix("%") }
            let where_ = isNavigation ? "the destination" : "the URL"
            add(.problem, "unresolved_macro", "Nobody replaces \(names): \(where_) is sent with it as written."
                + (encoded ? " Percent-encoded macros are not recognised by exchanges or players." : "")
                + (unknownMacros.contains { $0.hasPrefix("[") } ? " `[…]` is a VAST macro: only a VAST player replaces it, not an exchange or a Native SDK." : "")
                + dollarText(unknownMacros.filter { $0.hasPrefix("${") }))
        }
        if let placeholder = otherPlaceholder(in: trimmed) {
            add(.warning, "foreign_placeholder", "\(placeholder) looks like another system's placeholder that was not filled.")
        }
        let empty = emptied(template: template, url: trimmed)
        if !empty.isEmpty {
            add(.note, "macro_without_value", "Macros without a value here: \(empty.prefix(6).joined(separator: ", ")). The simulator sends what the request and the Macros panel supply.")
        }
        findings += encodingFindings(trimmed)
        if trimmed.utf8.count > tooLongURL {
            add(.problem, "too_long", "\(trimmed.utf8.count) bytes: most servers refuse a request line over 8 KB.")
        } else if trimmed.utf8.count > longURL {
            add(.warning, "long", "\(trimmed.utf8.count) bytes: some servers, proxies and loggers cut URLs at 2 KB.")
        }
        return findings
    }

    /// Why `${…}` stayed: OpenRTB's own in a place nobody substitutes, or no macro of OpenRTB's.
    private static func dollarText(_ macros: [String]) -> String {
        guard !macros.isEmpty else { return "" }
        let isStandard = macros.contains { macro in ["${AUCTION_", "${OPENRTB_", "${CUSTOM_"].contains { macro.uppercased().hasPrefix($0) } }
        return isStandard ? " The exchange replaces `${…}` in `adm` and in its notices, not in a document that is fetched later, and only the macros it knows."
            : " It is no macro of OpenRTB's (2.6 §4.4), and the bid defines none of that name."
    }

    private static func hostFindings(_ url: String) -> [TrackerFinding] {
        guard let host = URLText.host(url), !host.isEmpty else { return [TrackerFinding(.problem, "no_host", "The URL has no host.")] }
        var findings: [TrackerFinding] = []
        if MacroTokens.find(in: url.prefix { $0 != "?" }.description).contains(where: { host.contains($0.text.lowercased()) }) {
            return [TrackerFinding(.problem, "macro_in_host", "The host is a macro that was not replaced.")]
        }
        if host == "localhost" || host.hasSuffix(".local") || isPrivate(host) {
            findings.append(TrackerFinding(.warning, "private_host", "\(host) is only reachable on your own network: a phone outside it reports nothing."))
        } else if !host.contains("."), !host.contains(":") {
            findings.append(TrackerFinding(.problem, "host", "\(host) is no public host name."))
        } else if !host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-.:".contains($0)) }) {
            let allowed = host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) }
            findings.append(allowed ? TrackerFinding(.warning, "host_underscore", "\(host): an underscore is not allowed in host names; some stacks refuse it.")
                : TrackerFinding(.problem, "host", "\(host.prefix(80)) is no valid host name."))
        }
        let authority = url.drop { $0 != "/" }.dropFirst(2).prefix { !"/?#".contains($0) }
        if authority.contains("@") { findings.append(TrackerFinding(.warning, "credentials", "A user name or password before the host: many clients drop or refuse it.")) }
        if let fragment = url.firstIndex(of: "#") {
            findings.append(TrackerFinding(.warning, "fragment", "Everything from `#` on (\(url.distance(from: fragment, to: url.endIndex)) characters) is not sent."))
        }
        return findings
    }

    private static func encodingFindings(_ url: String) -> [TrackerFinding] {
        var findings: [TrackerFinding] = []
        if url.range(of: "&amp;", options: .caseInsensitive) != nil {
            findings.append(TrackerFinding(.problem, "html_escaped", "`&amp;` in the URL: it was HTML-escaped once too often, and parameters after it arrive as `amp;name`."))
        }
        if url.range(of: "\\u0026") != nil || url.contains("\\/") {
            findings.append(TrackerFinding(.problem, "json_escaped", "JSON escapes (`\\u0026`, `\\/`) are still in the URL: it was escaped once too often."))
        }
        if let twice = url.range(of: "%25[0-9A-Fa-f]{2}", options: .regularExpression) {
            let sample = url[twice]
            findings.append(TrackerFinding(.warning, "encoded_twice", "Percent-encoded twice (`\(sample)`…): right for a URL nested in a parameter of a nested URL, wrong anywhere else."))
        }
        if url.range(of: "%(?![0-9A-Fa-f]{2})", options: .regularExpression) != nil, !url.contains("%%") {
            findings.append(TrackerFinding(.warning, "bad_percent", "A `%` that starts no escape: servers read it differently."))
        }
        if let bare = url.first(where: { "\"<>\\^`|".contains($0) }) {
            findings.append(TrackerFinding(.warning, "unescaped", "`\(bare)` is not allowed in a URL unescaped; some stacks refuse it."))
        }
        return findings
    }

    /// `%%MACRO%%`, `{{macro}}`, `__MACRO__`, `{MACRO}`.
    private static func otherPlaceholder(in url: String) -> String? {
        for pattern in ["%%[A-Z][A-Z0-9_]+(:[^%]*)?%%", "\\{\\{[A-Za-z0-9_. ]+\\}\\}", "__[A-Z][A-Z0-9_]+__", "(?<![$%])\\{[A-Z][A-Z0-9_]{2,}\\}"] {
            if let range = url.range(of: pattern, options: .regularExpression) { return String(url[range].prefix(60)) }
        }
        return nil
    }

    /// Parameters a macro left empty, or at VAST's "unknown" (-1).
    private static func emptied(template: String, url: String) -> [String] {
        let sent = Dictionary(URLText.queryItems(url).map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        return URLText.queryItems(template).compactMap { item in
            let tokens = MacroTokens.find(in: item.value)
            guard tokens.count == 1, let token = tokens.first, token.text == item.value, let value = sent[item.name], value.isEmpty || value == "-1" else { return nil }
            return token.text
        }
    }

    private static func isPrivate(_ host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4 else { return host == "::1" }
        return parts[0] == 10 || parts[0] == 127 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1]))
            || (parts[0] == 169 && parts[1] == 254) || parts[0] == 0
    }
}
