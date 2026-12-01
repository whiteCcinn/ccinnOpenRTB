import Foundation

/// "When money changes hands": which notices and trackers this ad fires, when, as the simulator plans them
/// (`TrackingPlan`), and what a specification leaves to the exchange.
struct AdMoney {
    let facts: AdFacts
    private var rules: AdPresentation.Rules { facts.rules }
    private var candidate: AdCandidate { facts.candidate }
    private var isBid: Bool { if case .bidResponse = facts.input.kind { true } else { false } }
    private var isVersion3: Bool { if case .bidResponse(.v3) = facts.input.kind { true } else { false } }

    func moments() -> [AdMoneyMoment] {
        var moments: [AdMoneyMoment] = []
        if isBid { moments += [price, win] }
        moments.append(impression)
        if facts.playedAds.count > 1 {
            moments.append(AdMoneyMoment("First frame of each later ad", "Its own VAST Impression: every ad of the pod is counted by itself."
                                            + (Self.isBlank(candidate.billingURL) ? "" : " `burl` is not called again.")))
        }
        moments += [viewable, playback, click].compactMap { $0 }
        if facts.slot == .rewarded {
            moments.append(AdMoneyMoment("The reward", "Nothing in the bid: the app and its ad SDK settle it, in no notice of OpenRTB's."))
        }
        return moments
    }

    // MARK: The auction

    private var price: AdMoneyMoment { Self.price(of: candidate) }

    static func price(of candidate: AdCandidate) -> AdMoneyMoment {
        let currency = AdWording.quoted(candidate.currency, limit: 8)
        return AdMoneyMoment("The bid", "\(AdWording.amount(candidate.price)) \(currency) per thousand (CPM): this one impression costs at most "
            + "\(AdWording.amount(candidate.price / 1000)) \(currency); the auction may set a lower price.")
    }

    private var win: AdMoneyMoment {
        let moment = "The bid wins the auction"
        let notice = isVersion3 ? "pending notice `purl`" : "win notice `nurl`"
        if Self.isBlank(candidate.winURL) {
            return AdMoneyMoment(moment, "No notice is called: the bid has no \(notice).")
        }
        if facts.bid.markupFromWinNotice {
            return AdMoneyMoment(moment, "The exchange calls the \(notice); its answer was the ad. A win is not yet an impression.")
        }
        guard facts.presentation.sendsWinNotice else {
            return AdMoneyMoment(moment, "The exchange would call the \(notice); that is switched off in the Macros panel.")
        }
        return AdMoneyMoment(moment, "The exchange calls the \(notice). A win is not yet an impression: the ad may still not be shown.")
    }

    // MARK: The impression

    private var impression: AdMoneyMoment {
        let moment = switch facts.media {
        case .video: "First frame of the video"
        case .audio: "The sound starts"
        case .html: "The creative has loaded and is in view"
        case .image: "The picture has loaded and is in view"
        case .native: "The parts are there and in view"
        }
        var calls: [String] = []
        if facts.count(.rendered, .billing) > 0 { calls.append("the billing notice `burl`") }
        let loaded = facts.count(.rendered, .event)
        if loaded > 0 { calls.append(AdWording.count(loaded, "\"loaded\" tracker")) }
        let impressions = facts.count(.rendered, .impression)
        if impressions > 0 { calls.append(AdWording.count(impressions, "impression tracker")) }
        if let first = facts.playedAds.first {
            let vast = facts.count(.video(.creativeView, adIndex: first.index), .impression)
            if vast > 0 { calls.append(AdWording.count(vast, "VAST Impression")) }
        }
        var effect = calls.isEmpty ? "This is the impression, but nothing in the bid listens for it."
            : "This is the impression. It calls \(AdWording.list(calls))."
        if case .html = facts.media {
            effect += " The creative's own pixels, if any, load with it" + (facts.presentation.mode == .real ? "." : "; outside Real mode the simulator blocks them.")
        }
        return AdMoneyMoment(moment, effect)
    }

    // MARK: After it

