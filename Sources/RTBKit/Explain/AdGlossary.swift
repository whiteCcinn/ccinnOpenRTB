import Foundation

/// The words of the trade an explanation may use, each in one or two sentences of its own (no quotations), with the place
/// in the specification where it is sure.
enum AdGlossary: String, CaseIterable {
    case impression, cpm, adm, mtype
    case banner, interstitial, rewarded, inFeed, instream, plcmt, ctv
    case html, mraid, native, adcom
    case vast, wrapper, pod, skip, quartiles, companion, vastError, vpaid, audioAd
    case winNotice, pendingNotice, billingNotice, lossNotice, lossReason, noBid, macro
    case viewability, openMeasurement, eventTrackers, adChoices
    case clickThrough, deepLink

    var term: AdTerm {
        switch self {
        case .impression:
            AdTerm("Impression", "One ad shown to one person, once. Most ads are sold by it.")
        case .cpm:
            AdTerm("CPM", "The price of a thousand impressions. `price` is written as a CPM, though one impression is bought.", "OpenRTB 2.6 §4.2.3, `price`")
        case .adm:
            AdTerm("Markup (`adm`)", "The ad itself, as text in the bid: HTML, VAST XML or Native JSON.", "OpenRTB 2.6 §4.2.3, `adm`")
        case .mtype:
            AdTerm("`mtype`", "What the markup is: 1 banner, 2 video, 3 audio, 4 native. New in OpenRTB 2.6; before it, one had to look.", "OpenRTB 2.6 §4.2.3, `mtype`")
        case .banner:
            AdTerm("Banner", "A rectangle of the screen, named by its size: 320×50 is the usual phone strip, 300×250 the medium rectangle.", "OpenRTB 2.6 §3.2.6")
        case .interstitial:
            AdTerm("Interstitial", "An ad that covers the screen between two moments of the app, such as two levels of a game.", "OpenRTB 2.6 §3.2.4, `instl`")
        case .rewarded:
            AdTerm("Rewarded", "The user agrees to watch, and the app gives something for it: a life, coins, an article.", "OpenRTB 2.6 §3.2.4, `rwdd`")
        case .inFeed:
            AdTerm("In-feed", "An ad among the items of a feed. A video there has no other video around it: it is outstream.")
        case .instream:
            AdTerm("Instream", "An ad before, during or after the video the user came to watch.", "AdCOM 1.0, Plcmt Subtypes – Video")
        case .plcmt:
            AdTerm("`plcmt`", "Where a video runs: 1 instream (inside a video the user watches), 2 accompanying content, 3 interstitial, 4 no content.", "AdCOM 1.0, Plcmt Subtypes – Video")
        case .ctv:
            AdTerm("CTV", "Connected TV: a TV or a box on the internet. Ads there fill the screen, and a remote does not click them.", "OpenRTB 2.6, `device.devicetype` 3 and 7")
        case .html:
            AdTerm("HTML creative", "A small web page as the ad. Its own code draws it, counts it and opens its link.")
        case .mraid:
            AdTerm("MRAID", "The JavaScript API by which an HTML creative asks the app to open a link, expand, resize or close. The creative says so by loading `mraid.js`.", "IAB MRAID 3.0")
        case .native:
            AdTerm("Native ad", "An ad sent as parts (title, icon, picture, text, button) that the app draws in its own style.", "OpenRTB Native Ads 1.2")
        case .adcom:
            AdTerm("AdCOM", "The vocabulary OpenRTB 3.0 describes an ad with: `display`, `video` and `audio`.", "AdCOM 1.0")
        case .vast:
            AdTerm("VAST", "The XML that tells a player which media to play, whom to tell about it, and where a click goes.", "IAB VAST 2.0–4.2")
        case .wrapper:
            AdTerm("Wrapper", "A VAST without an ad of its own: it adds trackers and points to the next VAST. The one with the media is the inline ad.", "VAST 4.1 §3.19")
        case .pod:
            AdTerm("Ad pod", "Several ads in one break, played in the order of their `sequence`.", "VAST, `Ad@sequence`")
        case .skip:
            AdTerm("Skippable", "After `skipoffset` the player shows Skip. The time before it is all the advertiser is sure of.", "VAST 3.0+, `Linear@skipoffset`")
        case .quartiles:
            AdTerm("Quartiles", "A video reports its start, 25 %, 50 %, 75 % and its end, so that a buyer sees how far it was watched.", "VAST, `Linear/TrackingEvents`")
        case .companion:
            AdTerm("Companion, end card", "A picture or page that comes with a video. In apps it usually follows the video: the end card.", "VAST 4.1 §3.13")
        case .vastError:
            AdTerm("VAST error", "What went wrong, as a number the player reports to the ad's Error addresses: 403 is no media it can play.", "VAST 4.1 §2.3.6.3")
        case .vpaid:
            AdTerm("VPAID", "A script that runs in the player instead of a video file. SIMID and Open Measurement replace it; the simulator does not run it.")
        case .audioAd:
            AdTerm("Audio ad", "An ad to be heard, in music or a podcast. It is VAST too, with a sound file.", "OpenRTB 2.6 §3.2.8")
        case .winNotice:
            AdTerm("Win notice (`nurl`)", "Called by the exchange when the bid wins. It does not say that the ad was shown, or is to be paid.", "OpenRTB 2.6 §4.2.3, `nurl`")
        case .pendingNotice:
            AdTerm("Pending notice (`purl`)", "OpenRTB 3.0's win notice: this auction is won, while a later step may still choose another ad.", "OpenRTB 3.0, `purl`")
        case .billingNotice:
            AdTerm("Billing notice (`burl`)", "Called by the exchange when the win becomes billable. When that is, is the exchange's policy.", "OpenRTB 2.6 §4.2.3, `burl`")
        case .lossNotice:
            AdTerm("Loss notice (`lurl`)", "Called when the bid is known to have lost. An exchange may not send it, or may hide the winning price.", "OpenRTB 2.6 §4.2.3, `lurl`")
        case .lossReason:
            AdTerm("Loss reason", "Why the bid lost, as a number in `${AUCTION_LOSS}`: 102 is a higher bid, 100 a price below the floor.", "OpenRTB 3.0, Loss Reason Codes")
        case .noBid:
            AdTerm("No-bid", "An answer without an ad: an HTTP 204, or a response without bids, with the reason in `nbr` if the bidder says it.", "OpenRTB 3.0, No-Bid Reason Codes")
        case .macro:
            AdTerm("Macro", "A placeholder in an address, such as `${AUCTION_PRICE}`: the exchange puts the value in before it is called.", "OpenRTB 2.6 §4.4")
        case .viewability:
            AdTerm("Viewable", "Half of the ad's pixels on screen for 1 s without a break, or for 2 s of playback when it is a video: the MRC's rule.", "MRC Viewable Ad Impression Guidelines")
        case .openMeasurement:
            AdTerm("Open Measurement (OMID)", "Lets a vendor's script measure, through the app's SDK, whether and how much of the ad was seen.", "IAB OM SDK; VAST 4.1 §3.16")
        case .eventTrackers:
            AdTerm("Event trackers", "Where a native ad wants its events told: 1 impression, 2 and 3 viewable, 4 its video viewable.", "OpenRTB Native Ads 1.2, `eventtrackers`")
        case .adChoices:
            AdTerm("AdChoices", "The small ⓘ of an ad: it opens the advertiser's privacy notice, and is no click on the ad.")
        case .clickThrough:
            AdTerm("Click-through", "Where a click goes: a page, a store or an app. Click trackers are called with it, and count it.")
        case .deepLink:
            AdTerm("Deep link", "An address that opens an app on the phone instead of a page, such as `market:` for Google Play.")
        }
    }
}

