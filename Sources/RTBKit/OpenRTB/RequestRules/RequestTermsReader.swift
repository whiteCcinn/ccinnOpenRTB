import Foundation

/// Reads the members of a bid request that a bid can break (`RequestTerms`, `ImpressionTerms`). Members other readers read
/// too are read without reporting their type again. An empty list says nothing.
enum RequestTermsReader {
    // MARK: OpenRTB 2.x

    static func request(_ request: JSONObjectReader, log: inout IssueLog) -> RequestTerms {
        var quiet = IssueLog()
        var terms = RequestTerms()
        terms.blockedCategories = request.stringsTerm("bcat", log: &quiet)
        terms.allowedCategories = request.stringsTerm("acat", log: &log)
        terms.categoryTaxonomy = request.int("cattax", log: &log)
        terms.blockedAdvertisers = request.stringsTerm("badv", log: &log)
        terms.blockedApps = request.stringsTerm("bapp", log: &log)
        terms.allowedSeats = request.stringsTerm("wseat", log: &log)
        terms.blockedSeats = request.stringsTerm("bseat", log: &log)
        terms.allowedLanguages = request.stringsTerm("wlang", log: &log)
        terms.allowedLanguageTags = request.stringsTerm("wlangb", log: &log)
        terms.dsa = dsa(request.object("regs", log: &quiet))
        return terms
    }

    static func impression(_ imp: JSONObjectReader, log: inout IssueLog) -> ImpressionTerms {
        var quiet = IssueLog()
        var terms = ImpressionTerms(path: imp.pointer.requestPath)
        terms.ext = imp.raw("ext")
        terms.securePath = imp.pointer.appending("secure").requestPath
        terms.floorCurrency = currency(imp, "bidfloorcur", log: &log)
        terms.floor = floor(imp, cpm: "bidfloor", currency: terms.floorCurrency, log: &log)
        if let pmp = imp.object("pmp", log: &log) {
            terms.isPrivateAuction = pmp.flagTerm("private_auction", log: &log)
            terms.deals = deals(pmp, key: "deals", floorKeys: ("bidfloor", "bidfloorcur"), log: &log)
        }
        if let banner = imp.object("banner", log: &quiet) {
            terms.banner = display(banner, formats: "format", keys: .version2, log: &log)
        }
        if let video = imp.object("video", log: &quiet) { terms.video = stream(video, keys: .version2, log: &log) }
        if let audio = imp.object("audio", log: &log) { terms.audio = stream(audio, keys: .version2, log: &log) }
        if let native = imp.object("native", log: &quiet) {
            terms.nativeBlockedAttributes = native.intsTerm("battr", log: &log)
            terms.nativeAPIs = native.intsTerm("api", log: &log)
        }
        return terms
    }

    // MARK: OpenRTB 3.0

    /// `request.wseat` is a flag: `seat` lists the seats allowed (1, the default) or blocked (0).
    static func request3(_ request: JSONObjectReader, log: inout IssueLog) -> RequestTerms {
        var quiet = IssueLog()
        var terms = RequestTerms()
        let seats = request.stringsTerm("seat", log: &log)
        if request.flag("wseat", log: &log) ?? true { terms.allowedSeats = seats } else { terms.blockedSeats = seats }
        let context = request.object("context", log: &quiet)
        if let restrictions = context?.object("restrictions", log: &quiet) {
            terms.blockedCategories = restrictions.stringsTerm("bcat", log: &quiet)
            terms.categoryTaxonomy = restrictions.int("cattax", log: &log)
            terms.blockedAdvertisers = restrictions.stringsTerm("badv", log: &log)
            terms.blockedApps = restrictions.stringsTerm("bapp", log: &log)
            terms.blockedAttributes = restrictions.intsTerm("battr", log: &log)
        }
        terms.dsa = dsa(context?.object("regs", log: &quiet))
        return terms
    }