    private var viewable: AdMoneyMoment? {
        switch facts.media {
        case .audio:
            let count = facts.count(.videoViewability(.undetermined, adIndex: facts.playedAds.first?.index ?? 0), .viewability)
            return AdMoneyMoment("The end of the sound", "Sound cannot be seen: the player reports that the view is undetermined" + listeners(count) + ".")
        case .video:
            let count = facts.count(.videoViewability(.viewable, adIndex: facts.playedAds.first?.index ?? 0), .viewability)
            return AdMoneyMoment("50 % in view for \(AdWording.seconds(rules.videoViewable)) of playback", "Viewable" + listeners(count) + ".")
        case .html, .image, .native:
            let half = facts.count(.viewable(.mrc50), .viewability), all = facts.count(.viewable(.mrc100), .viewability)
            let video = facts.count(.viewable(.video50), .viewability)
            var effect = "Viewable" + listeners(half) + "."
            if all > 0 { effect += " All of it for as long: \(AdWording.count(all, "tracker"))." }
            if video > 0 { effect += " Its video, half in view for \(AdWording.seconds(rules.videoViewable)) of playback: \(AdWording.count(video, "tracker"))." }
            return AdMoneyMoment("50 % in view for \(AdWording.seconds(rules.displayViewable))", effect)
        }
    }

    private func listeners(_ count: Int) -> String { count == 0 ? " (no tracker listens for it)" : ": " + AdWording.count(count, "tracker") }

    private var playback: AdMoneyMoment? {
        guard let first = facts.playedAds.first else { return nil }
        let quartiles: [VASTEvent] = [.start, .firstQuartile, .midpoint, .thirdQuartile, .complete]
        let count = quartiles.reduce(0) { $0 + facts.count(.video($1, adIndex: first.index), .event) }
        guard count > 0 else { return nil }
        return AdMoneyMoment("Start, 25 %, 50 %, 75 % and the end", "\(AdWording.count(count, "tracker")). They measure; they bill only when the deal pays for completed views.")
    }

    private var click: AdMoneyMoment? {
        guard facts.presentation.allowsClickThrough else { return nil }
        switch facts.media {
        case .html:
            return AdMoneyMoment("A click", "The creative counts it, if anyone does, and opens its page. It bills only when the deal pays per click.")
        case .image, .native:
            return clicked(facts.count(.click(assetID: nil), .click))
        case .video:
            return clicked(facts.playedAds.first.map { facts.count(.videoClick(adIndex: $0.index), .click) } ?? 0)
        case .audio:
            guard let companion = facts.presentation.companionBeside else { return nil }
            return clicked(companion.clickTrackings.count)
        }
    }

    private func clicked(_ count: Int) -> AdMoneyMoment {
        let trackers = count == 0 ? "No click tracker in the ad." : AdWording.count(count, "click tracker") + ", then the page opens."
        return AdMoneyMoment("A click", trackers + " It bills only when the deal pays per click.")
    }

    // MARK: Warnings

    func warnings() -> [String] {
        var warnings: [String] = []
        if isBid {
            if Self.isBlank(candidate.billingURL) {
                warnings.append("No `burl`: this bid does not say how billing is notified. Exchanges then count on the win notice, or on the impression in the markup; ask yours.")
            } else {
                warnings.append("When a bid becomes billable is the exchange's own policy (\(isVersion3 ? "OpenRTB 3.0" : "OpenRTB 2.6 §4.2.3"), `burl`). "
                    + "The simulator calls `burl` at the impression; an exchange may wait for a viewable one.")
                if facts.media.isPlayed || facts.count(.rendered, .impression) > 0 {
                    warnings.append("Two parties count: the exchange (`burl`) and the buyer (its impression trackers). Their numbers can differ; the contract says whose is paid.")
                }
            }
        }
        warnings.append(Self.delivery(facts.presentation.mode))
        return warnings
    }

    static func delivery(_ mode: AdPresentation.Mode) -> String {
        switch mode {
        case .offline: "Offline: all of this is recorded in the Network window, and nothing is sent."
        case .simulated: "Simulated: all of this is recorded in the Network window, and none of it is sent."
        case .real: "Real mode: these notices and trackers are sent to their servers."
        }
    }

    static func isBlank(_ text: String?) -> Bool { text?.allSatisfy(\.isWhitespace) ?? true }
}
