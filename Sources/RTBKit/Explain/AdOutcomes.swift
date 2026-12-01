import Foundation

/// Explains why there is no ad on the device, the same way as an ad: nothing rendered, no bid, a lost bid, markup that
/// comes with the win notice, a bid that cannot be shown.
enum AdOutcomes {
    // MARK: Nothing

    static func nothing(_ input: AdExplanationInput, hasBid: Bool) -> AdExplanation {
        let missing: [String] = switch input.kind {
        case .empty: ["A bid response (or Native, VAST or HTML markup) in the Response tab: paste one, or pick a sample.", "Then Render (⌘R)."]
        case let .invalid(reason): ["Text the simulator can read: \(AdWording.quoted(reason, limit: 160))"]
        default: [hasBid ? "Render (⌘R) shows the selected bid." : "The response has no bid: Render (⌘R) says why."]
        }
        return AdExplanation(kind: .nothing, title: "No ad yet", summary: "Nothing has been rendered. What the ad is, and why, will be told here.", missing: missing)
    }

    // MARK: No bid

    static func noBid(_ reason: Int?, input: AdExplanationInput) -> AdExplanation {
        let response = AdDocuments(input, bid: nil).response
        var evidence: [AdEvidence] = []
        var assumptions: [String] = []
        if let reason {
            evidence.append(AdEvidence(.response, [response?.member("nbr")?.quote ?? AdQuote(path: "nbr", value: String(reason))],
                                       "The bidder's reason: \(OpenRTBCodes.noBidReasonName(reason))."))
        } else {
            assumptions.append("The response has no `nbr`: why the bidder did not bid is not known.")
        }
        if let seatbid = response?.member("seatbid") {
            evidence.append(AdEvidence(.response, [seatbid.quote], "It holds no bid that can be read."))
        } else if response != nil {
            evidence.append(AdEvidence(.response, value: "no seatbid", "An answer without `seatbid` has no bid in it."))
        }
        return AdExplanation(kind: .noBid, title: "No bid", summary: "The bidder answered, but offers no ad for this request.", evidence: evidence,
                             assumptions: assumptions,
                             steps: ["The exchange goes on with the other bidders' answers.", "The best of them fills the place, if there is one.",
                                     "Without any, the place stays empty or the app shows something of its own."],
                             money: [AdMoneyMoment("Now", "Nothing is paid. A no-bid has no notices: no win, no impression, no loss.")],
                             terms: AdGlossary.terms([.noBid, .winNotice]))
    }

    // MARK: Lost

    static func lost(_ bid: ExplainedBid, reason: Int, input: AdExplanationInput) -> AdExplanation {
        let candidate = bid.candidate
        let name = OpenRTBCodes.lossReasonName(reason)
        let notice = AdDocuments(input, bid: bid).bid?.member("lurl")
        let hasNotice = !AdMoney.isBlank(candidate.lossURL)
        var evidence = [AdEvidence(.simulator, value: "Lose: \(reason)", "Chosen in the simulator: \(name). The pasted response does not say that the bid lost.")]
        if hasNotice {
            evidence.append(AdEvidence(.response, [notice?.quote ?? AdQuote(path: AdDocuments.bidPath(candidate, kind: input.kind) + ".lurl", value: "…")],
                                       "Where the bidder wants to be told."))
        }
        let effect = hasNotice ? "The exchange calls the loss notice `lurl`, with \(reason) in `${AUCTION_LOSS}`." : "Nothing is called: the bid has no `lurl`."
        return AdExplanation(kind: .lost, title: "Lost bid", summary: "The exchange chose another ad, or none: \(name).", evidence: evidence,
                             steps: ["The exchange does not choose this bid.", "The phone never receives it: another ad is shown, or none.",
                                     "The user sees nothing of it, so nothing of it is counted."],
                             money: [AdMoneyMoment("The auction ends", effect), AdMoneyMoment("After that", "Nothing: no win notice, no impression and no `burl`.")],
                             warnings: ["An exchange may not send loss notices, or may hide the winning price (OpenRTB 2.6 §4.2.3, `lurl`).",
                                        AdMoney.delivery(input.presentation.mode)],
                             terms: AdGlossary.terms([.lossNotice, .lossReason, .winNotice]))
    }

    // MARK: Markup with the win notice

    static func waitsForWinNotice(_ bid: ExplainedBid, input: AdExplanationInput) -> AdExplanation {
        let notice = AdDocuments(input, bid: bid).bid?.member("nurl") ?? AdDocuments(input, bid: bid).bid?.member("purl")
        let path = AdDocuments.bidPath(bid.candidate, kind: input.kind)
        return AdExplanation(kind: .waitsForWinNotice, title: "Ad not delivered yet", shortTitle: "Not delivered",
                             summary: "The bid has no markup: the ad is the answer to its win notice.",
                             evidence: [AdEvidence(.response, [notice?.quote ?? AdQuote(path: path + ".nurl", value: "…")],
                                                   "The bid has a win notice and no `adm`: the answer to the notice is the markup.")],
                             steps: ["The exchange calls the win notice when the bid wins.", "The bidder answers with the ad, and the phone shows that.",
                                     "Simulated mode does not call it, so there is nothing to show; Real mode does."],
                             money: [AdMoney.price(of: bid.candidate),
                                     AdMoneyMoment("The bid wins the auction", "The win notice is called once; it counts the win and fetches the ad."),
                                     AdMoneyMoment("The ad is shown", "Only now is there an impression. A win without one is usual: the user may be gone.")],
                             warnings: [AdMoney.delivery(input.presentation.mode)], terms: AdGlossary.terms([.winNotice, .adm, .cpm, .impression]))
    }