extension AdGlossary {
    static func terms(_ words: [AdGlossary]) -> [AdTerm] { words.map(\.term) }

    /// The words an ad on the device uses, its own kind first.
    static func words(for facts: AdFacts) -> [AdGlossary] {
        let isBid: Bool, isVersion3: Bool
        switch facts.input.kind {
        case .bidResponse(.v2): (isBid, isVersion3) = (true, false)
        case .bidResponse(.v3): (isBid, isVersion3) = (true, true)
        default: (isBid, isVersion3) = (false, false)
        }
        let candidate = facts.candidate
        var words: [AdGlossary] = place(facts) + markup(facts)
        func add(_ word: AdGlossary, when used: Bool) {
            if used, !words.contains(word) { words.append(word) }
        }
        add(.adcom, when: isVersion3)
        add(.mtype, when: isBid && candidate.markupType != nil)
        add(.adm, when: isBid && !isVersion3)
        add(.impression, when: true)
        add(.cpm, when: isBid)
        add(isVersion3 ? .pendingNotice : .winNotice, when: isBid && !AdMoney.isBlank(candidate.winURL))
        add(.billingNotice, when: isBid && !AdMoney.isBlank(candidate.billingURL))
        add(.macro, when: isBid && [candidate.winURL, candidate.billingURL].contains { $0?.contains("${") ?? false })
        add(.viewability, when: facts.media != .audio)
        add(.openMeasurement, when: measuresOpenly(facts))
        add(.clickThrough, when: facts.presentation.allowsClickThrough)
        add(.deepLink, when: hasDeepLink(facts))
        return words
    }

