import Foundation
import Testing
@testable import RTBKit

/// Helpers of the explanation suites.
enum ExplanationFixtures {
    static let rules = AdPresentation.Rules(closeDelay: 5, displayReward: 15, endCardCloseDelay: 3, displayViewable: 1, videoViewable: 2,
                                            inlinePlayerThreshold: 0.5, nativeImageWait: 1)
    static let phone = DeviceCatalog.defaultDevice

    static func presentation(_ slot: AdPresentation.Slot, suggested: AdPresentation.Slot? = nil, ads: [AdPresentation.PlayerAd] = []) -> AdPresentation {
        AdPresentation(slot: slot, suggestedSlot: suggested ?? slot, size: AdSize(width: 320, height: 50), device: phone, ads: ads,
                       allowsClickThrough: slot != .ctv, rules: rules)
    }

    /// The first bid of `response`, as shown in `slot`.
    static func input(_ response: String, request: String? = nil, slot: AdPresentation.Slot, suggested: AdPresentation.Slot? = nil,
                      configure: (inout ExplainedBid, inout AdPresentation) -> Void = { _, _ in }) throws -> AdExplanationInput {
        let parsed = InputParser.parse(response, request: request)
        let candidate = try #require(parsed.candidates.first)
        let impressions = parsed.request?.impressions ?? []
        let impression = impressions.first { $0.id == candidate.impID } ?? (impressions.count == 1 ? impressions.first : nil)
        var bid = ExplainedBid(candidate: candidate, impression: impression)
        var presentation = Self.presentation(slot, suggested: suggested)
        if case let .native(json) = candidate.markup { bid.native = NativeParser.parse(json, hints: impression?.nativeHints).ad }
        if case let .vast(.xml(xml)) = candidate.markup { (bid.vast, presentation.ads) = resolved(xml) }
        configure(&bid, &presentation)
        return AdExplanationInput(stage: .shown(bid), kind: parsed.kind, hasRequest: parsed.request != nil, responseText: response,
                                  requestText: request ?? "", presentation: presentation)
    }

    /// An inline VAST, resolved without wrappers, as a player would play it.
    static func resolved(_ xml: String) -> (ResolvedVAST, [AdPresentation.PlayerAd]) {
        let document = VASTParser.parse(xml).document ?? VASTDocument()
        let ads = document.ads.enumerated().compactMap { index, ad -> ResolvedVASTAd? in
            guard case let .inline(inline) = ad.body else { return nil }
            let linear = inline.creatives.lazy.compactMap(\.linear).first
            return ResolvedVASTAd(inline: inline, sequence: ad.sequence, impressions: inline.impressions, errors: inline.errors,
                                  trackingEvents: linear?.trackingEvents ?? [], clickTrackings: linear?.clickTrackings ?? [],
                                  viewableImpression: inline.viewableImpression ?? VASTViewableImpression(), verifications: inline.verifications,
                                  origin: [VASTAdOrigin(hop: 0, ad: index)])
        }
        let players = ads.map { ad -> AdPresentation.PlayerAd in
            let linear = ad.inline.playedLinear
            return AdPresentation.PlayerAd(duration: linear?.duration, skipAfter: linear?.skipOffset?.seconds(inAdOf: linear?.duration ?? 0))
        }
        return (ResolvedVAST(chain: [VASTHop(document: document)], ads: ads), players)
    }

    static func bid(_ extra: String = "", adm: String = "<b>ad</b>") -> String {
        #"{"id": "r", "seatbid": [{"bid": [{"id": "b", "impid": "1", "price": 2, "adm": \#(SampleJSON.string(adm))\#(extra)}]}]}"#
    }

    static func request(_ imp: String) -> String { #"{"id": "r", "imp": [{"id": "1", \#(imp)}]}"# }

    /// The value at `path` (`seatbid[0].bid[0].mtype`) of `json`, as an explanation quotes it.
    static func value(at path: String, of json: String) -> String? {
        guard let root = AdDocuments.parse(json) else { return nil }
        var current: JSONValue? = root
        for part in path.split(separator: ".") {
            let pieces = part.split(separator: "[")
            guard let key = pieces.first else { return nil }
            current = current?[String(key)]
            for index in pieces.dropFirst() { current = Int(index.dropLast()).flatMap { current?[$0] } }
        }
        return current.map { LocatedJSON($0).quote.value }
    }
}

@Suite("Ad explanation: names")
struct AdExplanationNameTests {
    struct Row: Sendable {
        var slot: AdPresentation.Slot
        var titles: [String]
    }

