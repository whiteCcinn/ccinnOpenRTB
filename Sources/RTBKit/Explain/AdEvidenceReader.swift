import Foundation

/// "How you can tell": what the pasted text says about the ad, where, and what was assumed where it says nothing. What is
/// true comes from the parsed facts; the text is only quoted.
struct AdEvidenceReader {
    struct Findings {
        var evidence: [AdEvidence] = []
        var assumptions: [String] = []

        mutating func add(_ other: Findings) {
            evidence += other.evidence
            assumptions += other.assumptions
        }
    }

    let facts: AdFacts
    private var documents: AdDocuments { facts.documents }
    private var candidate: AdCandidate { facts.candidate }

    func findings() -> Findings {
        var findings = format()
        findings.add(slot())
        findings.add(size())
        findings.add(markup())
        return findings
    }

    /// A member of the bid, as written, or as it was read when the text has changed since.
    private func quote(_ key: String, read value: String) -> AdQuote {
        documents.bid?.member(key)?.quote ?? AdQuote(path: AdDocuments.bidPath(candidate, kind: facts.input.kind) + "." + key, value: value)
    }

    // MARK: Format

    private func format() -> Findings {
        switch facts.input.kind {
        case .bidResponse(.v2): formatOfVersion2()
        case .bidResponse(.v3): formatOfVersion3()
        case .nativeMarkup, .vastMarkup, .vastURL, .htmlMarkup, .empty, .invalid:
            Findings(assumptions: ["Only markup was pasted, not a bid: there is no price and there are no auction notices."])
        }
    }

    private func formatOfVersion2() -> Findings {
        if let code = candidate.markupType, OpenRTB2Decoder.format(forMarkupType: code) == candidate.format {
            return Findings(evidence: [AdEvidence(.response, [quote("mtype", read: String(code))],
                                                  "The bidder says what the markup is: \(Self.word(candidate.format)) (1 banner, 2 video, 3 audio, 4 native).")])
        }
        let unsaid = candidate.markupType.map { "The bid's `mtype` (\($0)) is not of its list" } ?? "The bid has no `mtype`"
        if let impression = facts.impression, impression.id == candidate.impID, impression.formats == [candidate.format] {
            let member = documents.impression?.member(candidate.format.rawValue)
            return Findings(evidence: [AdEvidence(.request, [member?.quote ?? AdQuote(value: "imp." + candidate.format.rawValue)],
                                                  unsaid + "; the impression it answers offers only \(Self.word(candidate.format)).")])
        }
        let reason = switch candidate.markup {
        case .vast: "`adm` is VAST, so it is \(Self.word(candidate.format))"
        case .native: "`adm` is Native JSON, so it is native"
        case .html, .image, .none: facts.bid.markupWasFetched ? "and it has no `adm`, so it is taken as a banner" : "`adm` is HTML, so it is a banner"
        }
        return Findings(assumptions: [unsaid + (facts.bid.markupWasFetched ? " " : ": ") + reason + "."])
    }

    private func formatOfVersion3() -> Findings {
        let media = documents.media
        let places = [media?.member(at: "display", "adm"), media?.member(at: "display", "banner"), media?.member(at: "display", "native"),
                      media?.member(at: "display", "curl"), media?.member("video"), media?.member("audio")]
        guard let place = places.lazy.compactMap({ $0 }).first else { return Findings() }
        let meaning = switch candidate.format {
        case .banner: place.path.hasSuffix(".curl") ? "AdCOM `display`: a banner, whose markup is fetched from this address." : "AdCOM `display`: a banner."
        case .native: "AdCOM `display.native`: a native ad."
        case .video: "AdCOM `video`: a video ad."
        case .audio: "AdCOM `audio`: an audio ad."
        }
        return Findings(evidence: [AdEvidence(.response, [place.quote], meaning)])
    }

    static func word(_ format: AdFormat) -> String {
        switch format {
        case .banner: "a banner"
        case .video: "video"
        case .audio: "audio"
        case .native: "native"
        }
    }

