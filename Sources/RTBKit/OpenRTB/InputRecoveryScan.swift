import Foundation

/// Looks for what the simulator reads inside an input that is not it (pure). Bounded: at most `maxOffers` finds, a node
/// count for JSON trees, and a byte budget proportional to the input for everything that reads text again — hostile input
/// (megabytes of `{`, JSON in strings in JSON) ends the search early, never the responsiveness.
struct InputRecoveryScan {
    struct Result {
        var recoveries: [InputRecovery] = []
        /// JSON inside other text that starts like something to read but is broken: where, and why. The longest one.
        var brokenJSON: (start: Int, failure: JSONSyntaxScan.Failure)?
    }

    static let maxOffers = 20
    static let maxNodes = 50_000
    /// JSON in strings (and escaped text) is followed this deep.
    static let maxEmbedding = 3
    /// Bytes read again: a multiple of the input, and an amount small inputs never use up.
    static let budgetFactor = 4
    static let baseBudget = 4 << 20

    private let pasted: String
    private var budget: Int
    private var nodes = Self.maxNodes
    private var offersTried = 0
    private var result = Result()
    private var broken: (start: Int, end: Int, bytes: [UInt8], trail: SourceTrail)?

    /// - Parameters:
    ///   - document: the document the input was read as.
    ///   - pasted: the text it came from; positions are in it.
    ///   - isJSON: `false` when it is known not to parse.
    static func run(_ document: InputDocument, in pasted: String, isJSON: Bool = true) -> Result {
        let bytes = Array(document.text.utf8)
        var scan = InputRecoveryScan(pasted: pasted, budget: bytes.count * budgetFactor + baseBudget)
        if isJSON {
            scan.document(bytes, trail: document.trail, pointer: "", depth: 0)
        } else {
            scan.text(bytes, trail: document.trail, depth: 0)
        }
        scan.placeBrokenJSON()
        return scan.result
    }

    private init(pasted: String, budget: Int) {
        self.pasted = pasted
        self.budget = budget
    }

    private var isDone: Bool { offersTried >= Self.maxOffers || nodes <= 0 || budget <= 0 }

    private mutating func charge(_ bytes: Int) -> Bool {
        budget -= max(bytes, 1)
        return budget > 0
    }

    // MARK: Documents

    /// - Parameter pointer: where the document is in an input that is JSON all the way; `nil`: inside other text.
    private mutating func document(_ bytes: [UInt8], trail: SourceTrail, pointer: String?, depth: Int) {
        guard !isDone, charge(bytes.count) else { return }
        let start = bytes.withUnsafeBytes { JSONLocator.skipWhitespace($0, from: 0) }
        if start < bytes.count, bytes[start] == UInt8(ascii: "{") || bytes[start] == UInt8(ascii: "["),
           let value = try? JSONValue.parse(Data(bytes)) {
            walk(value, in: bytes, trail: trail, pointer: pointer, depth: depth)
        } else {
            text(bytes, trail: trail, depth: depth)
        }
    }

    // MARK: JSON trees

    /// Breadth first (an outer response before what its `ext` may hold), members by name.
    private mutating func walk(_ root: JSONValue, in bytes: [UInt8], trail: SourceTrail, pointer: String?, depth: Int) {
        var queue: [(value: JSONValue, tokens: [String])] = [(root, [])]
        var next = 0
        while next < queue.count, !isDone {
            let (value, tokens) = queue[next]
            next += 1
            nodes -= 1
            switch value {
            case let .object(members):
                if let (content, envelope) = Self.content(of: members) {
                    offer(content, envelope: envelope, at: tokens, in: bytes, trail: trail, pointer: pointer)
                    continue
                }
                // No more wait than may still be visited: each keeps its path.
                for key in members.keys.sorted() where queue.count - next < nodes {
                    if let member = members[key], Self.isWorthReading(member) { queue.append((member, tokens + [key])) }
                }
            case let .array(elements):
                for (index, element) in elements.prefix(max(0, nodes - (queue.count - next))).enumerated() where Self.isWorthReading(element) {
                    queue.append((element, tokens + [String(index)]))
                }
            case let .string(string):
                embedded(string, at: tokens, in: bytes, trail: trail, pointer: pointer, depth: depth)
            default:
                break
            }
        }
    }

    private static func isWorthReading(_ value: JSONValue) -> Bool {
        switch value {
        case let .object(members): !members.isEmpty
        case let .array(elements): !elements.isEmpty
        case let .string(text): text.utf8.count >= 7
        default: false
        }
    }