    private static func place(_ facts: AdFacts) -> [AdGlossary] {
        var words: [AdGlossary]
        switch facts.slot {
        case .banner: words = facts.media.isDisplay ? [.banner] : []
        case .inFeed: words = [.inFeed]
        case .interstitial: words = facts.media == .audio ? [] : [.interstitial]
        case .rewarded: words = [.rewarded]
        case .ctv: words = [.ctv, .instream]
        }
        if facts.media == .video, facts.impression?.videoPlacement != nil, facts.documents.videoPlacement?.path.hasSuffix("plcmt") ?? false {
            words.append(.plcmt)
        }
        return words
    }

    private static func markup(_ facts: AdFacts) -> [AdGlossary] {
        switch facts.media {
        case let .html(traits): return traits.isMRAID ? [.html, .mraid] : [.html]
        case .image: return []
        case .native:
            var words: [AdGlossary] = [.native]
            if facts.bid.native?.eventTrackers.isEmpty == false { words.append(.eventTrackers) }
            if !AdMoney.isBlank(facts.bid.native?.privacyURL) { words.append(.adChoices) }
            return words
        case .video, .audio: return vast(facts)
        }
    }

    private static func vast(_ facts: AdFacts) -> [AdGlossary] {
        var words: [AdGlossary] = facts.media == .audio ? [.audioAd, .vast] : [.vast]
        if facts.wrapperCount > 0 { words.append(.wrapper) }
        if facts.isPod { words.append(.pod) }
        if facts.playedAds.contains(where: { $0.ad.skipAfter != nil }) { words.append(.skip) }
        let quartiles: Set<VASTEvent> = [.start, .firstQuartile, .midpoint, .thirdQuartile, .complete]
        if facts.vastAds.contains(where: { $0.trackingEvents.contains { quartiles.contains($0.event) } }) { words.append(.quartiles) }
        if facts.presentation.endCard != nil || facts.presentation.companionBeside != nil { words.append(.companion) }
        if facts.presentation.ads.contains(where: { $0.error != nil }) { words.append(.vastError) }
        return words
    }

    private static func measuresOpenly(_ facts: AdFacts) -> Bool {
        switch facts.media {
        case let .html(traits): traits.namesOMID
        case .image: false
        case .native: facts.bid.native?.eventTrackers.contains(where: \.isOMIDVerification) ?? false
        case .video, .audio: facts.vastAds.contains { $0.verifications.contains(where: \.runsWithOpenMeasurement) }
        }
    }

    /// A click destination that names an app, not a page.
    private static func hasDeepLink(_ facts: AdFacts) -> Bool {
        guard facts.presentation.allowsClickThrough else { return false }
        var links: [String?] = []
        if case let .image(banner) = facts.candidate.markup { links.append(banner.link?.url) }
        if let native = facts.bid.native { links += [native.link.url] + native.assets.map { $0.link?.url } }
        links += facts.vastAds.map { $0.inline.playedLinear?.clickThrough }
        return links.contains { link in
            let scheme = Link(link ?? "").scheme
            return !scheme.isEmpty && scheme != "http" && scheme != "https"
        }
    }
}

extension AdFacts.Media {
    /// HTML or a picture.
    var isDisplay: Bool {
        switch self {
        case .html, .image: true
        case .native, .video, .audio: false
        }
    }
}
