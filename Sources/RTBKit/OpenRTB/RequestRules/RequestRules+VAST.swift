import Foundation

/// The resolved VAST of a video or audio bid (or of a Native video asset) against the impression. Paths are VAST paths, as
/// the resolver's issues have (`hop 1 › VAST/Ad[1]/…` in a document that was fetched).
extension RequestRules {
    /// No ad pod is checked further than this.
    private static let maximumAds = 20
    private static let maximumIssues = 60

    /// What the VAST of `candidate` breaks; nothing without a request, and nothing the bid's own members already say.
    public static func vastIssues(_ vast: ResolvedVAST, candidate: AdCandidate, request: BidRequestSummary?) -> [ValidationIssue] {
        guard let request, let impression = candidate.impID.flatMap({ id in request.impressions.first { $0.id == id } }) else { return [] }
        let terms = impression.terms.stream(for: candidate.format) ?? StreamTerms()
        var check = VASTCheck(terms: terms, declared: candidate.declared, securePath: securePath(impression))
        check.run(vast, maximumAds: maximumAds)
        return Array(check.issues.prefix(maximumIssues))
    }

    /// What the VAST of a Native video asset breaks: `source` tells which asset it is.
    public static func nativeVideoIssues(_ vast: ResolvedVAST, source: VASTSource, native: NativeAd?, candidate: AdCandidate,
                                         request: BidRequestSummary?) -> [ValidationIssue] {
        guard let request, let impression = candidate.impID.flatMap({ id in request.impressions.first { $0.id == id } }) else { return [] }
        let asset = native?.assets.first { $0.vastSource == source }
        let terms = asset.flatMap { impression.nativeHints?.terms.videos[$0.id] } ?? StreamTerms()
        var check = VASTCheck(terms: terms, declared: BidDeclaration(), securePath: securePath(impression))
        check.run(vast, maximumAds: maximumAds)
        return Array(check.issues.prefix(maximumIssues))
    }

    private static func securePath(_ impression: BidRequestSummary.Impression) -> String? {
        impression.secure ? impression.terms.securePath : nil
    }
}

private struct VASTCheck {
    let terms: StreamTerms
    let declared: BidDeclaration
    /// The path of the impression's `secure`, when it is 1.
    let securePath: String?
    var issues: [ValidationIssue] = []

    mutating func run(_ vast: ResolvedVAST, maximumAds: Int) {
        for (hop, document) in vast.chain.enumerated().prefix(maximumAds) {
            guard let content = document.document else { continue }
            checkProtocol(content, hop: hop)
            if securePath != nil { checkSecureDocument(content, hop: hop) }
        }
        for (index, ad) in vast.ads.prefix(maximumAds).enumerated() {
            checkAd(ad, at: Self.path(of: ad, index: index))
        }
        checkPod(vast.ads)
    }

    // MARK: Documents

    /// `protocols` of OpenRTB 2.x, AdCOM `ctype`: a document's version, in line or a wrapper. An exchange sees the bid's own
    /// document; one fetched later is noted.
    private mutating func checkProtocol(_ document: VASTDocument, hop: Int) {
        guard let accepted = terms.protocols, let version = document.version.flatMap(SpecVersion.init) else { return }
        var kinds: Set<Int> = []
        for ad in document.ads {
            let isWrapper = if case .wrapper = ad.body { true } else { false }
            if let code = AdCOMNames.streamSubtype(vastVersion: version, isWrapper: isWrapper) { kinds.insert(code) }
        }
        let others = kinds.subtracting(accepted.value).sorted()
        guard !others.isEmpty else { return }
        // Said at the bid's `protocol`.
        if hop == 0, others == [declared.streamSubtype].compactMap({ $0 }) { return }
        add(hop == 0 ? .warning : .info, .vastProtocol,
            "The document is \(RequestRules.list(others, named: AdCOMNames.streamSubtype)); the impression accepts "
                + "\(RequestRules.list(accepted.value, named: AdCOMNames.streamSubtype)) \(RequestRules.source(accepted.path)).",
            at: Self.path(hop: hop, "VAST@version"))
    }

