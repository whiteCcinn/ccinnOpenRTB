import Foundation

/// Checks bids against what the request asked for, as an exchange's own auction and creative rules would (`RequestRule`):
/// one issue per rule and place, and nothing where the request does not say. The lists of the request are indexed once, so
/// a response of many bids costs each bid its own members only.
public struct RequestRules {
    let request: BidRequestSummary
    let terms: RequestTerms
    let blockedCategories: Set<String>
    let allowedCategories: Set<String>
    let blockedAdvertisers: AdvertiserDomains
    let blockedApps: Set<String>
    let allowedSeats: Set<String>
    let blockedSeats: Set<String>
    let blockedAttributes: Set<Int>
    private let impressions: [String: BidRequestSummary.Impression]

    init(_ request: BidRequestSummary) {
        self.request = request
        terms = request.terms
        blockedCategories = Set((terms.blockedCategories?.value ?? []).map(Self.category))
        allowedCategories = Set((terms.allowedCategories?.value ?? []).map(Self.category))
        blockedAdvertisers = AdvertiserDomains(terms.blockedAdvertisers?.value ?? [])
        blockedApps = Set((terms.blockedApps?.value ?? []).map(Self.app))
        allowedSeats = Set(terms.allowedSeats?.value ?? [])
        blockedSeats = Set(terms.blockedSeats?.value ?? [])
        blockedAttributes = Set(terms.blockedAttributes?.value ?? [])
        impressions = Dictionary(request.impressions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The issues of the bids as the response gives them; the ones of their VAST need it resolved (`vastIssues`).
    static func check(_ bids: [BidUnderTest], request: BidRequestSummary?, log: inout IssueLog) {
        guard let request else { return }
        let rules = RequestRules(request)
        rules.checkSeats(bids, log: &log)
        rules.checkSharedImpressions(bids, log: &log)
        for bid in bids {
            let impression = rules.impression(of: bid.candidate)
            rules.checkAdvertiser(bid, impression: impression, log: &log)
            rules.checkDSA(bid, log: &log)
            guard let impression else { continue }
            rules.checkPrice(bid, impression: impression, log: &log)
            rules.checkDeal(bid, impression: impression, log: &log)
            rules.checkAPIs(bid, impression: impression, log: &log)
            switch bid.candidate.format {
            case .banner: rules.checkBanner(bid, impression: impression, log: &log)
            case .video, .audio: rules.checkStream(bid, impression: impression, log: &log)
            case .native: break // with its markup: `checkNative`
            }
        }
    }

    func impression(of candidate: AdCandidate) -> BidRequestSummary.Impression? {
        candidate.impID.flatMap { impressions[$0] }
    }

    // MARK: Words

    /// The longest list a message spells out.
    private static let listed = 3
    /// The longest value a message quotes.
    private static let quoted = 60

    /// `(request /imp/0/bidfloor)`: the request's side of a finding.
    static func source(_ path: String) -> String {
        "(request `\(path)`)"
    }

    static func list(_ values: [String]) -> String {
        let shown = values.prefix(listed).map { quote($0) }.joined(separator: ", ")
        return values.count > listed ? shown + " and \(values.count - listed) more" : shown
    }

    static func list(_ codes: [Int], named name: (Int) -> String?) -> String {
        list(codes.map { code in name(code).map { "\(code) (\($0))" } ?? String(code) })
    }

    static func quote(_ text: String) -> String {
        text.count > quoted ? text.prefix(quoted) + "…" : text
    }

    static func number(_ value: Double) -> String {
        MacroEncoding.decimal(value) ?? "\(value)"
    }
}

/// Names of AdCOM 1.0 codes that findings mention.
enum AdCOMNames {
    /// "Creative Attributes".
    static func attribute(_ code: Int) -> String? {
        switch code {
        case 1: "audio, autoplay"
        case 2: "audio, user-initiated"
        case 3: "expandable, automatic"
        case 4: "expandable, on click"
        case 5: "expandable, on rollover"
        case 6: "in-banner video, autoplay"
        case 7: "in-banner video, user-initiated"
        case 8: "pop"
        case 9: "provocative or suggestive imagery"
        case 10: "shaky, flashing or extreme animation"
        case 11: "surveys"
        case 12: "text only"
        case 13: "user interactive"
        case 14: "dialog or alert style"
        case 15: "audio on/off button"
        case 16: "skip button"
        case 17: "Adobe Flash"
        default: nil
        }
    }

    /// "API Frameworks".
    static func api(_ code: Int) -> String? {
        switch code {
        case 1: "VPAID 1.0"
        case 2: "VPAID 2.0"
        case 3: "MRAID 1"
        case 4: "ORMMA"
        case 5: "MRAID 2"
        case 6: "MRAID 3"
        case 7: "OMID 1"
        case 8: "SIMID 1.0"
        case 9: "SIMID 1.1"
        default: nil
        }
    }

    /// "Creative Subtypes – Audio/Video" (OpenRTB 2.x `protocols`).
    static func streamSubtype(_ code: Int) -> String? {
        switch code {
        case 1: "VAST 1.0"
        case 2: "VAST 2.0"
        case 3: "VAST 3.0"
        case 4: "VAST 1.0 wrapper"
        case 5: "VAST 2.0 wrapper"
        case 6: "VAST 3.0 wrapper"
        case 7: "VAST 4.0"
        case 8: "VAST 4.0 wrapper"
        case 9: "DAAST 1.0"
        case 10: "DAAST 1.0 wrapper"
        case 11: "VAST 4.1"
        case 12: "VAST 4.1 wrapper"
        case 13: "VAST 4.2"
        case 14: "VAST 4.2 wrapper"
        case 15: "VAST 4.3"
        case 16: "VAST 4.3 wrapper"
        default: nil
        }
    }

    /// The code of a VAST document of `version`, its ad in line or a wrapper; `nil` for a version the list does not have.
    static func streamSubtype(vastVersion: SpecVersion, isWrapper: Bool) -> Int? {
        switch (vastVersion.major, vastVersion.minor) {
        case (1, _): isWrapper ? 4 : 1
        case (2, _): isWrapper ? 5 : 2
        case (3, _): isWrapper ? 6 : 3
        case (4, 0): isWrapper ? 8 : 7
        case (4, 1): isWrapper ? 12 : 11
        case (4, 2): isWrapper ? 14 : 13
        case (4, 3): isWrapper ? 16 : 15
        default: nil
        }
    }

    /// "Creative Subtypes – Display".
    static func displaySubtype(_ code: Int) -> String? {
        switch code {
        case 1: "HTML"
        case 2: "AMPHTML"
        case 3: "structured image"
        case 4: "structured native"
        default: nil
        }
    }

    /// "Delivery Methods".
    static func delivery(_ code: Int) -> String? {
        switch code {
        case 1: "streaming"
        case 2: "progressive"
        case 3: "download"
        default: nil
        }
    }

    /// "Companion Types".
    static func companion(_ code: Int) -> String? {
        switch code {
        case 1: "static"
        case 2: "HTML"
        case 3: "iframe"
        default: nil
        }
    }

    /// "Slot Position in Pod".
    static func slot(_ code: Int) -> String? {
        switch code {
        case -1: "last"
        case 0: "any"
        case 1: "first"
        case 2: "first or last"
        default: nil
        }
    }
}