    private static let plain = AdFacts.Media.html(HTMLCreativeTraits("<b>ad</b>"))
    private static let rich = AdFacts.Media.html(HTMLCreativeTraits("<script src='mraid.js'></script>"))
    /// HTML, MRAID, picture, native, native with a video, video, two videos, audio.
    private static let media: [(AdFacts.Media, Int)] = [
        (plain, 1), (rich, 1), (.image, 1), (.native(video: false), 1), (.native(video: true), 1), (.video, 1), (.video, 2), (.audio, 1),
    ]

    /// Every format × placement is named as a person would.
    @Test(arguments: [
        Row(slot: .banner, titles: ["Banner 320×50", "Banner 320×50, rich media (MRAID 3)", "Image banner 320×50", "Native ad in a banner slot",
                                    "Native ad in a banner slot", "In-banner video", "In-banner video pod of 2", "Audio ad"]),
        Row(slot: .inFeed, titles: ["In-feed banner 320×50", "In-feed banner 320×50, rich media (MRAID 3)", "In-feed image banner 320×50",
                                    "In-feed native ad", "In-feed native video ad", "In-feed video", "In-feed video pod of 2", "In-feed audio ad"]),
        Row(slot: .interstitial, titles: ["Interstitial, HTML", "Interstitial, HTML rich media (MRAID 3)", "Interstitial, image",
                                          "Interstitial native ad", "Interstitial native video ad", "Interstitial video",
                                          "Interstitial video pod of 2", "Audio ad"]),
        Row(slot: .rewarded, titles: ["Rewarded, HTML", "Rewarded, HTML rich media (MRAID 3)", "Rewarded, image", "Rewarded native ad",
                                      "Rewarded native video ad", "Rewarded video", "Rewarded video pod of 2", "Rewarded audio ad"]),
        Row(slot: .ctv, titles: ["CTV display ad, HTML", "CTV display ad, HTML rich media (MRAID 3)", "CTV image ad", "CTV native ad", "CTV native ad",
                                 "CTV instream video", "CTV instream pod of 2", "CTV audio ad"]),
    ])
    func everyFormatInEveryPlacement(_ row: Row) {
        let names = Self.media.map { AdTitles.name(slot: row.slot, media: $0.0, size: AdSize(width: 320, height: 50), ads: $0.1, mraidVersion: "3") }
        #expect(names.map(\.title) == row.titles)
        #expect(names.allSatisfy { !$0.short.isEmpty && $0.short.count <= 18 })
    }

    @Test func theTitleNamesTheMRAIDVersionTheBidAsksFor() throws {
        let html = "<script src=\"mraid.js\"></script>"
        func title(_ extra: String) throws -> String {
            AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(extra, adm: html), slot: .interstitial)).title
        }
        #expect(try title(#", "apis": [5, 7]"#) == "Interstitial, HTML rich media (MRAID 2)")
        #expect(try title(#", "apis": [3, 6]"#) == "Interstitial, HTML rich media (MRAID 3)")
        #expect(try title(#", "api": 3"#) == "Interstitial, HTML rich media (MRAID 1)")
        #expect(try title("") == "Interstitial, HTML rich media (MRAID 3)")
    }
}

@Suite("Ad explanation: evidence")
struct AdExplanationEvidenceTests {
    private func codes(_ explanation: AdExplanation, _ origin: AdEvidence.Origin) -> [String] {
        explanation.evidence.filter { $0.origin == origin }.flatMap { $0.quotes.map(\.code) }
    }

    struct Signal: Sendable {
        var imp: String
        var format: String
        var slot: AdPresentation.Slot
        var code: String
    }

