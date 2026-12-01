import Foundation
import RTBKit

/// A value of the pasted bid request that identifies or locates a person.
public struct RequestIdentifier: Sendable, Hashable {
    public enum Strength: Sendable, Hashable {
        /// Replaced wherever it occurs.
        case strong
        /// A word or a number that means something else elsewhere (a city, a year of birth): replaced in the request itself
        /// and where it is a URL parameter's whole value.
        case weak
        /// A coordinate: replaced wherever it occurs, also with more or fewer decimals.
        case coordinate
    }

    /// What it is: `ifa`, `buyeruid`, `lat` …
    public var label: String
    public var value: String
    public var strength: Strength

    public init(label: String, value: String, strength: Strength) {
        self.label = label
        self.value = value
        self.strength = strength
    }
}

/// Reads the identifiers of a bid request (OpenRTB 2.x or 3.0, pure): every value under `user`, the device's ids, address,
/// User-Agent and location, the consent strings, and anything elsewhere in the request whose name says it is one. What the
/// macros already treat as identifiers (`MacroContext.requestIdentifierMacros`) is added by `adding(macros:)`.
public enum RequestIdentifiers {
    /// More values than any request has. What a name says is an identifier has a limit of its own: no list of other values,
    /// however long, crowds it out.
    static let maxNamed = 5_000
    static let maxOther = 1_000

    /// Names that say what they hold, wherever they are.
    static let identifierNames: Set<String> = [
        "ifa", "idfa", "idfv", "ifv", "gaid", "aaid", "adid", "advertisingid", "advertising_id", "oaid", "imei", "android_id", "androidid", "deviceid", "device_id",
        "didsha1", "didmd5", "dpidsha1", "dpidmd5", "macsha1", "macmd5", "mac", "ip", "ipv6", "ua", "buyeruid", "buyerid", "userid", "user_id", "uid", "uid2", "email",
        "phone", "consent", "gdpr_consent", "tcstring", "gpp", "gpp_string", "us_privacy", "ccpa", "lat", "lon", "lng", "latitude", "longitude", "idfamd5", "idfasha1",
        "gaidmd5", "gaidsha1", "sessionid", "session_id", "consented_providers", "addtl_consent", "tpid", "publisher_user_id", "ppid",
    ]

    /// Names inside `user` that hold the name of a company or a kind of id, not a person's value.
    private static let notIdentifying: Set<String> = ["source", "inserter", "matcher", "name", "atype", "mm", "domain"]
    private static let weakNames: Set<String> = ["gender", "yob", "keywords", "country", "region", "regionfips104", "metro", "city", "zip", "utcoffset", "type", "accuracy",
                                                 "lastfix", "ipservice", "carrier", "language", "us_privacy"]
    private static let coordinateNames: Set<String> = ["lat", "lon", "lng", "latitude", "longitude"]

    /// The identifiers of `request` (the pasted text).
    public static func read(_ request: String) -> [RequestIdentifier] { read([request]) }

    /// The identifiers of all of `requests`, each once.
    public static func read(_ requests: [String]) -> [RequestIdentifier] {
        var seen: Set<RequestIdentifier> = []
        return requests.flatMap { request -> [RequestIdentifier] in
            guard let value = parse(request) else { return [] }
            var collector = Collector()
            collector.visit(value, name: "", place: .elsewhere, depth: 0)
            return collector.named + collector.other
        }
        .filter { seen.insert($0).inserted }
    }

    /// The pasted request as JSON; `nil`: it is none.
    static func parse(_ request: String) -> JSONValue? {
        let text = JSONEscapedText.unescaped(request)?.text ?? request
        guard let value = try? JSONValue.parse(text), case .object = value else { return nil }
        return value
    }

    /// Plus the identifiers among the macro values in use (a request's, or the Macros pane's).
    public static func adding(macros context: MacroContext, to identifiers: [RequestIdentifier]) -> [RequestIdentifier] {
        var result = identifiers
        for key in MacroContext.requestIdentifierMacros.sorted() {
            let label = key.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
            let values = (context.custom[key].map { [$0] } ?? []) + (context.customLists[key] ?? [])
            for value in values where !value.isEmpty {
                result.append(RequestIdentifier(label: label, value: value, strength: key == "[LATLONG]" ? .coordinate : value.count < 6 ? .weak : .strong))
            }
        }
        var seen: Set<String> = []
        return result.filter { seen.insert($0.value.lowercased()).inserted }
    }

