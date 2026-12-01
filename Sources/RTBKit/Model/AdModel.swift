import Foundation

// Shared contracts (design D2). Parsers in OpenRTB/, Native/ and VAST/ produce these; the app renders them and the
// tracking plan reads them. Value types only.

/// The kind of ad a bid carries.
public enum AdFormat: String, Sendable, Hashable, Codable, CaseIterable {
    case banner, native, video, audio
}

/// Ad size in CSS pixels / points.
public struct AdSize: Sendable, Hashable, Codable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Where a VAST document comes from.
public enum VASTSource: Sendable, Hashable {
    /// Inline XML (`adm`).
    case xml(String)
    /// A VAST tag URL (OpenRTB 3.0 `video.curl`, or a pasted URL), fetched as a content request.
    case url(String)
}

/// OpenRTB 3.0 / AdCOM `display.banner`: an image with a link.
public struct ImageBanner: Sendable, Hashable {
    public var imageURL: String
    public var link: AdLink?

    public init(imageURL: String, link: AdLink? = nil) {
        self.imageURL = imageURL
        self.link = link
    }
}

/// A click destination with its trackers (Native `link`, AdCOM `LinkAsset`).
public struct AdLink: Sendable, Hashable {
    public var url: String
    public var clickTrackers: [String]
    public var fallback: String?

    public init(url: String, clickTrackers: [String] = [], fallback: String? = nil) {
        self.url = url
        self.clickTrackers = clickTrackers
        self.fallback = fallback
    }
}

/// The markup of a bid.
public enum AdMarkup: Sendable, Hashable {
    /// HTML / rich media (MRAID), rendered in a web view.
    case html(String)
    /// OpenRTB 3.0 image banner.
    case image(ImageBanner)
    /// Raw Native response JSON (wrapped or unwrapped), parsed by `NativeParser`.
    case native(String)
    /// VAST, inline or by URL.
    case vast(VASTSource)
    /// No markup in the bid: it is delivered by the win notice (`nurl`) or AdCOM `curl`.
    case none
}

/// OpenRTB 3.0 / AdCOM `Event` (display event trackers).
public struct AdcomEvent: Sendable, Hashable {
    /// AdCOM 1.0 event type: 1 loaded (markup delivered, before rendering), 2 impression, 3 viewable-mrc50, 4 viewable-mrc100,
    /// 5 viewable-video50, 500+ vendor-specific. (Native 1.2 eventtrackers use a different numbering: 1–4.)
    public var type: Int
    /// AdCOM event tracking method: 1 image pixel, 2 JavaScript.
    public var method: Int
    /// The pixel's URL (method 1), or the JavaScript tracker's URL (method 2).
    public var url: String?
    /// Inline JavaScript tracker markup. AdCOM 1.0 Event has no such field (`jstrk` belongs to the request's EventSpec), so
    /// the decoder never sets it; it exists for hosts that build events by hand.
    public var script: String?

    public init(type: Int, method: Int, url: String? = nil, script: String? = nil) {
        self.type = type
        self.method = method
        self.url = url
        self.script = script
    }
}

/// One bid, normalised across OpenRTB 2.x and 3.0.
public struct AdCandidate: Sendable, Hashable, Identifiable {
    /// Unique within the response: `"<seatIndex>.<bidIndex>"`.
    public var id: String
    public var bidID: String
    public var impID: String?
    public var seat: String?
    public var price: Double
    public var currency: String
    public var dealID: String?
    public var adID: String?
    public var creativeID: String?
    public var campaignID: String?
    public var advertiserDomains: [String]
    public var bundle: String?
    public var size: AdSize?
    public var format: AdFormat
    public var markup: AdMarkup
    /// AdCOM `display.curl`: markup by reference. When `markup` is `.none`, the shell fetches markup from
    /// `markupURL ?? winURL` (a content request for `markupURL`; the win notice obeys the tracking mode).
    public var markupURL: String?
    /// Win notice template (`nurl` in 2.x, `purl` in 3.0), unexpanded.
    public var winURL: String?
    /// Billing notice template (`burl`), unexpanded.
    public var billingURL: String?
    /// Loss notice template (`lurl`), unexpanded.
    public var lossURL: String?
    /// OpenRTB 3.0 `display.event`.
    public var adcomEvents: [AdcomEvent]
    /// OpenRTB 3.0 `bid.macro` (`${KEY}` → value).
    public var customMacros: [String: String]
    public var expirySeconds: Int?
    /// `mtype` (2.6) or `nil`.
    public var markupType: Int?
    public var ext: JSONValue?
    /// What the markup plainly is, when the bid (its `mtype`, its impression, its AdCOM media) says otherwise.
    public var apparentMarkup: ApparentMarkup?
    /// What the bid declares about its ad, for the request rules and the Inspector.
    public var declared = BidDeclaration()

