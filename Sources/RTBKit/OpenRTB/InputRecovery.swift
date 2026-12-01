import Foundation

/// Something the simulator reads, found inside an input that is not it: a bid response in an envelope, an array, a string
/// or a log line; a bid without its response; markup next to other members; a bid request in the response's place. It is
/// only ever an offer: nothing is read until the user chooses it, and then the issues say so (`input.recovered`).
public struct InputRecovery: Sendable, Hashable, Identifiable {
    public enum Content: String, Sendable, Hashable {
        case bidResponse
        /// One member of a response's `seatbid`.
        case seatBid
        case bid
        case vast, native, html
        /// Belongs in the Request field.
        case bidRequest
    }

    public let content: Content
    /// Where it is: a JSON pointer ("/data") when the whole input is JSON, else a position ("line 1, column 40"); empty
    /// when it is the whole input.
    public let place: String
    /// Where it starts in the pasted text.
    public let position: TextPosition
    let trail: SourceTrail
    let envelope: Envelope?

    public var id: String { "\(content.rawValue)@\(position.offset)" }

    /// The text to read, cut out of the `pasted` text it was found in; `nil` for another text.
    public func text(in pasted: String) -> String? {
        trail.document(in: pasted)
    }

    /// "bid response".
    public var noun: String {
        switch content {
        case .bidResponse: "bid response"
        case .seatBid: "seat's bids"
        case .bid: "bid"
        case .vast: "VAST document"
        case .native: "Native markup"
        case .html: "HTML markup"
        case .bidRequest: "bid request"
        }
    }

    /// "bid responses".
    public var pluralNoun: String {
        switch content {
        case .bidResponse, .bid, .vast, .bidRequest: noun + "s"
        case .seatBid: "seats' bids"
        case .native, .html: "pieces of " + noun
        }
    }

    /// "a bid response".
    public var phrase: String {
        switch content {
        case .native, .html: noun
        default: "a " + noun
        }
    }

    /// The offer's button: "Use the response found at /data".
    public var actionTitle: String {
        let found = place.isEmpty ? "" : " found at \(place)"
        switch content {
        case .bidResponse: return "Use the response" + found
        case .seatBid: return place.isEmpty ? "Use it as the only seat of a response" : "Use the seat's bids" + found
        case .bid: return place.isEmpty ? "Use it as the only bid of a response" : "Use the bid" + found
        case .vast, .native, .html: return "Use the \(noun)" + found
        case .bidRequest: return place.isEmpty ? "Move it to the Request field" : "Copy the request\(found) to the Request field"
        }
    }

    /// What the issue that records the choice says.
    var note: String {
        guard !place.isEmpty else {
            return content == .seatBid ? "The input is one member of `seatbid`: it is read as the only seat of a response."
                : "The input is a \(noun) on its own: it is read as the only one of a response."
        }
        return "The \(noun) found at \(place) is read; the rest of the input is ignored. The issues' paths start at "
            + (envelope == nil ? "it." : "a response that holds only it.")
    }

    /// The response a lone bid or seat is read in: what surrounds it, and where it is then.
    struct Envelope: Sendable, Hashable {
        let prefix: String
        let suffix: String
        let pointer: String

        static let bid = Envelope(prefix: #"{"seatbid":[{"bid":["#, suffix: "]}]}", pointer: "/seatbid/0/bid/0")
        static let seatBid = Envelope(prefix: #"{"seatbid":["#, suffix: "]}", pointer: "/seatbid/0")
        static let bid3 = Envelope(prefix: openRTB3 + #"{"seatbid":[{"bid":["#, suffix: "]}]}}}", pointer: "/openrtb/response/seatbid/0/bid/0")
        static let seatBid3 = Envelope(prefix: openRTB3 + #"{"seatbid":["#, suffix: "]}}}", pointer: "/openrtb/response/seatbid/0")

        private static let openRTB3 = #"{"openrtb":{"ver":"3.0","domainspec":"adcom","domainver":"1.0","response":"#
    }
}

extension InputParser {
    public typealias Reader = (_ text: String, _ request: String?) -> ParsedInput

    /// Parses what `recovery` found in `text` instead of `text` itself, and records it. Without a recovery — or with one
    /// made for another text, or a bid request — parses `text`.
    public static func parse(_ text: String, request: String?, using recovery: InputRecovery?,
                             reader: Reader = { InputParser.parse($0, request: $1) }) -> ParsedInput {
        guard let recovery, recovery.content != .bidRequest, let found = recovery.text(in: text) else { return reader(text, request) }
        var parsed = reader(found, request)
        if let envelope = recovery.envelope {
            // The envelope is ours: what the response itself lacks is not the input's mistake.
            parsed.issues.removeAll { !$0.path.hasPrefix("request:") && !$0.path.hasPrefix(envelope.pointer) }
        }
        let map = SourceMap(pasted: text, trail: recovery.trail)
        for index in parsed.issues.indices where !parsed.issues[index].path.hasPrefix("request:") {
            parsed.issues[index].position = parsed.issues[index].position.flatMap { map.position(of: $0.offset) }
        }
        parsed.issues.insert(ValidationIssue(.info, code: "input.recovered", message: recovery.note, path: "", position: recovery.position), at: 0)
        parsed.source = recovery.trail.appending(parsed.source)
        parsed.recoveries = []
        return parsed
    }
}