    // MARK: Where it is shown

    private func slot() -> Findings {
        var findings = suggestion()
        let shown = facts.slot, suggested = facts.presentation.suggestedSlot
        if shown != suggested {
            // Why the suggestion was made is beside the point: it was not followed.
            findings.assumptions = []
            findings.evidence.append(AdEvidence(.simulator, value: "Placement: \(Self.name(shown))",
                                                "Chosen in the simulator's toolbar. The bid itself suggests: \(Self.name(suggested))."))
        }
        if let impression = facts.impression, let wanted = candidate.impID, impression.id != wanted {
            findings.assumptions.append("The request has no impression \"\(AdWording.quoted(wanted))\" (`impid`); its only impression was used.")
        }
        return findings
    }

    /// Why the placement the simulator suggests is that one, in the order it decides (`Placement.suggested`).
    private func suggestion() -> Findings {
        switch facts.presentation.suggestedSlot {
        case .ctv:
            Findings(evidence: [AdEvidence(.simulator, value: "Device: \(facts.presentation.device.name)",
                                           "A TV: ads play in a break of the programme, full screen, and a remote has no click.")])
        case .rewarded:
            requested(documents.rewarded, fallback: "imp.rwdd", "The impression is rewarded: the user gets something for watching.")
        case .interstitial:
            interstitialSuggestion()
        case .inFeed:
            inFeedSuggestion()
        case .banner:
            bannerSuggestion()
        }
    }

    private func requested(_ place: LocatedJSON?, fallback: String, _ meaning: String) -> Findings {
        Findings(evidence: [AdEvidence(.request, [place?.quote ?? AdQuote(value: fallback)], meaning)])
    }

    /// Why nothing says where the ad runs.
    private var silence: String {
        guard facts.input.hasRequest else {
            return AdMoney.isBlank(facts.input.requestText) ? "No bid request was pasted, so nothing says where the ad runs"
                : "The pasted bid request could not be read, so nothing says where the ad runs"
        }
        guard facts.impression != nil else { return "The request has no impression the bid answers (`impid`), so nothing says where the ad runs" }
        return "The request does not say where the ad runs (no `instl`, `rwdd`" + (candidate.format == .video ? ", `plcmt`)" : ")")
    }

    private func interstitialSuggestion() -> Findings {
        if facts.impression?.isInterstitial == true {
            return requested(documents.interstitial, fallback: "imp.instl", "The impression is an interstitial: the ad covers the screen.")
        }
        guard candidate.format == .banner else {
            if candidate.format == .video, facts.impression?.videoPlacement == .instream {
                var findings = requested(documents.videoPlacement, fallback: "imp.video.plcmt",
                                         "The request asks for an instream ad, one inside a video the user watches.")
                findings.assumptions.append("The simulator's phone has no video app, so an instream ad is shown full screen, between two moments of an app.")
                return findings
            }
            return Findings(assumptions: [silence + ": \(candidate.format == .audio ? "an audio" : "a video") ad is shown full screen."])
        }
        let size = candidate.size.map(AdWording.size) ?? "its size"
        return Findings(assumptions: [silence + ": \(size) is a full-screen size, so it is shown as an interstitial."])
    }

    private func inFeedSuggestion() -> Findings {
        guard candidate.format != .native else {
            return Findings(assumptions: [silence + ": a native ad is shown in a feed, where most run."])
        }
        if facts.impression?.videoPlacement == .inPage {
            return requested(documents.videoPlacement, fallback: "imp.video.plcmt", "The request plays the video in the page or feed, not full screen.")
        }
        let size = candidate.size.map(AdWording.size) ?? "its size"
        return Findings(assumptions: [silence + ": a video of \(size) is small enough for a page, so it is shown in the feed."])
    }

    private func bannerSuggestion() -> Findings {
        let reason = candidate.size.map { "\(AdWording.size($0)) is smaller than a screen, so it is shown as a banner." }
            ?? "an ad without a size is shown as a banner."
        return Findings(assumptions: [silence + ": " + reason])
    }