    /// What an object is, by the members that name it.
    private static func content(of members: [String: JSONValue]) -> (InputRecovery.Content, InputRecovery.Envelope?)? {
        if case let .object(openRTB)? = members["openrtb"] {
            if case .object? = openRTB["response"] { return (.bidResponse, nil) }
            if case .object? = openRTB["request"] { return (.bidRequest, nil) }
        }
        switch members["seatbid"] {
        case .array?, .object?: return (.bidResponse, nil)
        default: break
        }
        if case .array? = members["imp"] { return (.bidRequest, nil) }
        if members["id"] != nil, case .int? = members["nbr"] { return (.bidResponse, nil) }
        if case let .array(bids)? = members["bid"], case let .object(first)? = bids.first, let version = bidVersion(first) {
            return (.seatBid, version == 3 ? .seatBid3 : .seatBid)
        }
        if let version = bidVersion(members) { return (.bid, version == 3 ? .bid3 : .bid) }
        if case .array? = members["assets"] { return (.native, nil) }
        if case let .object(native)? = members["native"], case .array? = native["assets"] { return (.native, nil) }
        return nil
    }

    /// The OpenRTB generation of a bid object (2.x: `impid`; 3.0: `item`, with `media`); `nil` when it is not one.
    private static func bidVersion(_ members: [String: JSONValue]) -> Int? {
        if members["impid"] != nil, ["price", "adm", "nurl"].contains(where: { members[$0] != nil }) { return 2 }
        if members["item"] != nil, members["media"] != nil { return 3 }
        return nil
    }

    /// A string member: markup, JSON, or text that holds JSON.
    private mutating func embedded(_ string: String, at tokens: [String], in bytes: [UInt8], trail: SourceTrail, pointer: String?, depth: Int) {
        guard charge(string.utf8.count) else { return }
        let (trimmed, _) = InputDocument.trimmed(string)
        if MarkupSniffer.isVASTDocument(trimmed) {
            offer(.vast, at: tokens, in: bytes, trail: trail, pointer: pointer)
        } else if tokens.last == "adm", MarkupSniffer.isPlainlyHTML(trimmed) {
            offer(.html, at: tokens, in: bytes, trail: trail, pointer: pointer)
        } else if depth < Self.maxEmbedding, Self.mayHoldJSON(trimmed) {
            guard charge(bytes.count), let body = stringBody(at: tokens, in: bytes), let decoded = JSONEscapedText.decodedBody(bytes[body]) else { return }
            document(decoded, trail: trail.appending(.slice(body)).appending(.unescape),
                     pointer: pointer.map { $0 + Self.pointer(tokens) }, depth: depth + 1)
        }
    }

