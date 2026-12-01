import Foundation

/// A bid with the places of its members in the response, as the request rules check it.
struct BidUnderTest {
    var candidate: AdCandidate
    var places: BidPlaces
}

/// Where a bid's members are: in OpenRTB 2.x all on the bid, in 3.0 partly in its AdCOM media.
struct BidPlaces {
    enum Dialect {
        case version2
        case version3(media: AdFormat)
    }

    let seatbid: JSONPointer
    let bid: JSONPointer
    let dialect: Dialect
    /// The bid has `apis` (2.6); older ones have `api`.
    var usesAPIs = false

    var price: JSONPointer { bid.appending("price") }
    var seat: JSONPointer { seatbid.appending("seat") }
    var impression: JSONPointer { pick("impid", "item", in: bid) }
    var deal: JSONPointer { pick("dealid", "deal", in: bid) }
    var categories: JSONPointer { ad.appending("cat") }
    var categoryTaxonomy: JSONPointer { ad.appending("cattax") }
    var attributes: JSONPointer { ad.appending("attr") }
    var advertisers: JSONPointer { ad.appending("adomain") }
    var bundle: JSONPointer { ad.appending("bundle") }
    var language: JSONPointer { pick("language", "lang", in: ad) }
    var languageTag: JSONPointer { ad.appending("langb") }
    var width: JSONPointer { media.appending("w") }
    var mime: JSONPointer { media.appending("mime") }
    var markup: JSONPointer { media.appending("adm") }
    var apis: JSONPointer { usesAPIs ? bid.appending("apis") : media.appending("api") }
    var subtype: JSONPointer { pick("protocol", "ctype", in: media) }
    var duration: JSONPointer { media.appending("dur") }
    var slotInPod: JSONPointer { bid.appending("slotinpod") }
    var dsa: JSONPointer { bid.appending("ext").appending("dsa") }

    /// The bid, or its AdCOM Ad.
    private var ad: JSONPointer {
        switch dialect {
        case .version2: bid
        case .version3: bid.appending("media").appending("ad")
        }
    }

    /// The bid, or its AdCOM Display, Video or Audio.
    private var media: JSONPointer {
        switch dialect {
        case .version2: bid
        case .version3(media: .video): ad.appending("video")
        case .version3(media: .audio): ad.appending("audio")
        case .version3: ad.appending("display")
        }
    }

    private func pick(_ version2: String, _ version3: String, in object: JSONPointer) -> JSONPointer {
        switch dialect {
        case .version2: object.appending(version2)
        case .version3: object.appending(version3)
        }
    }
}

/// Reads what a bid declares. Members the decoders read too are read without reporting their type again.
enum BidDeclarationReader {
    static func version2(_ bid: JSONObjectReader, seatbid: JSONObjectReader, log: inout IssueLog) -> BidDeclaration {
        var quiet = IssueLog()
        var declared = BidDeclaration(categories: strings("cat", of: bid, log: &log), categoryTaxonomy: bid.int("cattax", log: &log),
                                      attributes: bid.ints("attr", log: &log) ?? [], streamSubtype: bid.int("protocol", log: &log),
                                      duration: bid.int("dur", log: &log), slotInPod: bid.int("slotinpod", log: &log),
                                      language: bid.nonBlankString("language", log: &log), languageTag: bid.nonBlankString("langb", log: &log),
                                      size: OpenRTB2Decoder.size(bid, log: &quiet), seatExt: seatbid.raw("ext"), dsa: DSAReader.bid(bid.raw("ext")))
        declared.apis = bid.ints("apis", log: &log) ?? bid.int("api", log: &log).map { [$0] } ?? []
        declared.ratio = ratio(bid, log: &log)
        return declared
    }

    /// `ad` is the AdCOM Ad: one of `display`, `video`, `audio`.
    static func version3(_ bid: JSONObjectReader, ad: JSONObjectReader?, format: AdFormat, seatbid: JSONObjectReader,
                         log: inout IssueLog) -> BidDeclaration {
        var quiet = IssueLog()
        var declared = BidDeclaration(seatExt: seatbid.raw("ext"), dsa: DSAReader.bid(bid.raw("ext")))
        guard let ad else { return declared }
        declared.categories = strings("cat", of: ad, log: &log)
        declared.categoryTaxonomy = ad.int("cattax", log: &log)
        declared.attributes = ad.ints("attr", log: &log) ?? []
        declared.language = ad.nonBlankString("lang", log: &log)
        switch format {
        case .banner, .native:
            guard let display = ad.object("display", log: &quiet) else { break }
            declared.size = OpenRTB2Decoder.size(display, log: &quiet)
            declared.ratio = ratio(display, log: &log)
            declared.apis = display.ints("api", log: &log) ?? []
            declared.displaySubtype = display.int("ctype", log: &log)
            if let mime = display.nonBlankString("mime", log: &log) { declared.mimes = [mime] }
        case .video, .audio:
            guard let stream = ad.object(format == .video ? "video" : "audio", log: &quiet) else { break }
            declared.mimes = strings("mime", of: stream, log: &log)
            declared.apis = stream.ints("api", log: &log) ?? []
            declared.streamSubtype = stream.int("ctype", log: &log)
            declared.duration = stream.int("dur", log: &log)
        }
        return declared
    }

    private static func strings(_ key: String, of reader: JSONObjectReader, log: inout IssueLog) -> [String] {
        (reader.strings(key, log: &log) ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func ratio(_ reader: JSONObjectReader, log: inout IssueLog) -> AdSize? {
        guard let width = reader.int("wratio", log: &log), let height = reader.int("hratio", log: &log), width > 0, height > 0 else { return nil }
        return AdSize(width: width, height: height)
    }
}