    /// `imp.secure` 1 (OpenRTB 2.6 §3.2.4): wrapper tags, media files and trackers by plain HTTP, once each per ad.
    private mutating func checkSecureDocument(_ document: VASTDocument, hop: Int) {
        for (index, ad) in document.ads.prefix(20).enumerated() {
            let path = Self.path(hop: hop, "VAST/Ad[\(index + 1)]")
            switch ad.body {
            case let .wrapper(wrapper):
                if URLRules.isHTTP(wrapper.adTagURI) {
                    addInsecure(.insecureAsset, "the wrapper's tag is", at: path + "/Wrapper/VASTAdTagURI")
                }
                checkTrackers(wrapper.impressions, creatives: wrapper.creatives, at: path + "/Wrapper/Impression")
            case let .inline(inline):
                for (position, creative) in inline.creatives.prefix(20).enumerated() {
                    guard let media = creative.linear?.mediaFiles, media.contains(where: { URLRules.isHTTP($0.url) }) else { continue }
                    addInsecure(.insecureAsset, "a media file is", at: path + "/InLine/Creatives/Creative[\(position + 1)]/Linear/MediaFiles")
                }
                checkTrackers(inline.impressions, creatives: inline.creatives, at: path + "/InLine/Impression")
            }
        }
    }

    private mutating func checkTrackers(_ impressions: [String], creatives: [VASTCreative], at path: String) {
        let isInsecure = impressions.contains(where: URLRules.isHTTP) || creatives.contains { creative in
            creative.linear.map { $0.trackingEvents.contains { URLRules.isHTTP($0.url) } || $0.clickTrackings.contains(where: URLRules.isHTTP) } ?? false
        }
        if isInsecure { addInsecure(.insecureTracker, "a tracker is", at: path) }
    }

    private mutating func addInsecure(_ rule: RequestRule, _ what: String, at path: String) {
        add(.warning, rule, "The impression requires HTTPS \(RequestRules.source(securePath ?? "")), and \(what) plain HTTP.", at: path)
    }

    // MARK: Ads

    /// Where the ad's InLine is.
    private static func path(of ad: ResolvedVASTAd, index: Int) -> String {
        guard let origin = ad.origin.last else { return "VAST/Ad[\(index + 1)]/InLine" }
        return Self.path(hop: origin.hop, "VAST/Ad[\(origin.ad + 1)]/InLine")
    }

    private mutating func checkAd(_ ad: ResolvedVASTAd, at path: String) {
        let creatives = ad.inline.creatives
        checkLinearity(creatives, at: path + "/Creatives")
        if let index = creatives.firstIndex(where: { $0.linear != nil }), let linear = creatives[index].linear {
            let place = path + "/Creatives/Creative[\(index + 1)]/Linear"
            checkDuration(linear, at: place + "/Duration")
            checkSkip(linear, at: place + "@skipoffset")
            checkMedia(linear.mediaFiles, at: place + "/MediaFiles")
        }
        checkCompanions(creatives, at: path + "/Creatives")
        if let supported = terms.apis, !supported.value.contains(7), ad.verifications.contains(where: \.runsWithOpenMeasurement) {
            add(.info, .vastOMID, "The ad has an Open Measurement script; the impression's APIs are \(RequestRules.list(supported.value, named: AdCOMNames.api)), no OMID "
                + "\(RequestRules.source(supported.path)): it does not run.", at: path + "/AdVerifications")
        }
    }

    /// OpenRTB 2.6 §3.2.7 `linearity`: 1 linear, 2 non-linear.
    private mutating func checkLinearity(_ creatives: [VASTCreative], at path: String) {
        guard let wanted = terms.linearity else { return }
        let hasLinear = creatives.contains { $0.linear != nil }
        let hasNonLinear = creatives.contains(where: \.hasNonLinear)
        if wanted.value == 1, !hasLinear, hasNonLinear {
            add(.warning, .vastLinearity, "The ad is non-linear only; the impression takes linear ads \(RequestRules.source(wanted.path)).", at: path)
        } else if wanted.value == 2, hasLinear, !hasNonLinear {
            add(.warning, .vastLinearity, "The ad is linear; the impression takes non-linear ads \(RequestRules.source(wanted.path)).", at: path)
        }
    }