    static func item(_ item: JSONObjectReader, log: inout IssueLog) -> ImpressionTerms {
        var quiet = IssueLog()
        var terms = ImpressionTerms(path: item.pointer.requestPath)
        terms.ext = item.raw("ext")
        terms.floorCurrency = currency(item, "flrcur", log: &log)
        terms.floor = floor(item, cpm: "flr", currency: terms.floorCurrency, log: &log)
        terms.isPrivateAuction = item.flagTerm("private", log: &log)
        terms.deals = deals(item, key: "deal", floorKeys: ("flr", "flrcur"), log: &log)
        let placement = item.object("spec", log: &quiet)?.object("placement", log: &quiet)
        terms.securePath = placement?.pointer.appending("secure").requestPath ?? ""
        if let display = placement?.object("display", log: &quiet) {
            if display.has("nativefmt") {
                terms.nativeAPIs = display.intsTerm("api", log: &log)
            } else {
                terms.banner = Self.display(display, formats: "displayfmt", keys: .adcom, log: &log)
            }
        }
        if let video = placement?.object("video", log: &quiet) { terms.video = stream(video, keys: .adcom, log: &log) }
        if let audio = placement?.object("audio", log: &quiet) { terms.audio = stream(audio, keys: .adcom, log: &log) }
        return terms
    }

    // MARK: Floors and deals

    /// A floor of 0, the default, is none.
    private static func floor(_ reader: JSONObjectReader, cpm: String, currency: String, log: inout IssueLog) -> RequestTerm<RequestFloor>? {
        guard let value = reader.double(cpm, log: &log), value > 0 else { return nil }
        return RequestTerm(RequestFloor(cpm: value, currency: currency), at: reader.pointer.appending(cpm).requestPath)
    }