    /// `request` with every identifier replaced by its label (for the excerpt the assistant is shown); `nil`: not JSON.
    public static func redacted(_ request: String) -> String? {
        parse(request).map { Collector.redacting($0, name: "", place: .elsewhere, depth: 0).serialized() }
    }

    private enum Place { case elsewhere, user, device, regs, geo, data }

    private struct Collector {
        /// What a name says is one, and a user's own id.
        var named: [RequestIdentifier] = []
        var other: [RequestIdentifier] = []
        private var seen: Set<String> = []

        mutating func visit(_ value: JSONValue, name: String, place: Place, depth: Int) {
            guard depth <= JSONValue.maxNestingDepth,
                  named.count < RequestIdentifiers.maxNamed || other.count < RequestIdentifiers.maxOther else { return }
            switch value {
            case let .object(members):
                let inside = Self.place(of: name, in: place)
                for (key, member) in members.sorted(by: { $0.key < $1.key }) { visit(member, name: key, place: inside, depth: depth + 1) }
            case let .array(values):
                for element in values { visit(element, name: name, place: place, depth: depth + 1) }
            case .string, .int, .double:
                guard let strength = Self.strength(name: name, value: value, place: place), let text = Self.text(value), !text.isEmpty else { return }
                let label = name.lowercased()
                guard seen.insert(label + "=" + text).inserted else { return }
                let identifier = RequestIdentifier(label: label, value: text, strength: strength)
                if RequestIdentifiers.identifierNames.contains(label) || strength == .coordinate || (place == .user && label == "id") {
                    if named.count < RequestIdentifiers.maxNamed { named.append(identifier) }
                } else if other.count < RequestIdentifiers.maxOther {
                    other.append(identifier)
                }
            case .bool, .null:
                break
            }
        }

        static func redacting(_ value: JSONValue, name: String, place: Place, depth: Int) -> JSONValue {
            guard depth <= JSONValue.maxNestingDepth else { return .null }
            switch value {
            case let .object(members):
                let inside = Self.place(of: name, in: place)
                return .object(members.reduce(into: [:]) { $0[$1.key] = redacting($1.value, name: $1.key, place: inside, depth: depth + 1) })
            case let .array(values):
                return .array(values.map { redacting($0, name: name, place: place, depth: depth + 1) })
            case .string, .int, .double:
                return strength(name: name, value: value, place: place) == nil ? value : .string(IdentifierRedactor.mark(name.lowercased()))
            case .bool, .null:
                return value
            }
        }

        private static func place(of name: String, in place: Place) -> Place {
            switch name.lowercased() {
            case "user": .user
            case "device": .device
            case "regs": .regs
            case "geo": .geo
            // A user's segments are many, and their ids are not the user's.
            case "data", "segment": place == .user ? .data : place
            default: place
            }
        }

        private static func text(_ value: JSONValue) -> String? {
            switch value {
            case let .string(text): text.trimmingCharacters(in: .whitespacesAndNewlines)
            case let .int(number): String(number)
            case let .double(number): number.isFinite ? "\(number)" : nil
            default: nil
            }
        }

        /// How a value is replaced; `nil`: it identifies nobody.
        private static func strength(name: String, value: JSONValue, place: Place) -> RequestIdentifier.Strength? {
            let name = name.lowercased()
            if coordinateNames.contains(name) { return .coordinate }
            let isText: Bool
            if case .string = value { isText = true } else { isText = false }
            switch place {
            case .geo:
                return .weak
            case .user, .data:
                if notIdentifying.contains(name) { return nil }
                if weakNames.contains(name) { return .weak }
                return isText || identifierNames.contains(name) || name == "id" ? .strong : .weak
            case .regs:
                guard isText else { return nil }
                return weakNames.contains(name) || (text(value)?.count ?? 0) < 8 ? .weak : .strong
            case .device:
                if weakNames.contains(name), name != "language", name != "type" { return .weak }
                return identifierNames.contains(name) ? .strong : nil
            case .elsewhere:
                guard isText, identifierNames.contains(name) else { return nil }
                return weakNames.contains(name) ? .weak : .strong
            }
        }
    }
}