    public init(id: String, bidID: String, impID: String? = nil, seat: String? = nil, price: Double, currency: String = "USD",
                dealID: String? = nil, adID: String? = nil, creativeID: String? = nil, campaignID: String? = nil,
                advertiserDomains: [String] = [], bundle: String? = nil, size: AdSize? = nil, format: AdFormat, markup: AdMarkup,
                markupURL: String? = nil, winURL: String? = nil, billingURL: String? = nil, lossURL: String? = nil, adcomEvents: [AdcomEvent] = [],
                customMacros: [String: String] = [:], expirySeconds: Int? = nil, markupType: Int? = nil, ext: JSONValue? = nil) {
        self.id = id
        self.bidID = bidID
        self.impID = impID
        self.seat = seat
        self.price = price
        self.currency = currency
        self.dealID = dealID
        self.adID = adID
        self.creativeID = creativeID
        self.campaignID = campaignID
        self.advertiserDomains = advertiserDomains
        self.bundle = bundle
        self.size = size
        self.format = format
        self.markup = markup
        self.markupURL = markupURL
        self.winURL = winURL
        self.billingURL = billingURL
        self.lossURL = lossURL
        self.adcomEvents = adcomEvents
        self.customMacros = customMacros
        self.expirySeconds = expirySeconds
        self.markupType = markupType
        self.ext = ext
    }
}

/// OpenRTB protocol version of a pasted bid response.
public enum OpenRTBVersion: Sendable, Hashable, CustomStringConvertible {
    /// 2.x; the string is `"2.6"` / `"2.5"` when fields prove it, otherwise `"2.x"` (or the declared version).
    case v2(String)
    /// 3.x with AdCOM; the string is `openrtb.ver`.
    case v3(String)

    public var description: String {
        switch self {
        case let .v2(version), let .v3(version): "OpenRTB \(version)"
        }
    }
}

/// What the pasted text is.
public enum InputKind: Sendable, Hashable {
    case bidResponse(OpenRTBVersion)
    case nativeMarkup
    case vastMarkup
    case vastURL
    case htmlMarkup
    case empty
    case invalid(String)
}

/// Result of parsing the right-hand panel.
public struct ParsedInput: Sendable, Hashable {
    public var kind: InputKind
    public var responseID: String?
    public var bidResponseID: String?
    public var currency: String?
    /// OpenRTB no-bid reason (`nbr`).
    public var noBidReason: Int?
    public var candidates: [AdCandidate]
    public var issues: [ValidationIssue]
    /// The optional bid request, when one was given and parsed.
    public var request: BidRequestSummary?
    /// Where the document that was read is in the pasted text (trimmed, unescaped, or found inside it).
    public var source = SourceTrail.whole
    /// What was found inside an input that is not itself a bid response, for the user to choose from.
    public var recoveries: [InputRecovery] = []

    public init(kind: InputKind, responseID: String? = nil, bidResponseID: String? = nil, currency: String? = nil, noBidReason: Int? = nil,
                candidates: [AdCandidate] = [], issues: [ValidationIssue] = [], request: BidRequestSummary? = nil) {
        self.kind = kind
        self.responseID = responseID
        self.bidResponseID = bidResponseID
        self.currency = currency
        self.noBidReason = noBidReason
        self.candidates = candidates
        self.issues = issues
        self.request = request
    }
}