    static func name(_ slot: AdPresentation.Slot) -> String {
        switch slot {
        case .banner: "Inline banner"
        case .inFeed: "In-feed"
        case .interstitial: "Interstitial"
        case .rewarded: "Rewarded"
        case .ctv: "CTV instream"
        }
    }

    // MARK: Size

    private func size() -> Findings {
        guard !facts.media.isPlayed, candidate.format != .native else { return Findings() }
        guard let size = candidate.size else {
            return Findings(assumptions: ["Neither the bid nor the request has a size: the simulator uses its usual one for the placement."])
        }
        if let quotes = matching(documents.bidSize, size) {
            return Findings(evidence: [AdEvidence(.response, quotes, "The size of the ad, in points on a phone.")])
        }
        if let quotes = matching(documents.requestSize, size) {
            return Findings(evidence: [AdEvidence(.request, quotes, "The bid has no size: the request's is used.")])
        }
        return Findings()
    }

    private func matching(_ places: [LocatedJSON], _ size: AdSize) -> [AdQuote]? {
        guard places.count == 2, places[0].number == size.width, places[1].number == size.height else { return nil }
        return places.map(\.quote)
    }

    // MARK: Markup

    private func markup() -> Findings {
        switch facts.media {
        case let .html(traits): html(traits)
        case .image: Findings()
        case .native: native()
        case .video, .audio: vast()
        }
    }

    private func html(_ traits: HTMLCreativeTraits) -> Findings {
        var findings = Findings()
        if let script = traits.mraidScript {
            findings.evidence.append(AdEvidence(.markup, value: script, "The creative asks the app for the MRAID API: it is rich media."))
        } else if let call = traits.mraidCall {
            findings.evidence.append(AdEvidence(.markup, value: call, "The creative calls the MRAID API: it is rich media."))
            findings.assumptions.append("It never loads `mraid.js`, by which a creative says it is MRAID: an SDK may not give it the API. The simulator does.")
        }
        guard traits.isMRAID else { return findings }
        if let apis = documents.bidAPIs, Self.declaredMRAID(apis) != nil {
            findings.evidence.append(AdEvidence(.response, [apis.quote], "The API the markup needs: 3 is MRAID 1, 5 is MRAID 2, 6 is MRAID 3."))
        } else {
            findings.assumptions.append("Nothing says which MRAID version the creative was made for; the simulator offers 3.0.")
        }
        return findings
    }

    /// AdCOM 1.0 "API Frameworks": 3 MRAID-1, 5 MRAID-2, 6 MRAID-3. The highest the bid declares.
    static func declaredMRAID(_ apis: LocatedJSON) -> String? {
        let codes = apis.value.arrayValue.map { $0.compactMap(\.intValue) } ?? [apis.value.intValue].compactMap { $0 }
        return [6: "3", 5: "2", 3: "1"].sorted { $0.key > $1.key }.first { codes.contains($0.key) }?.value
    }

    /// The version the title names: the bid's, else the one the simulator offers.
    var mraidVersion: String { documents.bidAPIs.flatMap(Self.declaredMRAID) ?? "3" }

    private func native() -> Findings {
        guard let native = facts.bid.native else { return Findings() }
        var findings = Findings()
        var places = native.version.map { [AdQuote(path: "ver", value: $0)] } ?? []
        places.append(AdQuote(path: "assets", value: "[\(AdWording.count(native.assets.count, "asset"))]"))
        findings.evidence.append(AdEvidence(.markup, places, "Native markup: a list of parts, no finished picture."))
        let inferred = native.assets.count { $0.typeSource == .inferred || $0.typeSource == .unknown }
        if inferred > 0 {
            findings.assumptions.append("\(AdWording.count(inferred, "part")) of the ad has no type in the response or the request: what it is was guessed.")
        }
        return findings
    }