    /// Where the request says the placement, quoted exactly.
    @Test(arguments: [
        Signal(imp: #""rwdd": 1, "video": {}"#, format: "2", slot: .rewarded, code: "imp[0].rwdd = 1"),
        Signal(imp: #""video": {}, "ext": {"is_rewarded_inventory": true}"#, format: "2", slot: .rewarded, code: "imp[0].ext.is_rewarded_inventory = true"),
        Signal(imp: #""video": {}, "ext": {"prebid": {"is_rewarded_inventory": 1}}"#, format: "2", slot: .rewarded,
               code: "imp[0].ext.prebid.is_rewarded_inventory = 1"),
        Signal(imp: #""instl": 1, "banner": {}"#, format: "1", slot: .interstitial, code: "imp[0].instl = 1"),
        Signal(imp: #""instl": 0, "video": {"plcmt": 3}"#, format: "2", slot: .interstitial, code: "imp[0].video.plcmt = 3"),
        Signal(imp: #""video": {"plcmt": 9, "placement": 5}"#, format: "2", slot: .interstitial, code: "imp[0].video.placement = 5"),
        Signal(imp: #""video": {"plcmt": 2, "placement": 5}"#, format: "2", slot: .inFeed, code: "imp[0].video.plcmt = 2"),
        Signal(imp: #""video": {"placement": 4}"#, format: "2", slot: .inFeed, code: "imp[0].video.placement = 4"),
        Signal(imp: #""video": {"plcmt": 1}"#, format: "2", slot: .interstitial, code: "imp[0].video.plcmt = 1"),
    ])
    func theRequestsWordIsQuoted(_ signal: Signal) throws {
        let response = ExplanationFixtures.bid(#", "mtype": \#(signal.format)"#, adm: signal.format == "2" ? VASTSamples.inline20 : "<b>ad</b>")
        let request = ExplanationFixtures.request(signal.imp)
        let explanation = AdExplainer.explain(try ExplanationFixtures.input(response, request: request, slot: signal.slot))
        #expect(codes(explanation, .request).contains(signal.code), "\(codes(explanation, .request))")
        for evidence in explanation.evidence where evidence.origin == .request {
            for quote in evidence.quotes { #expect(ExplanationFixtures.value(at: quote.path, of: request) == quote.value, "\(quote.code)") }
        }
    }

    @Test func anOpenRTB3RequestIsQuotedWhereItIs() throws {
        let response = #"{"openrtb": {"ver": "3.0", "domainspec": "adcom", "domainver": "1.0", "response": {"id": "r", "seatbid": [{"bid": [{"id": "b", "item": "1", "price": 2, "media": {"ad": {"id": "a", "video": {"adm": \#(SampleJSON.string(VASTSamples.inline40))}}}}]}]}}}"#
        let request = #"{"openrtb": {"request": {"id": "r", "item": [{"id": "0"}, {"id": "1", "spec": {"placement": {"reward": 1, "video": {"ptype": 5}}}}]}}}"#
        let explanation = AdExplainer.explain(try ExplanationFixtures.input(response, request: request, slot: .rewarded))
        #expect(explanation.title == "Rewarded video")
        #expect(codes(explanation, .request) == ["openrtb.request.item[1].spec.placement.reward = 1"])
        #expect(codes(explanation, .response) == ["openrtb.response.seatbid[0].bid[0].media.ad.video = {…}"])
        #expect(explanation.terms.contains { $0.name == "AdCOM" } && !explanation.terms.contains { $0.name == "`mtype`" })
    }

    @Test func theFormatIsTheBidsThenTheRequestsThenTheMarkups() throws {
        let response = ExplanationFixtures.bid(#", "mtype": 1, "w": 320, "h": 50"#)
        let said = AdExplainer.explain(try ExplanationFixtures.input(response, slot: .banner))
        #expect(codes(said, .response) == ["seatbid[0].bid[0].mtype = 1", "seatbid[0].bid[0].w = 320", "seatbid[0].bid[0].h = 50"])

        let offered = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(), request: ExplanationFixtures.request(#""banner": {"format": [{"w": 300, "h": 250}]}"#),
                                                                        slot: .banner))
        #expect(codes(offered, .request) == ["imp[0].banner = {…}", "imp[0].banner.format[0].w = 300", "imp[0].banner.format[0].h = 250"])

        let sniffed = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(), slot: .banner))
        #expect(sniffed.assumptions.contains("The bid has no `mtype`: `adm` is HTML, so it is a banner."))
        #expect(codes(sniffed, .response).isEmpty)
    }

    /// The impression a bid names, when the request has another: its offer did not decide the format.
    @Test func anotherImpressionsOfferIsNotQuotedAsTheReason() throws {
        let request = #"{"id": "r", "imp": [{"id": "9", "banner": {"w": 320, "h": 50}}]}"#
        let explanation = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(), request: request, slot: .banner))
        #expect(!codes(explanation, .request).contains("imp[0].banner = {…}"))
        #expect(explanation.assumptions.contains { $0.contains("no impression \"1\"") })
    }

    @Test func whatNothingSaysIsAnAssumption() throws {
        let interstitial = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 1, "w": 320, "h": 480"#), slot: .interstitial))
        #expect(interstitial.assumptions.contains { $0.contains("No bid request was pasted") && $0.contains("320×480 is a full-screen size") })
        let silent = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 1, "w": 320, "h": 50"#),
                                                                       request: ExplanationFixtures.request(#""banner": {}"#), slot: .banner))
        #expect(silent.assumptions.contains { $0.contains("The request does not say where the ad runs") })
        let sizeless = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 1"#), slot: .banner))
        #expect(sizeless.assumptions.contains { $0.contains("has a size") })
    }

    /// Why nothing says it: no request, one that cannot be read, one without the bid's impression.
    @Test func aSilentRequestIsToldFromAMissingOne() throws {
        let response = ExplanationFixtures.bid(#", "mtype": 1, "w": 320, "h": 50"#)
        func assumptions(_ request: String?) throws -> [String] {
            AdExplainer.explain(try ExplanationFixtures.input(response, request: request, slot: .banner)).assumptions
        }
        #expect(try assumptions(nil).contains { $0.hasPrefix("No bid request was pasted") })
        #expect(try assumptions("{ broken").contains { $0.hasPrefix("The pasted bid request could not be read") })
        #expect(try assumptions(#"{"id": "r", "imp": [{"id": "8", "banner": {}}, {"id": "9", "banner": {}}]}"#)
            .contains { $0.hasPrefix("The request has no impression the bid answers") })
    }

    @Test func anInvalidMTypeIsNotCalledMissing() throws {
        let explanation = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 9, "w": 320, "h": 50"#), slot: .banner))
        #expect(explanation.assumptions.contains("The bid's `mtype` (9) is not of its list: `adm` is HTML, so it is a banner."))
    }

    @Test func anotherPlacementThanTheBidsIsTheUsersChoice() throws {
        let explanation = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 1, "w": 320, "h": 50"#), slot: .rewarded, suggested: .banner))
        #expect(codes(explanation, .simulator) == ["Placement: Rewarded"])
        #expect(explanation.title == "Rewarded, HTML")
        #expect(!explanation.assumptions.contains { $0.contains("shown as a banner") }, "the suggestion was not followed")
        let chosen = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 1, "w": 320, "h": 50"#), slot: .banner))
        #expect(codes(chosen, .simulator).isEmpty)
    }

    @Test func theMarkupIsQuotedAsWritten() throws {
        let rich = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(adm: "<SCRIPT async src='//cdn.example/MRAID.js'></SCRIPT>"), slot: .interstitial))
        #expect(codes(rich, .markup) == ["<SCRIPT async src='//cdn.example/MRAID.js'>"])
        let caller = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(adm: "<script>mraid.open('x')</script>"), slot: .interstitial))
        #expect(codes(caller, .markup) == ["mraid.open("])
        #expect(caller.assumptions.contains { $0.contains("never loads `mraid.js`") })
        let video = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 2"#, adm: VASTSamples.inline30Skippable), slot: .interstitial))
        #expect(codes(video, .markup).starts(with: ["<VAST version=\"3.0\">", "Linear/Duration = 00:00:15", "Linear@skipoffset = 00:00:05"]))
        let pod = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 2"#, adm: VASTSamples.pod41), slot: .ctv))
        #expect(codes(pod, .markup).contains("Ad[2]@sequence = 2"))
    }

    /// A text that was edited since the render is not quoted as if it were the bid's.
    @Test func anEditedTextIsNotQuoted() throws {
        var input = try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 1, "w": 320, "h": 50"#), slot: .banner)
        input.responseText = #"{"id": "r", "seatbid": [{"bid": [{"id": "other", "price": 2, "mtype": 4, "w": 1, "h": 1}]}]}"#
        let explanation = AdExplainer.explain(input)
        #expect(codes(explanation, .response) == ["seatbid[0].bid[0].mtype = 1"], "as it was read, at the bid's place")
        input.responseText = "no JSON at all"
        #expect(AdExplainer.explain(input).title == "Banner 320×50")
    }

    /// Escaped text (a log line) is quoted as it is read.
    @Test func escapedTextIsReadUnescaped() throws {
        let response = ExplanationFixtures.bid(#", "mtype": 1"#).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let explanation = AdExplainer.explain(try ExplanationFixtures.input(response, slot: .banner))
        #expect(codes(explanation, .response).contains("seatbid[0].bid[0].mtype = 1"))
    }

    @Test func longAndHostileTextIsCutShort() throws {
        let long = String(repeating: "`x\n", count: 500)
        let response = ExplanationFixtures.bid(#", "mtype": 1, "cur": "USD""#, adm: "<script src=\"mraid.js?" + long + "\"></script>")
        let request = #"{"id": "r", "imp": [{"id": "other", "banner": {}}]}"#
        var input = try ExplanationFixtures.input(response, request: request, slot: .banner)
        guard case var .shown(bid) = input.stage else { return }
        bid.candidate.impID = long
        bid.candidate.currency = long
        input.stage = .shown(bid)
        let explanation = AdExplainer.explain(input)
        #expect(explanation.evidence.allSatisfy { $0.code.count < 400 })
        #expect(explanation.assumptions.allSatisfy { $0.count < 400 && !$0.contains("\n") })
        #expect(explanation.money.allSatisfy { $0.effect.count < 400 && !$0.effect.contains("\n") })
    }
}

@Suite("Ad explanation: steps, money, words")
struct AdExplanationContentTests {
    private func explain(_ xml: String, slot: AdPresentation.Slot, request: String? = nil,
                         configure: (inout ExplainedBid, inout AdPresentation) -> Void = { _, _ in }) throws -> AdExplanation {
        AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 2, "nurl": "https://t.example/n?p=${AUCTION_PRICE}", "burl": "https://t.example/b""#, adm: xml),
                                                          request: request, slot: slot, configure: configure))
    }

    @Test func aSkippableInterstitialVideoTellsItsOwnNumbers() throws {
        let explanation = try explain(VASTSamples.inline30Skippable, slot: .interstitial) { bid, presentation in
            presentation.endCard = bid.vast?.ads.first?.inline.creatives.flatMap(\.companions).first
        }
        #expect(explanation.steps == [
            "It covers the app and plays with sound: 15 s.",
            "Skip appears after 5 s.",
            "A tap on the picture, or Learn more, opens a page of advertiser.example in the in-app browser.",
            "Then its end card 300×250 takes the video's place, and ✕ after 3 s gives the app back.",
        ])
    }

    @Test func aRewardedVideoTellsTheReward() throws {
        let explanation = try explain(VASTSamples.inline40, slot: .rewarded)
        #expect(explanation.steps.contains("There is no Skip. ✕ appears after 5 s, and asks first: closing now loses the reward."))
        #expect(explanation.steps.contains("Watched to the end (after 15 s), the reward is granted."))
        let short = try explain(VASTSamples.inline40, slot: .rewarded) { _, presentation in presentation.ads = [.init(duration: 4)] }
        #expect(short.steps.contains("There is no Skip, and no ✕ before the end."))
        let display = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(), slot: .rewarded))
        #expect(display.steps.contains { $0.contains("after 15 s on screen the reward is granted") && $0.contains("✕ appears after 5 s") })
    }

    /// The numbers are the app's, not the text's.
    @Test func theRulesNumbersAreTheSimulators() throws {
        func steps(_ slot: AdPresentation.Slot) throws -> String {
            AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(), slot: slot) { _, presentation in
                presentation.rules = AdPresentation.Rules(closeDelay: 7, displayReward: 21, endCardCloseDelay: 4, displayViewable: 1.5, videoViewable: 2.5,
                                                          inlinePlayerThreshold: 0.6, nativeImageWait: 3)
            }).steps.joined(separator: "\n")
        }
        #expect(try steps(.interstitial).contains("✕ appears after 7 s"))
        #expect(try steps(.rewarded).contains("after 21 s on screen"))
        #expect(try steps(.banner).contains("1.5 s makes it viewable"))
    }

    @Test func clicksOpenWhatTheDeviceWouldOpen() throws {
        let android = try #require(DeviceCatalog.all.first { $0.platform == .android })
        func click(_ url: String, device: DeviceProfile, installed: Bool = true, fallback: String? = nil) throws -> String {
            let input = try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 4"#, adm: #"{"assets": [{"id": 1, "title": {"text": "t"}}], "link": {"url": "\#(url)"}}"#), slot: .inFeed) { bid, presentation in
                presentation.device = device
                presentation.appsInstalled = installed
                bid.native?.link.fallback = fallback
            }
            return try #require(AdExplainer.explain(input).steps.first { $0.hasPrefix("A tap") })
        }
        let store = "https://play.google.com/store/apps/details?id=com.a.game"
        #expect(try click(store, device: android) == "A tap anywhere opens Google Play (com.a.game).")
        #expect(try click(store, device: ExplanationFixtures.phone) == "A tap anywhere opens a page of play.google.com in the in-app browser.")
        #expect(try click("shopx://item/1", device: ExplanationFixtures.phone) == "A tap anywhere opens the app Shopx.")
        #expect(try click("shopx://item/1", device: ExplanationFixtures.phone, installed: false, fallback: "https://shop.example/1")
            == "A tap anywhere opens a page of shop.example in the in-app browser.")
        #expect(try click("shopx://item/1", device: ExplanationFixtures.phone, installed: false).hasPrefix("A tap anywhere opens nothing"))
    }

    @Test func aPodSaysHowManyAdsAndHowLong() throws {
        let pod = try explain(VASTSamples.pod41, slot: .ctv)
        #expect(pod.title == "CTV instream pod of 2")
        #expect(pod.steps.first == "The programme stops, and the ad fills the TV with sound: 2 ads, 30 s in all. They play one after the other.")
        #expect(pod.steps.contains { $0.contains("a remote has no click") })
        #expect(pod.money.contains { $0.moment == "First frame of each later ad" })
        #expect(!pod.money.contains { $0.moment == "A click" })
        let half = try explain(VASTSamples.pod41, slot: .ctv) { _, presentation in presentation.ads[1].error = .fileNotFound }
        #expect(half.steps.first?.contains("15 s; 1 more ad cannot play (VAST error 401)") == true)
        #expect(!half.money.contains { $0.moment == "First frame of each later ad" })
    }

    /// The moments count what the tracking plan fires.
    @Test func moneyFollowsTheTrackingPlan() throws {
        let explanation = try explain(VASTSamples.inline20, slot: .interstitial)
        #expect(explanation.money.map(\.moment) == ["The bid", "The bid wins the auction", "First frame of the video", "50 % in view for 2 s of playback",
                                                    "Start, 25 %, 50 %, 75 % and the end", "A click"])
        #expect(explanation.money[0].effect.hasPrefix("2 USD per thousand (CPM): this one impression costs at most 0.002 USD"))
        #expect(explanation.money[2].effect == "This is the impression. It calls the billing notice `burl` and 2 VAST Impressions.")
        #expect(explanation.money[3].effect == "Viewable (no tracker listens for it).")
        #expect(explanation.money[4].effect.hasPrefix("5 trackers."))
        #expect(explanation.warnings.contains { $0.contains("exchange's own policy (OpenRTB 2.6 §4.2.3, `burl`)") })
        #expect(explanation.warnings.contains { $0.contains("none of it is sent") })
    }

    @Test func withoutNoticesNoneIsTold() throws {
        let input = try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 1"#), slot: .banner)
        let explanation = AdExplainer.explain(input)
        #expect(explanation.money.contains { $0.effect == "No notice is called: the bid has no win notice `nurl`." })
        #expect(explanation.warnings.contains { $0.hasPrefix("No `burl`") })
        #expect(!explanation.terms.contains { $0.name.contains("nurl") || $0.name.contains("burl") })
        var off = input
        off.responseText = ExplanationFixtures.bid(#", "nurl": "https://t.example/n""#)
        off = try ExplanationFixtures.input(off.responseText, slot: .banner) { _, presentation in presentation.sendsWinNotice = false }
        #expect(AdExplainer.explain(off).money.contains { $0.effect.contains("switched off in the Macros panel") })
    }

    @Test func bareMarkupHasNoPriceAndNoAuction() throws {
        let xml = VASTSamples.inline40
        let explanation = AdExplainer.explain(try ExplanationFixtures.input(xml, slot: .interstitial))
        #expect(explanation.title == "Interstitial video")
        #expect(explanation.assumptions.contains { $0.hasPrefix("Only markup was pasted") })
        #expect(explanation.money.first?.moment == "First frame of the video")
        #expect(!explanation.terms.contains { $0.name == "CPM" })
    }

    @Test func theSectionIsNamedForTheDevice() throws {
        func noun(_ family: DeviceProfile.Family) throws -> String {
            let device = try #require(DeviceCatalog.all.first { $0.family == family })
            return AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(), slot: .banner) { $1.device = device }).deviceNoun
        }
        #expect(try [noun(.ctv), noun(.tablet), noun(.iPhone), noun(.foldable)] == ["TV", "tablet", "phone", "phone"])
    }

    /// What became of a skip: of the VAST or the request, and of one that is never reached.
    @Test func skipsAreToldAsThePlayerShowsThem() throws {
        let request = ExplanationFixtures.request(#""video": {"plcmt": 3, "skip": 1, "skipafter": 7, "skipmin": 10}"#)
        func quoted(_ xml: String, _ slot: AdPresentation.Slot, skipAfter: Double?) throws -> [AdEvidence] {
            try explain(xml, slot: slot, request: request) { _, presentation in presentation.ads[0].skipAfter = skipAfter }.evidence
                .filter { $0.code.contains("skip") }
        }
        let requested = try quoted(VASTSamples.inline40, .interstitial, skipAfter: 7)
        #expect(requested.map(\.code) == ["imp[0].video.skip = 1\nimp[0].video.skipafter = 7\nimp[0].video.skipmin = 10"])
        #expect(requested.first?.meaning == "The VAST has no `skipoffset`. The request lets the user skip after 7 s.")
        #expect(try quoted(VASTSamples.inline40, .interstitial, skipAfter: nil).first?.meaning.contains("not in a video this short") == true)
        #expect(try quoted(VASTSamples.inline40, .rewarded, skipAfter: nil).first?.meaning.contains("watched to its end") == true)
        let own = try quoted(VASTSamples.inline30Skippable, .interstitial, skipAfter: 5)
        #expect(own.map(\.meaning) == ["It plays for 15 s. The user may skip it after 5 s."])
        #expect(try explain(VASTSamples.inline30Skippable, slot: .interstitial) { _, presentation in presentation.ads[0].skipAfter = nil }
            .steps.contains("It cannot be skipped: ✕ comes at the end."))
        #expect(try explain(VASTSamples.inline40, slot: .inFeed).steps.contains("It cannot be skipped: scrolling on is the way out."))
    }

    @Test func eachModeSaysWhatIsSent() throws {
        func warnings(_ mode: AdPresentation.Mode) throws -> String {
            try explain(VASTSamples.inline20, slot: .interstitial) { _, presentation in presentation.mode = mode }.warnings.joined()
        }
        #expect(try warnings(.simulated).contains("none of it is sent"))
        #expect(try warnings(.offline).contains("nothing is sent"))
        #expect(try warnings(.real).contains("are sent to their servers"))
        func pixels(_ mode: AdPresentation.Mode) throws -> Bool {
            AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(), slot: .banner) { $1.mode = mode }).money
                .contains { $0.effect.contains("outside Real mode the simulator blocks them") }
        }
        #expect(try pixels(.simulated) && !pixels(.real))
    }

    /// Only the words this ad uses.
    @Test func wordsAreThisAdsOwn() throws {
        func names(_ xml: String, _ slot: AdPresentation.Slot) throws -> Set<String> { Set(try explain(xml, slot: slot).terms.map(\.name)) }
        let skippable = try names(VASTSamples.inline30Skippable, .interstitial)
        #expect(skippable.isSuperset(of: ["Interstitial", "VAST", "Skippable", "Quartiles", "`mtype`", "CPM", "Macro", "Viewable", "Win notice (`nurl`)"]))
        #expect(skippable.isDisjoint(with: ["Rewarded", "Ad pod", "MRAID", "Open Measurement (OMID)", "Wrapper", "CTV", "Native ad", "No-bid", "VAST error"]))
        #expect(try names(VASTSamples.pod41, .ctv).isSuperset(of: ["CTV", "Instream", "Ad pod"]))
        #expect(try !names(VASTSamples.pod41, .ctv).contains("Click-through"))
        #expect(try names(VASTSamples.inline42Verification, .interstitial).contains("Open Measurement (OMID)"))
        #expect(try names(VASTSamples.inline20, .rewarded).isSuperset(of: ["Rewarded"]))
    }

    @Test func everyWordIsDefinedOnce() {
        let terms = AdGlossary.allCases.map(\.term)
        #expect(Set(terms.map(\.name)).count == terms.count)
        for term in terms {
            let sentences = term.text.components(separatedBy: ". ").count
            #expect((1...3).contains(sentences) && term.text.hasSuffix(".") && term.text.count < 200, "\(term.name)")
            // A quotation from a specification would need quotation marks: there is none.
            #expect(!term.text.contains("\"") && !term.text.contains("“"), "\(term.name)")
        }
    }
}

