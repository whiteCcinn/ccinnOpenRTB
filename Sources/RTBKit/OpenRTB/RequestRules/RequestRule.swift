import Foundation

/// A rule of an exchange that a bid can break, by its issue code (stable). What it is called, and the loss reason an
/// exchange would give (`${AUCTION_LOSS}`; OpenRTB 3.0 "Loss Reason Codes"), where one of the list fits.
///
/// Severity of its issues: a warning when an exchange would drop the bid for it, info when it is worth a look.
public enum RequestRule: String, Sendable, Hashable, CaseIterable {
    // The auction
    case currency = "openrtb.response.cur.unrequested"
    case responseID = "openrtb.response.id.mismatch"
    case impressionUnknown = "openrtb.bid.impid.unknown"
    case impressionShared = "openrtb.bid.impid.shared"
    case formatUnrequested = "openrtb.bid.format.unrequested"
    case seatBlocked = "openrtb.seatbid.seat.blocked"
    case seatNotAllowed = "openrtb.seatbid.seat.notallowed"
    case belowFloor = "openrtb.bid.price.floor"
    case belowDealFloor = "openrtb.bid.price.dealfloor"
    case belowPodFloor = "openrtb.bid.price.podfloor"
    case floorCurrency = "openrtb.bid.price.floor.currency"
    case dealUnknown = "openrtb.bid.deal.unknown"
    case dealMissing = "openrtb.bid.deal.missing"
    case dealSeat = "openrtb.bid.deal.seat"
    case dealAdvertiser = "openrtb.bid.deal.adomain"

    // The advertiser and the creative's labels
    case categoryBlocked = "openrtb.bid.cat.blocked"
    case categoryNotAllowed = "openrtb.bid.cat.notallowed"
    case categoryTaxonomy = "openrtb.bid.cattax.mismatch"
    case advertiserBlocked = "openrtb.bid.adomain.blocked"
    case advertiserRelated = "openrtb.bid.adomain.related"
    case advertiserMissing = "openrtb.bid.adomain.missing"
    case appBlocked = "openrtb.bid.bundle.blocked"
    case attributeBlocked = "openrtb.bid.attr.blocked"
    case languageNotAllowed = "openrtb.bid.language.notallowed"

    // Display
    case sizeUnrequested = "openrtb.bid.size.unrequested"
    case mimeUnrequested = "openrtb.bid.mime.unrequested"
    case apiUnrequested = "openrtb.bid.api.unrequested"
    case mraidUnrequested = "openrtb.bid.mraid.unrequested"
    case expandUnrequested = "openrtb.bid.expdir.unrequested"
    case subtypeUnrequested = "openrtb.bid.ctype.unrequested"
    case insecureTracker = "openrtb.tracker.insecure"
    case insecureAsset = "openrtb.asset.insecure"

    // Video and audio: what the bid declares
    case protocolUnrequested = "openrtb.bid.protocol.unrequested"
    case durationUnrequested = "openrtb.bid.dur.unrequested"
    case slotUnrequested = "openrtb.bid.slotinpod.unrequested"

    // Video and audio: the resolved VAST
    case vastProtocol = "openrtb.vast.protocol.unrequested"
    case vastMIME = "openrtb.vast.mime.unrequested"
    case vastDuration = "openrtb.vast.duration.unrequested"
    case vastDurationMismatch = "openrtb.vast.duration.mismatch"
    case vastLinearity = "openrtb.vast.linearity.unrequested"
    case vastSkip = "openrtb.vast.skip.unrequested"
    case vastVPAID = "openrtb.vast.vpaid.unrequested"
    case vastOMID = "openrtb.vast.omid.unrequested"
    case vastBitrate = "openrtb.vast.bitrate.unrequested"
    case vastDelivery = "openrtb.vast.delivery.unrequested"
    case vastShape = "openrtb.vast.size.unrequested"
    case vastCompanion = "openrtb.vast.companion.unrequested"
    case vastPodLength = "openrtb.vast.pod.maxseq"
    case vastPodDuration = "openrtb.vast.pod.duration"

    // Native
    case nativeAssetMissing = "native.asset.required.missing"
    case nativeTitleLength = "native.title.length"
    case nativeDataLength = "native.data.length"
    case nativeAssetUnknown = "native.asset.id.unknown"
    case nativeAssetType = "native.asset.type.mismatch"
    case nativeImageType = "native.img.type.mismatch"
    case nativeImageSize = "native.img.size"
    case nativeEventTracker = "native.eventtracker.unrequested"
    case nativePrivacy = "native.privacy.unrequested"
    case nativeAssetsURL = "native.assetsurl.unrequested"
    case nativeDCOURL = "native.dcourl.unrequested"

    // DSA
    case dsaMissing = "openrtb.bid.dsa.missing"
    case dsaUnexpected = "openrtb.bid.dsa.unexpected"
    case dsaRendering = "openrtb.bid.dsa.adrender"
    case dsaTextLength = "openrtb.bid.dsa.length"
    case dsaIncomplete = "openrtb.bid.dsa.incomplete"
    case dsaTransparency = "openrtb.bid.dsa.transparency"

