import Foundation

/// A value of the pasted JSON and where it is, as a person writes it: `seatbid[0].bid[0].mtype`.
struct LocatedJSON {
    let value: JSONValue
    let path: String

    init(_ value: JSONValue, path: String = "") {
        self.value = value
        self.path = path
    }

    /// The member `key` of an object; `nil` when there is none or it is null.
    func member(_ key: String) -> LocatedJSON? {
        guard let member = value[key], member != .null else { return nil }
        return LocatedJSON(member, path: path.isEmpty ? key : path + "." + key)
    }

    /// The members `keys` name, one inside the other.
    func member(at keys: String...) -> LocatedJSON? {
        var current: LocatedJSON? = self
        for key in keys { current = current?.member(key) }
        return current
    }

    /// The objects of the array `key` with their indices, as `JSONObjectReader.objects` reads it (a lone object is one).
    func objects(_ key: String) -> [(index: Int, object: LocatedJSON)] {
        guard let member = member(key) else { return [] }
        switch member.value {
        case let .array(elements):
            return elements.enumerated().compactMap { index, element in
                guard case .object = element else { return nil }
                return (index, LocatedJSON(element, path: member.path + "[\(index)]"))
            }
        case .object:
            return [(0, member)]
        default:
            return []
        }
    }

    /// What a person reads there: a container or a long string is cut short.
    var quote: AdQuote {
        let text = switch value {
        case .object: "{…}"
        case .array: "[…]"
        default: value.serialized()
        }
        return AdQuote(path: path, value: text.count > Self.longestValue ? text.prefix(Self.longestValue) + "…" : text)
    }

    static let longestValue = 64

    /// The text of a scalar, as the readers accept it for an id (`"1"`, `1`).
    var scalarText: String? {
        switch value {
        case let .string(text): text
        case .int, .double: value.serialized()
        case .null, .bool, .array, .object: nil
        }
    }

    var number: Int? { value.intValue.flatMap { Int(exactly: $0) } }

    /// 1, true, or another number that is not 0, as `JSONObjectReader.flag` reads it.
    var isSet: Bool {
        if case let .bool(flag) = value { return flag }
        return number.map { $0 != 0 } ?? false
    }
}

/// The pasted texts, to quote where a fact is written. They decide nothing: what is true of the ad comes from the parsed
/// bid and request.
struct AdDocuments {
    /// The response's root; `nil` for markup, or a text that is not JSON.
    let response: LocatedJSON?
    /// `imp[i]` of an OpenRTB 2.x request, `item[i]` of a 3.0 one.
    let impression: LocatedJSON?
    /// The bid object.
    let bid: LocatedJSON?

    init(_ input: AdExplanationInput, bid explained: ExplainedBid?) {
        let root: LocatedJSON? = switch input.kind {
        case .bidResponse: Self.parse(input.responseText).map { LocatedJSON($0) }
        default: nil
        }
        let body = root.map { $0.member(at: "openrtb", "response") ?? $0 }
        response = body
        bid = explained.flatMap { Self.bid($0.candidate, in: body) }
        impression = explained?.impression.flatMap { impression in
            Self.parse(input.requestText).flatMap { Self.impression(id: impression.id, in: LocatedJSON($0)) }
        }
    }