    /// Holds `{"` (white space allowed) or `{\`: an object, plain or escaped. `${AUCTION_PRICE}` is neither.
    private static func mayHoldJSON(_ text: String) -> Bool {
        var afterBrace = false
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "{"): afterBrace = true
            case 0x20, 0x09, 0x0A, 0x0D: break
            case UInt8(ascii: "\""), UInt8(ascii: "\\"):
                if afterBrace { return true }
            default: afterBrace = false
            }
        }
        return false
    }

    private static func pointer(_ tokens: [String]) -> String {
        tokens.reduce(JSONPointer.root) { $0.appending($1) }.description
    }

    private func locate(_ tokens: [String], in bytes: [UInt8]) -> Range<Int>? {
        let match = bytes.withUnsafeBytes { JSONLocator.locate(tokens, in: $0) }
        return match.matched == tokens.count ? match.value : nil
    }

    /// The inside of the string at `tokens`, without its quotes.
    private func stringBody(at tokens: [String], in bytes: [UInt8]) -> Range<Int>? {
        guard let value = locate(tokens, in: bytes), value.count >= 2, bytes[value.lowerBound] == UInt8(ascii: "\"") else { return nil }
        return (value.lowerBound + 1)..<(value.upperBound - 1)
    }

    // MARK: Text

    /// JSON objects and VAST documents in text that is neither (a log line, several values one after another, the inside
    /// of a JSON string).
    private mutating func text(_ bytes: [UInt8], trail: SourceTrail, depth: Int) {
        var index = 0
        var mayHoldVAST = true
        while index < bytes.count, !isDone {
            switch bytes[index] {
            case UInt8(ascii: "{"):
                index = jsonEnd(at: index, in: bytes, trail: trail, depth: depth) ?? index + 1
            case UInt8(ascii: "<") where mayHoldVAST && Self.startsVAST(bytes, at: index):
                if let end = Self.vastEnd(bytes, from: index) {
                    offer(.vast, range: index..<end, trail: trail)
                    index = end
                } else {
                    mayHoldVAST = false
                    index += 1
                }
            default:
                index += 1
            }
        }
    }

    /// After the JSON object at `index`, when there is one (searched for what it holds).
    private mutating func jsonEnd(at index: Int, in bytes: [UInt8], trail: SourceTrail, depth: Int) -> Int? {
        let next = bytes.withUnsafeBytes { JSONLocator.skipWhitespace($0, from: index + 1) }
        guard next < bytes.count else { return nil }
        switch bytes[next] {
        case UInt8(ascii: "\""):
            let report = bytes.withUnsafeBytes { JSONSyntaxScan.run($0, from: index, allowsTextAfter: true, explains: false) }
            _ = charge(report.end - index)
            if let failure = report.failure {
                note(brokenFrom: index, to: failure.offset, in: bytes, trail: trail)
                return nil
            }
            let object = Array(bytes[index..<report.end])
            if charge(object.count), let value = try? JSONValue.parse(Data(object)) {
                walk(value, in: object, trail: trail.appending(.slice(index..<report.end)), pointer: nil, depth: depth)
            }
            return report.end
        case UInt8(ascii: "\\"):
            // Escaped as inside a JSON string: up to where that string ends.
            guard depth < Self.maxEmbedding else { return nil }
            let (decoded, end) = JSONEscapedText.decode(bytes[index...])
            guard charge(end - index), end > next else { return nil }
            text(decoded, trail: trail.appending(.slice(index..<end)).appending(.unescape), depth: depth + 1)
            return end
        default:
            return nil
        }
    }

    /// Keeps the broken object that was read the furthest: the one the user meant.
    private mutating func note(brokenFrom start: Int, to end: Int, in bytes: [UInt8], trail: SourceTrail) {
        guard end - start > (broken.map { $0.end - $0.start } ?? Self.minBrokenLength) else { return }
        broken = (start, end, bytes, trail)
    }

    /// `{ "x` in prose is not an object someone meant.
    private static let minBrokenLength = 16

    private mutating func placeBrokenJSON() {
        guard let broken, let start = broken.trail.offset(broken.start, in: pasted),
              let end = broken.trail.offset(broken.end, in: pasted),
              let failure = broken.bytes.withUnsafeBytes({ JSONSyntaxScan.run($0, from: broken.start, allowsTextAfter: true).failure }) else { return }
        result.brokenJSON = (start, JSONSyntaxScan.Failure(offset: end, detail: failure.detail, pointer: failure.pointer))
    }

    private static func startsVAST(_ bytes: [UInt8], at index: Int) -> Bool {
        guard index + 5 < bytes.count, bytes[(index + 1)...(index + 4)].elementsEqual("VAST".utf8) else { return false }
        switch bytes[index + 5] {
        case 0x20, 0x09, 0x0A, 0x0D, UInt8(ascii: ">"), UInt8(ascii: "\\"): return true
        default: return false
        }
    }

    /// After `</VAST>` (`<\/VAST>` where slashes are escaped).
    private static func vastEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start + 5
        while index < bytes.count {
            defer { index += 1 }
            guard bytes[index] == UInt8(ascii: "<"), index + 1 < bytes.count else { continue }
            var name = index + 1
            if bytes[name] == UInt8(ascii: "\\") { name += 1 }
            guard name < bytes.count, bytes[name] == UInt8(ascii: "/"), name + 5 < bytes.count,
                  bytes[(name + 1)...(name + 4)].elementsEqual("VAST".utf8) else { continue }
            return bytes[name + 5] == UInt8(ascii: ">") ? name + 6 : nil
        }
        return nil
    }

    // MARK: Offers

    private mutating func offer(_ content: InputRecovery.Content, envelope: InputRecovery.Envelope? = nil, at tokens: [String], in bytes: [UInt8],
                                trail: SourceTrail, pointer: String?) {
        let isString = [.vast, .html].contains(content)
        // The whole input as a response is what was already read; a lone bid or a request in its place is worth saying.
        if tokens.isEmpty, pointer == "", content == .bidResponse || content == .native { return }
        offersTried += 1
        guard let range = isString ? stringBody(at: tokens, in: bytes) : locate(tokens, in: bytes) else { return }
        var found = trail.appending(.slice(range))
        if isString { found = found.appending(.unescape) }
        if let envelope { found = found.appending(.wrap(prefix: envelope.prefix, suffix: envelope.suffix)) }
        guard let position = SourceMap(pasted: pasted, trail: trail).position(of: range.lowerBound) else { return }
        append(content, envelope: envelope, place: pointer.map { $0 + Self.pointer(tokens) } ?? position.description, position: position, trail: found)
    }

    private mutating func offer(_ content: InputRecovery.Content, range: Range<Int>, trail: SourceTrail) {
        offersTried += 1
        guard let position = SourceMap(pasted: pasted, trail: trail).position(of: range.lowerBound) else { return }
        append(content, envelope: nil, place: position.description, position: position, trail: trail.appending(.slice(range)))
    }

    private mutating func append(_ content: InputRecovery.Content, envelope: InputRecovery.Envelope?, place: String, position: TextPosition,
                                 trail: SourceTrail) {
        result.recoveries.append(InputRecovery(content: content, place: place, position: position, trail: trail, envelope: envelope))
    }
}