    private static func currency(_ reader: JSONObjectReader, _ key: String, log: inout IssueLog) -> String {
        (reader.nonBlankString(key, log: &log) ?? "USD").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func deals(_ reader: JSONObjectReader, key: String, floorKeys: (cpm: String, currency: String),
                              log: inout IssueLog) -> RequestTerm<[DealTerms]>? {
        guard let objects = reader.objects(key, log: &log), !objects.isEmpty else { return nil }
        var deals: [DealTerms] = []
        for (_, object) in objects {
            guard let id = object.nonBlankString("id", log: &log) else { continue }
            var deal = DealTerms(id: id.trimmingCharacters(in: .whitespacesAndNewlines))
            deal.floor = floor(object, cpm: floorKeys.cpm, currency: currency(object, floorKeys.currency, log: &log), log: &log)
            deal.allowedSeats = object.stringsTerm("wseat", log: &log)
            deal.allowedAdvertisers = object.stringsTerm("wadomain", log: &log)
            deals.append(deal)
        }
        return RequestTerm(deals, at: reader.pointer.appending(key).requestPath)
    }

    // MARK: Display

    private enum Keys {
        case version2, adcom
    }

    private static func display(_ reader: JSONObjectReader, formats: String, keys: Keys, log: inout IssueLog) -> BannerTerms {
        var terms = BannerTerms()
        terms.sizes = sizes(reader, formats: formats, log: &log)
        terms.apis = reader.intsTerm("api", log: &log)
        switch keys {
        case .version2:
            terms.blockedAttributes = reader.intsTerm("battr", log: &log)
            terms.mimes = reader.stringsTerm("mimes", log: &log)
            terms.expandDirections = reader.intsTerm("expdir", log: &log)
        case .adcom:
            terms.mimes = reader.stringsTerm("mime", log: &log)
            terms.subtypes = reader.intsTerm("ctype", log: &log)
        }
        return terms
    }

    /// AdCOM sizes in another `unit` than DIPS (1, the default) are not compared.
    private static func sizes(_ reader: JSONObjectReader, formats key: String, log: inout IssueLog) -> RequestTerm<BannerSizes>? {
        var quiet = IssueLog()
        guard reader.int("unit", log: &quiet) ?? 1 == 1 else { return nil }
        var sizes = BannerSizes()
        let formats = reader.objects(key, log: &quiet) ?? []
        for (_, format) in formats {
            add(format, to: &sizes, log: &log)
        }
        var ownLog = IssueLog()
        add(reader, to: &sizes, log: &ownLog)
        let range = BannerSizes.Range(minimumWidth: reader.int("wmin", log: &log), minimumHeight: reader.int("hmin", log: &log),
                                      maximumWidth: reader.int("wmax", log: &log), maximumHeight: reader.int("hmax", log: &log))
        if range != BannerSizes.Range() { sizes.range = range }
        guard !sizes.exact.isEmpty || !sizes.ratios.isEmpty || sizes.range != nil || sizes.acceptsAny else { return nil }
        let path = formats.isEmpty ? reader.pointer.appending("w") : reader.pointer.appending(key)
        return RequestTerm(sizes, at: path.requestPath)
    }

    private static func add(_ format: JSONObjectReader, to sizes: inout BannerSizes, log: inout IssueLog) {
        var quiet = IssueLog()
        let width = format.int("w", log: &quiet)
        let height = format.int("h", log: &quiet)
        if let width, let height {
            if width > 0, height > 0 {
                sizes.exact.append(AdSize(width: width, height: height))
            } else if width == 0, height == 0 {
                sizes.acceptsAny = true
            }
        }
        if let ratioWidth = format.int("wratio", log: &log), let ratioHeight = format.int("hratio", log: &log), ratioWidth > 0, ratioHeight > 0 {
            sizes.ratios.append(.init(width: ratioWidth, height: ratioHeight, minimumWidth: max(0, format.int("wmin", log: &log) ?? 0)))
        }
    }

    // MARK: Video and audio

    private static func stream(_ reader: JSONObjectReader, keys: Keys, log: inout IssueLog) -> StreamTerms {
        var quiet = IssueLog()
        var terms = StreamTerms()
        terms.apis = reader.intsTerm("api", log: &log)
        terms.delivery = reader.intsTerm("delivery", log: &log)
        terms.skip = reader.flagTerm("skip", log: &quiet)
        terms.maximumSequence = reader.positiveTerm("maxseq", log: &log)
        if let width = reader.int("w", log: &quiet), let height = reader.int("h", log: &quiet), width > 0, height > 0 {
            terms.size = RequestTerm(AdSize(width: width, height: height), at: reader.pointer.appending("w").requestPath)
        }
        switch keys {
        case .version2:
            terms.mimes = reader.stringsTerm("mimes", log: &log)
            terms.protocols = reader.intsTerm("protocols", log: &log)
            terms.blockedAttributes = reader.intsTerm("battr", log: &log)
            terms.minimumDuration = reader.positiveTerm("minduration", log: &log)
            terms.maximumDuration = reader.positiveTerm("maxduration", log: &log)
            terms.maximumExtension = reader.int("maxextended", log: &log)
            terms.requiredDurations = reader.intsTerm("rqddurs", log: &log)
            terms.linearity = reader.positiveTerm("linearity", log: &log)
            terms.minimumBitrate = reader.positiveTerm("minbitrate", log: &log)
            terms.maximumBitrate = reader.positiveTerm("maxbitrate", log: &log)
            terms.companionTypes = reader.intsTerm("companiontype", log: &log)
            terms.boxingAllowed = reader.flagTerm("boxingallowed", log: &log)
            terms.podDuration = reader.positiveTerm("poddur", log: &log)
            terms.slotInPod = reader.int("slotinpod", log: &log).map { RequestTerm($0, at: reader.pointer.appending("slotinpod").requestPath) }
            terms.minimumCPMPerSecond = reader.double("mincpmpersec", log: &log).flatMap {
                $0 > 0 ? RequestTerm($0, at: reader.pointer.appending("mincpmpersec").requestPath) : nil
            }
        case .adcom:
            terms.mimes = reader.stringsTerm("mime", log: &log)
            terms.protocols = reader.intsTerm("ctype", log: &log)
            terms.minimumDuration = reader.positiveTerm("mindur", log: &log)
            terms.maximumDuration = reader.positiveTerm("maxdur", log: &log)
            terms.maximumExtension = reader.int("maxext", log: &log)
            terms.linearity = reader.positiveTerm("linear", log: &log)
            terms.minimumBitrate = reader.positiveTerm("minbitr", log: &log)
            terms.maximumBitrate = reader.positiveTerm("maxbitr", log: &log)
            terms.companionTypes = reader.intsTerm("comptype", log: &log)
            terms.boxingAllowed = reader.flagTerm("boxing", log: &log)
        }
        return terms
    }

    // MARK: Native

    /// `body` is the Native request object, or an AdCOM `nativefmt`.
    static func native(_ body: JSONObjectReader, assets: [JSONObjectReader], log: inout IssueLog) -> NativeTerms {
        var quiet = IssueLog()
        var terms = NativeTerms()
        for asset in assets {
            guard let id = asset.int("id", log: &quiet) else { continue }
            if let image = asset.object("img", log: &quiet) ?? asset.object("image", log: &quiet) {
                let size = NativeTerms.ImageSize(width: image.positive("w", log: &quiet), height: image.positive("h", log: &quiet),
                                                 minimumWidth: image.positive("wmin", log: &quiet), minimumHeight: image.positive("hmin", log: &quiet))
                if size != NativeTerms.ImageSize() { terms.images[id] = RequestTerm(size, at: image.pointer.requestPath) }
            } else if let video = asset.object("video", log: &quiet) {
                terms.videos[id] = stream(video, keys: video.has("ctype") || video.has("mime") ? .adcom : .version2, log: &log)
            }
        }
        if let trackers = body.objects("eventtrackers", log: &log), !trackers.isEmpty {
            var methods: [Int: Set<Int>] = [:]
            for (_, tracker) in trackers {
                guard let event = tracker.int("event", log: &log) else { continue }
                methods[event, default: []].formUnion(tracker.ints("methods", log: &log) ?? [])
            }
            terms.eventTrackers = RequestTerm(methods, at: body.pointer.appending("eventtrackers").requestPath)
        }
        terms.privacy = body.flagTerm("privacy", log: &log)
        terms.assetsURLSupport = body.flagTerm("aurlsupport", log: &log)
        terms.dcoURLSupport = body.flagTerm("durlsupport", log: &log)
        return terms
    }

    // MARK: DSA

    /// An extension: read for what it holds, never validated.
    private static func dsa(_ regs: JSONObjectReader?) -> RequestDSA? {
        guard let regs else { return nil }
        let places: [(JSONValue?, JSONPointer)] = [
            (regs.raw("ext")?["dsa"], regs.pointer.appending("ext").appending("dsa")), (regs.raw("dsa"), regs.pointer.appending("dsa")),
        ]
        for (value, pointer) in places {
            guard case let .object(members)? = value else { continue }
            return RequestDSA(path: pointer.requestPath, required: DSAReader.int(members["dsarequired"]),
                              publisherRender: DSAReader.int(members["pubrender"]), dataToPublisher: DSAReader.int(members["datatopub"]),
                              transparency: DSAReader.transparency(members["transparency"]))
        }
        return nil
    }
}

/// The parts the request's and the bid's DSA objects share.
enum DSAReader {
    /// More parties than anyone shows.
    private static let maximumParties = 50