    /// The text as the parsers read it: unescaped when it was copied out of a JSON string.
    static func parse(_ text: String) -> JSONValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let unescaped = JSONEscapedText.unescaped(trimmed)?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return try? JSONValue.parse(unescaped.flatMap { MarkupSniffer.startsLikeInput($0) ? $0 : nil } ?? trimmed)
    }

    /// Where the bid is in a response of `kind`, from its id ("seat.bid").
    static func bidPath(_ candidate: AdCandidate, kind: InputKind) -> String {
        let indices = candidate.id.split(separator: ".").compactMap { Int($0) }
        guard indices.count == 2 else { return "bid" }
        let path = "seatbid[\(indices[0])].bid[\(indices[1])]"
        if case .bidResponse(.v3) = kind { return "openrtb.response." + path }
        return path
    }

    /// The bid object of `candidate` (its id is "seat.bid"); `nil` when the text there is not this bid's (edited since).
    private static func bid(_ candidate: AdCandidate, in response: LocatedJSON?) -> LocatedJSON? {
        let indices = candidate.id.split(separator: ".").compactMap { Int($0) }
        guard let response, indices.count == 2,
              let seat = response.objects("seatbid").first(where: { $0.index == indices[0] })?.object,
              let bid = seat.objects("bid").first(where: { $0.index == indices[1] })?.object,
              (bid.member("id")?.scalarText ?? "") == candidate.bidID,
              (bid.member("price")?.value.doubleValue ?? 0) == candidate.price else { return nil }
        return bid
    }

    /// The impression the request reader named `id` (its own, else its position).
    private static func impression(id: String, in request: LocatedJSON) -> LocatedJSON? {
        let items = request.member("openrtb") == nil ? request.objects("imp")
            : request.member(at: "openrtb", "request")?.objects("item") ?? []
        return items.first { ($0.object.member("id")?.scalarText ?? String($0.index + 1)) == id }?.object
    }

    /// AdCOM `media.ad` of a 3.0 bid.
    var media: LocatedJSON? { bid?.member(at: "media", "ad") }
    /// AdCOM `spec.placement` of a 3.0 item.
    var placement: LocatedJSON? { impression?.member(at: "spec", "placement") }
    /// The request's video: 2.x `imp.video`, AdCOM `placement.video`.
    var requestVideo: LocatedJSON? { (placement ?? impression)?.member("video") }

    // MARK: Where the request says it

    /// The member that makes the impression rewarded, in the order the request reader looks.
    var rewarded: LocatedJSON? {
        let places = [impression?.member("rwdd"), impression?.member(at: "ext", "is_rewarded_inventory"),
                      impression?.member(at: "ext", "prebid", "is_rewarded_inventory"), placement?.member("reward")]
        return places.lazy.compactMap { $0 }.first(where: \.isSet)
    }

    /// The member that makes it an interstitial.
    var interstitial: LocatedJSON? {
        let flags = [impression?.member("instl"), placement?.member(at: "display", "instl")]
        if let flag = flags.lazy.compactMap({ $0 }).first(where: \.isSet) { return flag }
        return videoPlacement
    }

    /// The member that says where the video plays: `plcmt` wins when it has a value of its list, then `placement` / `ptype`.
    var videoPlacement: LocatedJSON? {
        if let plcmt = requestVideo?.member("plcmt"), let code = plcmt.number, (1...4).contains(code) { return plcmt }
        return requestVideo?.member("placement") ?? requestVideo?.member("ptype")
    }

    /// The request's size, where the reader took it: the format's own, else the first of its list.
    var requestSize: [LocatedJSON] {
        func size(_ object: LocatedJSON?) -> [LocatedJSON]? {
            guard let width = object?.member("w"), let height = object?.member("h"), (width.number ?? 0) > 0, (height.number ?? 0) > 0 else { return nil }
            return [width, height]
        }
        let display = impression?.member("banner") ?? placement?.member("display")
        let formats = (display?.objects("format") ?? []) + (display?.objects("displayfmt") ?? [])
        return size(display) ?? formats.lazy.compactMap { size($0.object) }.first ?? size(requestVideo) ?? []
    }

    /// The bid's own size.
    var bidSize: [LocatedJSON] {
        let object = media?.member("display") ?? bid
        guard let width = object?.member("w"), let height = object?.member("h") else { return [] }
        return [width, height]
    }

    /// The API frameworks the bid says its markup needs: 2.6 `apis`, 2.5 `api`, AdCOM `api`.
    var bidAPIs: LocatedJSON? {
        bid?.member("apis") ?? bid?.member("api") ?? media?.member(at: "display", "api")
    }
}