    /// OpenRTB durations are whole seconds, so the VAST's is rounded.
    private mutating func checkDuration(_ linear: VASTLinear, at path: String) {
        guard let exact = linear.duration, exact.isFinite, exact >= 0, exact < 1e6 else { return }
        let seconds = Int(exact.rounded())
        if let declared = declared.duration, declared != seconds {
            add(.info, .vastDurationMismatch, "The VAST lasts \(RequestRules.number(exact)) s; the bid says \(declared) s (`dur`).", at: path)
        }
        // Said at the bid's `dur`.
        guard declared.duration != seconds, let breach = terms.breach(ofDuration: seconds) else { return }
        add(.warning, .vastDuration, "The ad lasts \(RequestRules.number(exact)) s; \(breach).", at: path)
    }

    /// OpenRTB 2.6 §3.2.7 `skip`: "If a bidder sends markup/creative that is itself skippable, the Bid object should include
    /// the attr array with an element of 16 indicating skippable video" — so a blocked 16 blocks it. With `skip` 0 alone
    /// the player offers no skipping.
    private mutating func checkSkip(_ linear: VASTLinear, at path: String) {
        guard linear.skipOffset != nil else { return }
        if let blocked = terms.blockedAttributes, blocked.value.contains(16) {
            guard !declared.attributes.contains(16) else { return } // said at the bid's `attr`
            add(.warning, .vastSkip, "The ad can be skipped (`skipoffset`); attribute 16 (skip button) is blocked \(RequestRules.source(blocked.path)).", at: path)
        } else if let skip = terms.skip, !skip.value {
            add(.info, .vastSkip, "The ad can be skipped (`skipoffset`); the player does not let the user skip \(RequestRules.source(skip.path)).", at: path)
        }
    }

    // MARK: Media

    /// One media file that meets a rule is enough for it; one that does not say may meet it.
    private mutating func checkMedia(_ files: [VASTMediaFile], at path: String) {
        guard !files.isEmpty else { return }
        checkVPAID(files, at: path)
        checkMIME(files, at: path)
        checkBitrate(files, at: path)
        checkDelivery(files, at: path)
        checkShape(files, at: path)
    }

    private mutating func checkVPAID(_ files: [VASTMediaFile], at path: String) {
        guard let supported = terms.apis, !supported.value.contains(1), !supported.value.contains(2),
              files.allSatisfy({ VASTMediaKind($0) == .vpaid }) else { return }
        add(.warning, .vastVPAID, "Every media file is VPAID; the impression's APIs are \(RequestRules.list(supported.value, named: AdCOMNames.api)), no VPAID "
            + "\(RequestRules.source(supported.path)).", at: path)
    }

    private mutating func checkMIME(_ files: [VASTMediaFile], at path: String) {
        guard let accepted = terms.mimes else { return }
        let types = files.compactMap { $0.type.map(RequestRules.mimeType) }
        guard types.count == files.count, Set(types).isDisjoint(with: accepted.value.map(RequestRules.mimeType)) else { return }
        add(.warning, .vastMIME, "The media files are \(RequestRules.list(Self.distinct(types))); the impression accepts \(RequestRules.list(accepted.value)) "
            + "\(RequestRules.source(accepted.path)).", at: path)
    }