    static func int(_ value: JSONValue?) -> Int? {
        switch value {
        case .int, .double: value?.intValue.flatMap { Int(exactly: $0) }
        default: nil
        }
    }

    static func transparency(_ value: JSONValue?) -> [DSATransparency] {
        (value?.arrayValue ?? []).prefix(maximumParties).compactMap { party in
            guard let domain = party["domain"]?.stringValue, !domain.isEmpty else { return nil }
            // `dsaparams`; `params` in the extension's first drafts.
            let parameters = (party["dsaparams"] ?? party["params"])?.arrayValue ?? []
            return DSATransparency(domain: domain, parameters: parameters.prefix(maximumParties).compactMap(int))
        }
    }

    static func bid(_ ext: JSONValue?) -> BidDSA? {
        guard case let .object(members)? = ext?["dsa"] else { return nil }
        func text(_ key: String) -> String? {
            guard let text = members[key]?.stringValue, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return text
        }
        return BidDSA(behalf: text("behalf"), paid: text("paid"), adRender: int(members["adrender"]), transparency: transparency(members["transparency"]))
    }
}

extension JSONPointer {
    /// A request path as findings name it: without the `request:` that marks it apart from the response's.
    var requestPath: String {
        let prefix = BidRequestReader.rootPointer.description
        return description.hasPrefix(prefix) ? String(description.dropFirst(prefix.count)) : description
    }
}

private extension JSONObjectReader {
    func stringsTerm(_ key: String, log: inout IssueLog) -> RequestTerm<[String]>? {
        let values = (strings(key, log: &log) ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return values.isEmpty ? nil : RequestTerm(values, at: pointer.appending(key).requestPath)
    }

    func intsTerm(_ key: String, log: inout IssueLog) -> RequestTerm<[Int]>? {
        let values = ints(key, log: &log) ?? []
        return values.isEmpty ? nil : RequestTerm(values, at: pointer.appending(key).requestPath)
    }

    func flagTerm(_ key: String, log: inout IssueLog) -> RequestTerm<Bool>? {
        flag(key, log: &log).map { RequestTerm($0, at: pointer.appending(key).requestPath) }
    }

    func positive(_ key: String, log: inout IssueLog) -> Int? {
        int(key, log: &log).flatMap { $0 > 0 ? $0 : nil }
    }

    /// 0 and less: not given.
    func positiveTerm(_ key: String, log: inout IssueLog) -> RequestTerm<Int>? {
        positive(key, log: &log).map { RequestTerm($0, at: pointer.appending(key).requestPath) }
    }
}