/// What the optional bid request contributes (design D3).
public struct BidRequestSummary: Sendable, Hashable {
    public struct Impression: Sendable, Hashable {
        public var id: String
        /// Media types the impression offers.
        public var formats: Set<AdFormat>
        public var size: AdSize?
        /// `imp.secure == 1`: creatives and trackers must be HTTPS.
        public var secure: Bool
        public var nativeHints: NativeRequestHints?
        /// OpenRTB 2.6 `imp.qty.multiplier` (DOOH impressions per ad play), the `${AUCTION_MULTIPLIER}` value.
        public var quantityMultiplier: Double?
        /// OpenRTB 3.0 `item.qty` or `item.qtyflt` (only one may be present), 1 when neither is (`qty`'s default); the
        /// `${OPENRTB_ITEM_QTY}` value. `nil` for an OpenRTB 2.x impression.
        public var itemQuantity: Double?
        /// The ad is shown full screen: OpenRTB 2.x `imp.instl`, 2.6 `video.plcmt` 3 ("Interstitial"), AdCOM
        /// `display.instl`.
        public var isInterstitial: Bool
        /// The user is rewarded for viewing it: OpenRTB 2.6 `imp.rwdd`, the pre-2.6 extensions `imp.ext.is_rewarded_inventory`
        /// and `imp.ext.prebid.is_rewarded_inventory`, AdCOM `placement.reward`.
        public var isRewarded: Bool
        /// Where the impression's video plays, when the request says.
        public var videoPlacement: VideoPlacement?
        /// The player lets the user skip the video.
        public var videoSkip: VideoSkip?
        /// What a bid for it can break.
        public var terms = ImpressionTerms()

        /// OpenRTB 2.6 `video.plcmt` (List: Plcmt Subtypes – Video), else 2.x `video.placement` / AdCOM `video.ptype`
        /// (List: Placement Subtypes – Video), as the simulator tells them apart.
        public enum VideoPlacement: Sendable, Hashable {
            case instream
            /// In a banner, an article or a feed, or accompanying content: part of the page.
            case inPage
            case interstitial
        }

        /// OpenRTB 2.x `video.skip` 1 (AdCOM likewise) with `skipmin` and `skipafter`.
        public struct VideoSkip: Sendable, Hashable {
            /// Only videos longer than this many seconds can be skipped.
            public var minimumDuration: Double
            /// Seconds the video must play before it can be skipped.
            public var after: Double

            public init(minimumDuration: Double = 0, after: Double = 0) {
                self.minimumDuration = minimumDuration
                self.after = after
            }
        }

        public init(id: String, formats: Set<AdFormat>, size: AdSize? = nil, secure: Bool = false, nativeHints: NativeRequestHints? = nil,
                    quantityMultiplier: Double? = nil, itemQuantity: Double? = nil, isInterstitial: Bool = false, isRewarded: Bool = false,
                    videoPlacement: VideoPlacement? = nil, videoSkip: VideoSkip? = nil) {
            self.id = id
            self.formats = formats
            self.size = size
            self.secure = secure
            self.nativeHints = nativeHints
            self.quantityMultiplier = quantityMultiplier
            self.itemQuantity = itemQuantity
            self.isInterstitial = isInterstitial
            self.isRewarded = isRewarded
            self.videoPlacement = videoPlacement
            self.videoSkip = videoSkip
        }
    }