    private mutating func checkBitrate(_ files: [VASTMediaFile], at path: String) {
        guard let bound = terms.minimumBitrate ?? terms.maximumBitrate else { return }
        let minimum = terms.minimumBitrate?.value ?? 0
        let maximum = terms.maximumBitrate?.value ?? .max
        let ranges = files.map { file -> ClosedRange<Int>? in
            if let bitrate = file.bitrate, bitrate > 0 { return bitrate...bitrate }
            guard let low = file.minBitrate, let high = file.maxBitrate, low > 0, high >= low else { return nil }
            return low...high
        }
        let known = ranges.compactMap { $0 }
        guard known.count == files.count, !known.contains(where: { $0.upperBound >= minimum && $0.lowerBound <= maximum }) else { return }
        let offered = known.map { $0.lowerBound == $0.upperBound ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" }
        let limits = [terms.minimumBitrate.map { "from \($0.value)" }, terms.maximumBitrate.map { "up to \($0.value)" }].compactMap { $0 }.joined(separator: " ")
        add(.warning, .vastBitrate, "The media files have \(RequestRules.list(offered)) kbps; the impression takes \(limits) kbps \(RequestRules.source(bound.path)).",
            at: path)
    }

    /// A progressive file plays as it loads (2) or once downloaded (3).
    private mutating func checkDelivery(_ files: [VASTMediaFile], at path: String) {
        guard let accepted = terms.delivery else { return }
        let deliveries = files.compactMap { $0.delivery?.lowercased() }
        let isMet = deliveries.count < files.count || deliveries.contains { delivery in
            switch delivery {
            case "streaming": accepted.value.contains(1)
            case "progressive": accepted.value.contains(2) || accepted.value.contains(3)
            default: true
            }
        }
        guard !isMet else { return }
        add(.warning, .vastDelivery, "The media files are \(RequestRules.list(Self.distinct(deliveries))); the impression accepts "
            + "\(RequestRules.list(accepted.value, named: AdCOMNames.delivery)) \(RequestRules.source(accepted.path)).", at: path)
    }

    /// `boxingallowed` 0: no bars, so a file of the player's shape is needed. Otherwise only an ad that lies across an
    /// upright player, or the reverse, is noted.
    private mutating func checkShape(_ files: [VASTMediaFile], at path: String) {
        guard let player = terms.size else { return }
        let shapes = files.compactMap { file -> Double? in
            guard let width = file.width, let height = file.height, width > 0, height > 0 else { return nil }
            return Double(width) / Double(height)
        }
        guard shapes.count == files.count else { return }
        let wanted = Double(player.value.width) / Double(player.value.height)
        let sizes = Self.distinct(files.map { "\($0.width ?? 0)×\($0.height ?? 0)" })
        let name = "\(player.value.width)×\(player.value.height)"
        if let boxing = terms.boxingAllowed, !boxing.value {
            guard !shapes.contains(where: { abs($0 / wanted - 1) < 0.03 }) else { return }
            add(.warning, .vastShape, "The media files are \(RequestRules.list(sizes)), not of the \(name) player's shape, and it allows no letterboxing "
                + "\(RequestRules.source(boxing.path)).", at: path)
        } else if !shapes.contains(where: { $0 == 1 || wanted == 1 || ($0 > 1) == (wanted > 1) }) {
            add(.info, .vastShape, "The media files are \(RequestRules.list(sizes)); the player is \(name) \(RequestRules.source(player.path)): it shows them between bars.",
                at: path)
        }
    }

    private mutating func checkCompanions(_ creatives: [VASTCreative], at path: String) {
        guard let accepted = terms.companionTypes else { return }
        let types = creatives.flatMap(\.companions).flatMap(\.resources).map { resource in
            switch resource {
            case .staticResource: 1
            case .html: 2
            case .iframe: 3
            }
        }
        guard !types.isEmpty, Set(types).isDisjoint(with: accepted.value) else { return }
        add(.info, .vastCompanion, "The companions are \(RequestRules.list(Set(types).sorted(), named: AdCOMNames.companion)); the impression accepts "
            + "\(RequestRules.list(accepted.value, named: AdCOMNames.companion)) \(RequestRules.source(accepted.path)): they are not shown.", at: path)
    }

    // MARK: Pod

    private mutating func checkPod(_ ads: [ResolvedVASTAd]) {
        guard ads.count > 1 else { return }
        if let maximum = terms.maximumSequence, ads.count > maximum.value {
            add(.warning, .vastPodLength, "The VAST has \(ads.count) ads; the pod takes \(maximum.value) at most \(RequestRules.source(maximum.path)).", at: "VAST")
        }
        guard let pod = terms.podDuration else { return }
        let total = ads.reduce(0.0) { sum, ad in
            let duration = ad.inline.creatives.first { $0.linear != nil }?.linear?.duration ?? 0
            return sum + (duration.isFinite ? max(0, duration) : 0)
        }
        if total.rounded() > Double(pod.value) {
            add(.warning, .vastPodDuration, "The \(ads.count) ads last \(RequestRules.number(total)) s together; the pod lasts \(pod.value) s "
                + "\(RequestRules.source(pod.path)).", at: "VAST")
        }
    }

    // MARK: Helpers

    /// As the resolver writes it: a path inside a fetched document names the hop.
    private static func path(hop: Int, _ path: String) -> String {
        hop == 0 ? path : "hop \(hop) › " + path
    }

    private mutating func add(_ severity: ValidationIssue.Severity, _ rule: RequestRule, _ message: String, at path: String) {
        issues.append(ValidationIssue(severity, code: rule.rawValue, message: message, path: path))
    }

    private static func distinct(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }
}