@Suite("Ad explanation: no ad")
struct AdExplanationOutcomeTests {
    private func input(_ stage: AdExplanationInput.Stage, kind: InputKind = .bidResponse(.v2("2.6")), response: String = "") -> AdExplanationInput {
        AdExplanationInput(stage: stage, kind: kind, hasRequest: false, responseText: response, presentation: ExplanationFixtures.presentation(.banner))
    }

    @Test func nothingRenderedSaysWhatIsMissing() {
        let empty = AdExplainer.explain(input(.idle(hasBid: false), kind: .empty))
        #expect(empty.title == "No ad yet" && empty.missing.count == 2 && empty.steps.isEmpty)
        #expect(AdExplainer.explain(input(.idle(hasBid: true))).missing == ["Render (⌘R) shows the selected bid."])
        #expect(AdExplainer.explain(input(.idle(hasBid: false))).missing == ["The response has no bid: Render (⌘R) says why."])
        #expect(AdExplainer.explain(input(.idle(hasBid: false), kind: .invalid("not JSON"))).missing.first?.contains("not JSON") == true)
        #expect(AdExplainer.explain(input(.preparing("Resolving VAST…"))).title == "Resolving VAST…")
    }

    @Test func aNoBidSaysItsReasonAndThatNothingIsPaid() {
        let explanation = AdExplainer.explain(input(.noBid(reason: 2), response: #"{"id": "r", "nbr": 2}"#))
        #expect(explanation.kind == .noBid && explanation.title == "No bid")
        #expect(explanation.evidence.first?.code == "nbr = 2")
        #expect(explanation.evidence.first?.meaning.contains("Invalid Request") == true)
        #expect(explanation.money.first?.effect.contains("Nothing is paid") == true)
        #expect((3...5).contains(explanation.steps.count))
        let silent = AdExplainer.explain(input(.noBid(reason: nil), response: #"{"id": "r", "seatbid": []}"#))
        #expect(silent.evidence.map(\.code) == ["seatbid = […]"] && silent.assumptions.count == 1)
        let version3 = AdExplainer.explain(input(.noBid(reason: 8), kind: .bidResponse(.v3("3.0")), response: #"{"openrtb": {"response": {"id": "r", "nbr": 8}}}"#))
        #expect(version3.evidence.first?.code == "openrtb.response.nbr = 8")
    }

    @Test func aLostBidSaysTheReasonAndItsNotice() throws {
        let response = ExplanationFixtures.bid(#", "lurl": "https://t.example/l""#)
        let candidate = try #require(InputParser.parse(response).candidates.first)
        let explanation = AdExplainer.explain(input(.lost(ExplainedBid(candidate: candidate), reason: 102), response: response))
        #expect(explanation.kind == .lost && explanation.summary.contains("Lost to Higher Bid"))
        #expect(explanation.evidence.map(\.code) == ["Lose: 102", "seatbid[0].bid[0].lurl = \"https://t.example/l\""])
        #expect(explanation.money[0].effect.contains("`lurl`, with 102 in `${AUCTION_LOSS}`"))
        #expect(explanation.money[1].effect.contains("no `burl`"))
        var silent = candidate
        silent.lossURL = nil
        #expect(AdExplainer.explain(input(.lost(ExplainedBid(candidate: silent), reason: 100))).money[0].effect == "Nothing is called: the bid has no `lurl`.")
    }

    @Test func markupThatComesWithTheWinNotice() throws {
        let sample = try #require(SampleLibrary.sample(id: "ortb25-nurl-markup"))
        let candidate = try #require(InputParser.parse(sample.response).candidates.first)
        let explanation = AdExplainer.explain(input(.waitsForWinNotice(ExplainedBid(candidate: candidate)), response: sample.response))
        #expect(explanation.kind == .waitsForWinNotice)
        #expect(explanation.evidence.first?.quotes.first?.path == "seatbid[0].bid[0].nurl")
        #expect(explanation.steps.contains { $0.contains("Simulated mode does not call it") })
    }

    @Test func aBidThatCannotBeShownSaysWhyAndThatTheWinIsCounted() throws {
        let failed = AdExplainer.explain(input(.failed(nil, message: "The bid has no markup.")))
        #expect(failed.kind == .notShown && failed.evidence.first?.code == "The bid has no markup." && failed.steps.count == 3)
        #expect(failed.money.first?.effect == "No impression, so nothing is paid.")

        let vpaid = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 2, "nurl": "https://t.example/n""#, adm: VASTSamples.vpaidOnly), slot: .interstitial) { _, presentation in
            presentation.ads[0].error = .noSupportedMedia
        })
        #expect(vpaid.kind == .notShown && vpaid.title == "Video ad not shown (VAST error 403)")
        #expect(vpaid.evidence.contains { $0.quotes.map(\.code).contains("MediaFile@apiFramework = VPAID") })
        #expect(vpaid.steps.contains { $0.contains("reports 403 to 1 Error address") })
        #expect(vpaid.money.first?.effect.contains("counts as a win all the same") == true)
        #expect(vpaid.terms.map(\.name).contains("VPAID"))

        var offline = input(.failed(nil, message: "x"))
        offline.presentation.mode = .offline
        #expect(AdExplainer.explain(offline).evidence.map(\.code) == ["x", "Offline"])

        let empty = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(#", "mtype": 2"#, adm: VASTSamples.noAd), slot: .interstitial) { bid, presentation in
            bid.vast = ResolvedVAST(chain: bid.vast?.chain ?? [], failure: .noAdsAfterWrapper, failureErrorURLs: ["https://t.example/e"])
            presentation.ads = []
        })
        #expect(empty.title == "Video ad not shown (VAST error 303)")
        let blank = AdExplainer.explain(try ExplanationFixtures.input(ExplanationFixtures.bid(adm: "<b>x</b>"), slot: .banner) { bid, _ in bid.deviceMarkup = .html("  ") })
        #expect(blank.kind == .notShown)
    }
}