    public var id: String
    public var impressions: [Impression]
    public var currencies: [String]
    /// OpenRTB `device.devicetype`, when present.
    public var deviceType: Int?
    /// `site.domain` (or `app.domain`).
    public var domain: String?
    /// `site.page`.
    public var pageURL: String?
    /// `app.bundle`.
    public var appBundle: String?
    /// `device.ifa`.
    public var ifa: String?
    /// `device.lmt == 1`.
    public var limitAdTracking: Bool?
    /// `source.tid`.
    public var transactionID: String?
    /// `device.ip`, else `device.ipv6`.
    public var deviceIP: String?
    /// `device.ua`.
    public var deviceUserAgent: String?
    /// `device.geo.lat` / `device.geo.lon`.
    public var latitude: Double?
    public var longitude: Double?
    /// `device.ext.ifa_type`.
    public var ifaType: String?
    /// `user.consent` (2.6), else `user.ext.consent`.
    public var gdprConsent: String?
    /// `bcat`, in request order.
    public var blockedCategories: [String]
    /// `site.content.id` or `app.content.id`.
    public var contentID: String?
    /// `site.content.url` or `app.content.url`.
    public var contentURL: String?
    /// `app.storeurl`.
    public var storeURL: String?
    /// `regs.gdpr` (2.6, AdCOM), else `regs.ext.gdpr` (2.5); `nil` when omitted ("omission indicates unknown").
    public var gdprApplies: Bool?
    /// `regs.coppa`; `nil` when omitted.
    public var coppa: Bool?
    /// `regs.us_privacy` (2.6), else `regs.ext.us_privacy` (the IAB US Privacy extension).
    public var usPrivacy: String?
    /// `regs.gpp`, the Global Privacy Platform string.
    public var gppString: String?
    /// `regs.gpp_sid`, the GPP sections that apply, in request order.
    public var gppSectionIDs: [Int]
    /// `source.ext.omidpn` / `omidpv` (IAB "OpenRTB Advisory for Open Measurement SDK"; a top-level `source.omidpn` is read
    /// too): the OM SDK integration the publisher's app declares. `nil` without a name.
    public var omidPartner: OMPartner?
    /// What any bid can break.
    public var terms = RequestTerms()

    public init(id: String, impressions: [Impression], currencies: [String] = [], deviceType: Int? = nil, domain: String? = nil,
                pageURL: String? = nil, appBundle: String? = nil, ifa: String? = nil, limitAdTracking: Bool? = nil,
                transactionID: String? = nil, deviceIP: String? = nil, deviceUserAgent: String? = nil, latitude: Double? = nil,
                longitude: Double? = nil, ifaType: String? = nil, gdprConsent: String? = nil, blockedCategories: [String] = [],
                contentID: String? = nil, contentURL: String? = nil, storeURL: String? = nil, gdprApplies: Bool? = nil, coppa: Bool? = nil,
                usPrivacy: String? = nil, gppString: String? = nil, gppSectionIDs: [Int] = []) {
        self.id = id
        self.impressions = impressions
        self.currencies = currencies
        self.deviceType = deviceType
        self.domain = domain
        self.pageURL = pageURL
        self.appBundle = appBundle
        self.ifa = ifa
        self.limitAdTracking = limitAdTracking
        self.transactionID = transactionID
        self.deviceIP = deviceIP
        self.deviceUserAgent = deviceUserAgent
        self.latitude = latitude
        self.longitude = longitude
        self.ifaType = ifaType
        self.gdprConsent = gdprConsent
        self.blockedCategories = blockedCategories
        self.contentID = contentID
        self.contentURL = contentURL
        self.storeURL = storeURL
        self.gdprApplies = gdprApplies
        self.coppa = coppa
        self.usPrivacy = usPrivacy
        self.gppString = gppString
        self.gppSectionIDs = gppSectionIDs
    }
}

/// A spec-validation finding.
public struct ValidationIssue: Sendable, Hashable, Identifiable {
    public enum Severity: String, Sendable, Hashable, Comparable, CaseIterable {
        case info, warning, error

        public static func < (lhs: Severity, rhs: Severity) -> Bool {
            let order: [Severity] = [.info, .warning, .error]
            return (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0)
        }
    }

    public var severity: Severity
    /// Stable identifier, e.g. `openrtb.bid.price.missing`, `vast.inline.impression.missing`.
    public var code: String
    public var message: String
    /// JSON pointer (`/seatbid/0/bid/0/adm`) or VAST element path (`VAST/Ad[1]/InLine/Impression`).
    public var path: String
    /// Where in the pasted text (the request's, when `path` starts with `request:`), for an issue of the text itself.
    public var position: TextPosition?

    public var id: String { code + "@" + path }

    public init(_ severity: Severity, code: String, message: String, path: String, position: TextPosition? = nil) {
        self.severity = severity
        self.code = code
        self.message = message
        self.path = path
        self.position = position
    }
}