    // MARK: Not shown

    static func failed(_ bid: ExplainedBid?, message: String, input: AdExplanationInput) -> AdExplanation {
        let wonFirst = input.presentation.sendsWinNotice && (bid.map { !AdMoney.isBlank($0.candidate.winURL) } ?? false)
        var terms: [AdGlossary] = bid == nil ? [] : [.adm]
        if wonFirst { terms += [.winNotice, .impression] }
        return AdExplanation(kind: .notShown, title: "Ad not shown", shortTitle: "Not shown", summary: "The simulator could not show this bid.",
                             evidence: [AdEvidence(.simulator, value: AdWording.quoted(message, limit: 200), "What went wrong. The Inspector lists the issues of the text.")]
                                 + offline(input.presentation.mode),
                             steps: ["The place stays empty.", "A real app would show the next ad it can get, or nothing.", "The user sees no ad, so nothing is counted."],
                             money: [AdMoneyMoment("Now", noImpression(wonFirst))], terms: AdGlossary.terms(terms))
    }

    /// Offline, what was not loaded is the likely reason.
    private static func offline(_ mode: AdPresentation.Mode) -> [AdEvidence] {
        guard mode == .offline else { return [] }
        return [AdEvidence(.simulator, value: "Offline", "Nothing is loaded from the network in this mode, which may be why. Simulated loads the ad's content.")]
    }

    private static func noImpression(_ won: Bool) -> String {
        won ? "No impression and no `burl`. The win notice is called before the ad is shown, so this counts as a win all the same."
            : "No impression, so nothing is paid."
    }

    /// The VAST has no ad, or the player can play none of it.
    static func unplayable(_ facts: AdFacts, code: VASTErrorCode?) -> AdExplanation {
        let noun = facts.media == .audio ? "audio ad" : "video ad"
        let number = code.map { "VAST error \($0.rawValue)" } ?? "an empty VAST"
        let media = facts.vastAds.first?.inline.playedLinear?.mediaFiles.first
        var evidence: [AdEvidence] = []
        if let code { evidence.append(AdEvidence(.simulator, value: "VAST error \(code.rawValue)", reason(code))) }
        if let media {
            let quotes = [("type", media.type), ("apiFramework", media.apiFramework)].compactMap { key, value in
                value.map { AdQuote(path: "MediaFile@" + key, value: AdWording.quoted($0)) }
            }
            if !quotes.isEmpty { evidence.append(AdEvidence(.markup, quotes, "The media the VAST offers.")) }
        } else if facts.vastAds.isEmpty {
            evidence.append(AdEvidence(.markup, value: facts.vastVersion.map { "<VAST version=\"\(AdWording.quoted($0, limit: 8))\">" } ?? "<VAST>",
                                       "The VAST, with the wrappers it points to, gives no ad."))
        }
        evidence += offline(facts.presentation.mode)
        let trackers = code.map { facts.count(.error($0, adIndex: facts.vastAds.isEmpty ? nil : 0), .error) } ?? 0
        let isBid = if case .bidResponse = facts.input.kind { true } else { false }
        let won = isBid && facts.presentation.sendsWinNotice && !AdMoney.isBlank(facts.candidate.winURL)
        var terms: [AdGlossary] = [.vast]
        if code != nil { terms.append(.vastError) }
        if media?.apiFramework?.uppercased().contains("VPAID") == true { terms.append(.vpaid) }
        terms += [.impression] + (won ? [.winNotice] : [])
        return AdExplanation(kind: .notShown, title: "\(noun.prefix(1).uppercased() + noun.dropFirst()) not shown (\(number))", shortTitle: "Not shown",
                             summary: "The player found nothing it can play in the VAST.", evidence: evidence,
                             steps: ["The player reads the VAST and looks for an ad it can play.",
                                     code.map { "It finds none, and reports \($0.rawValue) to \(trackers == 0 ? "nobody: the VAST has no Error address" : AdWording.count(trackers, "Error address"))." } ?? "It finds none.",
                                     "Nothing plays. A real app goes on, or asks the next bidder."],
                             money: [AdMoneyMoment("Now", noImpression(won))], warnings: [AdMoney.delivery(facts.presentation.mode)], terms: AdGlossary.terms(terms))
    }

    private static func reason(_ code: VASTErrorCode) -> String {
        switch code {
        case .noSupportedMedia: "No media file this player can play."
        case .unexpectedLinearity: "The ad is not linear: it is no video that plays by itself."
        case .linearError: "The ad has no video to play."
        case .fileNotFound: "The media file could not be loaded."
        case .mediaTimeout: "The media file was not ready in time."
        case .mediaDisplayProblem: "The media could not be displayed."
        case .requiredCompanionUnavailable: "A companion it requires cannot be shown here, so it must not play."
        case .noAdsAfterWrapper: "The wrappers led to no ad."
        case .wrapperLimit: "Too many wrappers, one after the other."
        case .wrapperTimeout: "A wrapper's VAST did not answer in time."
        case .wrapperError: "A wrapper's VAST could not be loaded."
        case .xmlParsing: "The VAST is not valid XML."
        default: "The player's error code."
        }
    }
}