    /// The rule an issue is about.
    public init?(issue: ValidationIssue) {
        self.init(rawValue: issue.code)
    }

    public var title: String { Self.facts(of: self).title }

    /// OpenRTB 3.0 "Loss Reason Codes"; `nil` when none of them says it.
    public var lossReason: Int? { Self.facts(of: self).lossReason }

    private static func facts(of rule: RequestRule) -> (title: String, lossReason: Int?) {
        switch rule {
        case .currency: ("Currency not accepted", nil)
        case .responseID: ("Another request's answer", 5)
        case .impressionUnknown: ("Unknown impression", 3)
        case .impressionShared: ("Several bids for one impression", nil)
        case .formatUnrequested: ("Media type not offered", 204)
        case .seatBlocked: ("Buyer seat blocked", 104)
        case .seatNotAllowed: ("Buyer seat not allowed", 104)
        case .belowFloor: ("Below the floor", 100)
        case .belowDealFloor: ("Below the deal's floor", 101)
        case .belowPodFloor: ("Below the pod's floor", 100)
        case .floorCurrency: ("Floor in another currency", nil)
        case .dealUnknown: ("Deal not offered", 4)
        case .dealMissing: ("Private auction without a deal", nil)
        case .dealSeat: ("Seat not in the deal", 213)
        case .dealAdvertiser: ("Advertiser not in the deal", 213)
        case .categoryBlocked: ("Blocked category", 209)
        case .categoryNotAllowed: ("Category not allowed", 209)
        case .categoryTaxonomy: ("Categories from another taxonomy", nil)
        case .advertiserBlocked: ("Blocked advertiser", 205)
        case .advertiserRelated: ("Related to a blocked advertiser", nil)
        case .advertiserMissing: ("No advertiser domain", nil)
        case .appBlocked: ("Blocked app", 206)
        case .attributeBlocked: ("Blocked creative attribute", 210)
        case .languageNotAllowed: ("Language not allowed", 208)
        case .sizeUnrequested: ("Size not offered", 203)
        case .mimeUnrequested: ("MIME type not accepted", 204)
        case .apiUnrequested: ("API not supported", 200)
        case .mraidUnrequested: ("MRAID not supported", 200)
        case .expandUnrequested: ("Expansion not permitted", nil)
        case .subtypeUnrequested: ("Creative subtype not accepted", 204)
        case .insecureTracker: ("Tracker not secure", 207)
        case .insecureAsset: ("Creative not secure", 207)
        case .protocolUnrequested, .vastProtocol: ("VAST version not accepted", 204)
        case .durationUnrequested, .vastDuration: ("Duration not accepted", 200)
        case .slotUnrequested: ("Pod position not guaranteed", nil)
        case .vastMIME: ("No accepted media type", 204)
        case .vastDurationMismatch: ("Two durations", nil)
        case .vastLinearity: ("Linearity not accepted", 204)
        case .vastSkip: ("Skippable", 210)
        case .vastVPAID: ("VPAID not supported", 200)
        case .vastOMID: ("Open Measurement not supported", nil)
        case .vastBitrate: ("Bit rate not accepted", 200)
        case .vastDelivery: ("Delivery not accepted", 200)
        case .vastShape: ("Shape does not fit the player", 203)
        case .vastCompanion: ("Companion type not accepted", nil)
        case .vastPodLength: ("Too many ads for the pod", 200)
        case .vastPodDuration: ("Too long for the pod", 200)
        case .nativeAssetMissing: ("Required asset missing", 204)
        case .nativeTitleLength: ("Title too long", 200)
        case .nativeDataLength: ("Text too long", 200)
        case .nativeAssetUnknown: ("Asset not requested", nil)
        case .nativeAssetType: ("Asset of another kind", 204)
        case .nativeImageType: ("Image of another kind", nil)
        case .nativeImageSize: ("Image size not accepted", 203)
        case .nativeEventTracker: ("Event tracker not supported", nil)
        case .nativePrivacy: ("Privacy link not supported", nil)
        case .nativeAssetsURL: ("Assets by URL not supported", 204)
        case .nativeDCOURL: ("Dynamic creative URL not supported", 204)
        case .dsaMissing: ("DSA information missing", 200)
        case .dsaUnexpected: ("DSA information not asked for", nil)
        case .dsaRendering: ("Nobody, or both, render the DSA information", 200)
        case .dsaTextLength: ("DSA text too long", 200)
        case .dsaIncomplete: ("DSA information incomplete", nil)
        case .dsaTransparency: ("DSA transparency", nil)
        }
    }
}

extension IssueLog {
    /// An exchange would drop the bid for it.
    mutating func drops(_ rule: RequestRule, _ message: String, at pointer: JSONPointer) {
        warning(rule.rawValue, message, at: pointer)
    }

    /// Worth a look.
    mutating func notes(_ rule: RequestRule, _ message: String, at pointer: JSONPointer) {
        info(rule.rawValue, message, at: pointer)
    }
}