    private func vast() -> Findings {
        var findings = Findings()
        let version = facts.vastVersion
        let wrappers = facts.wrapperCount
        findings.evidence.append(AdEvidence(.markup, value: version.map { "<VAST version=\"\(AdWording.quoted($0, limit: 8))\">" } ?? "<VAST>",
                                            wrappers == 0 ? "VAST: the XML that tells a video player what to play and report."
                                                : "VAST: the XML that tells a video player what to play and report. The ad came through \(AdWording.count(wrappers, "wrapper"))."))
        if version == nil { findings.assumptions.append("The VAST has no version; it is read as the latest.") }
        if facts.isPod {
            let sequences = facts.vastAds.prefix(3).enumerated().compactMap { index, ad in
                ad.sequence.map { AdQuote(path: "Ad[\(index + 1)]@sequence", value: "\($0)") }
            }
            let quotes = sequences.isEmpty ? [AdQuote(path: "Ad", value: AdWording.count(facts.vastAds.count, "element"))] : sequences
            findings.evidence.append(AdEvidence(.markup, quotes, "\(facts.vastAds.count) ads played one after the other: a pod."))
        }
        findings.add(linear())
        if let companion = facts.presentation.endCard ?? facts.presentation.companionBeside {
            let use = facts.media == .audio ? "a picture for the sound ad." : facts.presentation.endCard == nil ? "shown beside the video." : "shown after the video, as its end card."
            let size = [("width", companion.width), ("height", companion.height)].compactMap { key, value in
                value.map { AdQuote(path: "Companion@" + key, value: String($0)) }
            }
            findings.evidence.append(AdEvidence(.markup, size.isEmpty ? [AdQuote(value: "<Companion>")] : size, "A companion: " + use))
        }
        if facts.vastAds.contains(where: { $0.verifications.contains(where: \.runsWithOpenMeasurement) }) {
            findings.evidence.append(AdEvidence(.markup, path: "JavaScriptResource@apiFramework", value: "omid",
                                                "A measurement vendor's script that checks, through Open Measurement, whether the ad was seen."))
        }
        return findings
    }

    /// The first ad's length and skip.
    private func linear() -> Findings {
        guard let linear = facts.vastAds.first?.inline.playedLinear, let ad = facts.presentation.ads.first else { return Findings() }
        var findings = Findings()
        var quotes: [AdQuote] = [], meanings: [String] = []
        if let duration = linear.duration {
            quotes.append(AdQuote(path: "Linear/Duration", value: VASTTimeFormat.format(.seconds(duration))))
            meanings.append("It plays for \(AdWording.seconds(duration)).")
            if let played = ad.duration, abs(played - duration) >= 0.5 {
                findings.assumptions.append("The VAST declares \(AdWording.seconds(duration)), but the media file lasts \(AdWording.seconds(played)): the player follows the file.")
            }
        }
        if let offset = linear.skipOffset {
            quotes.append(AdQuote(path: "Linear@skipoffset", value: VASTTimeFormat.format(offset)))
            meanings.append(skipMeaning(ad, allowed: "The user may skip it", refused: "A skip is allowed"))
        }
        if !quotes.isEmpty { findings.evidence.append(AdEvidence(.markup, quotes, meanings.joined(separator: " "))) }
        if linear.skipOffset == nil, facts.impression?.videoSkip != nil, let video = documents.requestVideo, let skip = video.member("skip") {
            let quotes = [skip] + [video.member("skipafter"), video.member("skipmin")].compactMap { $0 }
            findings.evidence.append(AdEvidence(.request, quotes.map(\.quote), "The VAST has no `skipoffset`. "
                                                    + skipMeaning(ad, allowed: "The request lets the user skip", refused: "The request allows a skip")))
        }
        return findings
    }

    /// What became of a skip that is allowed.
    private func skipMeaning(_ ad: AdPresentation.PlayerAd, allowed: String, refused: String) -> String {
        if let after = ad.skipAfter { return allowed + (after > 0 ? " after \(AdWording.seconds(after))." : " at once.") }
        return refused + (facts.slot == .rewarded ? ", but a rewarded ad is watched to its end: no Skip is shown." : ", but not in a video this short: no Skip is shown.")
    }
}
