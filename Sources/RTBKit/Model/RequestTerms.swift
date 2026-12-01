import Foundation

// What a bid request allows and what a bid declares: the two sides the request rules compare. Values as given, each with
// the request path that gives it, so a finding can name it. An absent value: the request does not say; nothing is checked.

/// A value the bid request states, and where (a JSON pointer into the request: `/imp/0/bidfloor`).
public struct RequestTerm<Value: Sendable & Hashable>: Sendable, Hashable {
    public var value: Value
    public var path: String

    public init(_ value: Value, at path: String) {
        self.value = value
        self.path = path
    }
}

/// A price floor: `bidfloor` with `bidfloorcur`, USD by default (OpenRTB 2.6 §3.2.4, §3.2.12; 3.0 `flr` / `flrcur`).
public struct RequestFloor: Sendable, Hashable {
    public var cpm: Double
    public var currency: String

    public init(cpm: Double, currency: String = "USD") {
        self.cpm = cpm
        self.currency = currency
    }
}

/// The request's rules for every bid (OpenRTB 2.6 §3.2.1; OpenRTB 3.0 Request and AdCOM `Restrictions`).
public struct RequestTerms: Sendable, Hashable {
    /// `bcat`, `acat`: the categories not accepted, the only ones accepted.
    public var blockedCategories: RequestTerm<[String]>?
    public var allowedCategories: RequestTerm<[String]>?
    /// `cattax`: the list they are from (AdCOM "Category Taxonomies"; 1, IAB Content Category Taxonomy 1.0, by default).
    public var categoryTaxonomy: Int?
    /// `badv`: the advertisers not accepted, by domain.
    public var blockedAdvertisers: RequestTerm<[String]>?
    /// `bapp`: the apps not accepted, by store id.
    public var blockedApps: RequestTerm<[String]>?
    /// `wseat` / `bseat`: the only buyer seats accepted, the ones not accepted.
    public var allowedSeats: RequestTerm<[String]>?
    public var blockedSeats: RequestTerm<[String]>?
    /// `wlang` (ISO 639-1) and `wlangb` (BCP 47): the only creative languages accepted.
    public var allowedLanguages: RequestTerm<[String]>?
    public var allowedLanguageTags: RequestTerm<[String]>?
    /// AdCOM `restrictions.battr`, for every placement (in 2.x each media object has its own).
    public var blockedAttributes: RequestTerm<[Int]>?
    public var dsa: RequestDSA?

    public init() {}
}

/// One impression's (item's) rules.
public struct ImpressionTerms: Sendable, Hashable {
    /// `/imp/0`.
    public var path: String
    public var floor: RequestTerm<RequestFloor>?
    /// `bidfloorcur`, also when there is no floor.
    public var floorCurrency = "USD"
    public var deals: RequestTerm<[DealTerms]>?
    /// `pmp.private_auction`, `item.private`: only bids for the deals are accepted.
    public var isPrivateAuction: RequestTerm<Bool>?
    public var banner: BannerTerms?
    public var video: StreamTerms?
    public var audio: StreamTerms?
    /// `native.battr` and `native.api`; the rest of the Native request is in `NativeRequestHints`.
    public var nativeBlockedAttributes: RequestTerm<[Int]>?
    public var nativeAPIs: RequestTerm<[Int]>?
    /// Where `secure` is (`/imp/0/secure`).
    public var securePath = ""
    /// `imp.ext`, `item.ext`, as given.
    public var ext: JSONValue?

    public init(path: String = "") {
        self.path = path
    }

    /// `video` or `audio`.
    public func stream(for format: AdFormat) -> StreamTerms? {
        switch format {
        case .video: video
        case .audio: audio
        case .banner, .native: nil
        }
    }

    public func blockedAttributes(for format: AdFormat) -> RequestTerm<[Int]>? {
        switch format {
        case .banner: banner?.blockedAttributes
        case .native: nativeBlockedAttributes
        case .video, .audio: stream(for: format)?.blockedAttributes
        }
    }

    public func apis(for format: AdFormat) -> RequestTerm<[Int]>? {
        switch format {
        case .banner: banner?.apis
        case .native: nativeAPIs
        case .video, .audio: stream(for: format)?.apis
        }
    }
}

/// A deal offered for the impression (OpenRTB 2.6 §3.2.12; 3.0 Deal).
public struct DealTerms: Sendable, Hashable {
    public var id: String
    public var floor: RequestTerm<RequestFloor>?
    public var allowedSeats: RequestTerm<[String]>?
    public var allowedAdvertisers: RequestTerm<[String]>?

    public init(id: String) {
        self.id = id
    }
}

/// `imp.banner` (OpenRTB 2.6 §3.2.6), or an AdCOM `DisplayPlacement` without `nativefmt`.
public struct BannerTerms: Sendable, Hashable {
    public var sizes: RequestTerm<BannerSizes>?
    public var blockedAttributes: RequestTerm<[Int]>?
    public var mimes: RequestTerm<[String]>?
    public var apis: RequestTerm<[Int]>?
    /// `expdir`: 1 left, 2 right, 3 up, 4 down, 5 full screen (AdCOM "Expandable Directions").
    public var expandDirections: RequestTerm<[Int]>?
    /// AdCOM `ctype` (Creative Subtypes – Display): 1 HTML, 2 AMPHTML, 3 structured image, 4 structured native.
    public var subtypes: RequestTerm<[Int]>?

    public init() {}
}

/// The creative sizes a banner accepts.
public struct BannerSizes: Sendable, Hashable {
    /// `w` / `h` and each `format[]` that has them.
    public var exact: [AdSize]
    /// `format[].wratio` / `hratio` / `wmin`: "Flex Ads" (OpenRTB 2.6 §3.2.10).
    public var ratios: [Ratio]
    /// `wmin` / `hmin` / `wmax` / `hmax`, deprecated by OpenRTB 2.4 in favour of `format`.
    public var range: Range?
    /// A 0×0 format: any size.
    public var acceptsAny: Bool

    public struct Ratio: Sendable, Hashable {
        public var width: Int
        public var height: Int
        public var minimumWidth: Int

        public init(width: Int, height: Int, minimumWidth: Int = 0) {
            self.width = width
            self.height = height
            self.minimumWidth = minimumWidth
        }
    }

    public struct Range: Sendable, Hashable {
        public var minimumWidth: Int?
        public var minimumHeight: Int?
        public var maximumWidth: Int?
        public var maximumHeight: Int?

        public init(minimumWidth: Int? = nil, minimumHeight: Int? = nil, maximumWidth: Int? = nil, maximumHeight: Int? = nil) {
            self.minimumWidth = minimumWidth
            self.minimumHeight = minimumHeight
            self.maximumWidth = maximumWidth
            self.maximumHeight = maximumHeight
        }
    }

    public init(exact: [AdSize] = [], ratios: [Ratio] = [], range: Range? = nil, acceptsAny: Bool = false) {
        self.exact = exact
        self.ratios = ratios
        self.range = range
        self.acceptsAny = acceptsAny
    }
}

/// `imp.video` or `imp.audio` (OpenRTB 2.6 §3.2.7, §3.2.8), an AdCOM `VideoPlacement` / `AudioPlacement`, or a Native
/// request's `video` asset. Durations in seconds, bit rates in kbps.
public struct StreamTerms: Sendable, Hashable {
    public var blockedAttributes: RequestTerm<[Int]>?
    public var mimes: RequestTerm<[String]>?
    /// `protocols`, AdCOM `ctype`: one numbering (AdCOM "Creative Subtypes – Audio/Video").
    public var protocols: RequestTerm<[Int]>?
    public var minimumDuration: RequestTerm<Int>?
    public var maximumDuration: RequestTerm<Int>?
    /// `maxextended`: -1 without limit, 0 not allowed, else the seconds allowed past `maxduration`.
    public var maximumExtension: Int?
    /// `rqddurs`: the only durations accepted.
    public var requiredDurations: RequestTerm<[Int]>?
    /// The player's `w` / `h`.
    public var size: RequestTerm<AdSize>?
    /// 1 linear, 2 non-linear.
    public var linearity: RequestTerm<Int>?
    public var skip: RequestTerm<Bool>?
    public var apis: RequestTerm<[Int]>?
    public var minimumBitrate: RequestTerm<Int>?
    public var maximumBitrate: RequestTerm<Int>?
    /// 1 streaming, 2 progressive, 3 download.
    public var delivery: RequestTerm<[Int]>?
    /// 1 static, 2 HTML, 3 iframe.
    public var companionTypes: RequestTerm<[Int]>?
    public var boxingAllowed: RequestTerm<Bool>?
    public var maximumSequence: RequestTerm<Int>?
    public var podDuration: RequestTerm<Int>?
    public var slotInPod: RequestTerm<Int>?
    /// `mincpmpersec`: the floor of a pod's dynamic part, per second of the creative.
    public var minimumCPMPerSecond: RequestTerm<Double>?

    public init() {}
}

/// What the Native request (or AdCOM `nativefmt`) accepts beyond its assets' kinds and lengths.
public struct NativeTerms: Sendable, Hashable {
    /// `img`, by asset id.
    public var images: [Int: RequestTerm<ImageSize>]
    /// `video`, by asset id.
    public var videos: [Int: StreamTerms]
    /// `eventtrackers`: the methods accepted, by event type.
    public var eventTrackers: RequestTerm<[Int: Set<Int>]>?
    public var privacy: RequestTerm<Bool>?
    public var assetsURLSupport: RequestTerm<Bool>?
    public var dcoURLSupport: RequestTerm<Bool>?

    /// Native 1.2 §4.4: `w` / `h` alone are exact; `wmin` / `hmin` are minimums.
    public struct ImageSize: Sendable, Hashable {
        public var width: Int?
        public var height: Int?
        public var minimumWidth: Int?
        public var minimumHeight: Int?

        public init(width: Int? = nil, height: Int? = nil, minimumWidth: Int? = nil, minimumHeight: Int? = nil) {
            self.width = width
            self.height = height
            self.minimumWidth = minimumWidth
            self.minimumHeight = minimumHeight
        }
    }

    public init(images: [Int: RequestTerm<ImageSize>] = [:], videos: [Int: StreamTerms] = [:]) {
        self.images = images
        self.videos = videos
    }
}

// MARK: - DSA

/// One party of a DSA `transparency` list: its domain and the user parameters it applied (1 profiling, 2 basic
/// advertising, 3 precise geolocation).
public struct DSATransparency: Sendable, Hashable {
    public var domain: String
    public var parameters: [Int]

    public init(domain: String, parameters: [Int] = []) {
        self.domain = domain
        self.parameters = parameters
    }
}

/// The request's `regs.ext.dsa`, or `regs.dsa` (IAB Tech Lab OpenRTB community extension "DSA Transparency").
public struct RequestDSA: Sendable, Hashable {
    public var path: String
    /// `dsarequired`: 0 not required, 1 supported, 2 required, 3 required and the publisher is an online platform.
    public var required: Int?
    /// `pubrender`: 0 the publisher cannot render it, 1 could, 2 will.
    public var publisherRender: Int?
    /// `datatopub`: 0 do not send transparency data, 1 optional, 2 send it.
    public var dataToPublisher: Int?
    public var transparency: [DSATransparency]

    public init(path: String, required: Int? = nil, publisherRender: Int? = nil, dataToPublisher: Int? = nil,
                transparency: [DSATransparency] = []) {
        self.path = path
        self.required = required
        self.publisherRender = publisherRender
        self.dataToPublisher = dataToPublisher
        self.transparency = transparency
    }
}

/// The bid's `ext.dsa`.
public struct BidDSA: Sendable, Hashable {
    /// On whose behalf the ad is shown, and who paid for it (at most 100 characters each).
    public var behalf: String?
    public var paid: String?
    /// 0 the buyer does not render the DSA information, 1 it does.
    public var adRender: Int?
    public var transparency: [DSATransparency]

    public init(behalf: String? = nil, paid: String? = nil, adRender: Int? = nil, transparency: [DSATransparency] = []) {
        self.behalf = behalf
        self.paid = paid
        self.adRender = adRender
        self.transparency = transparency
    }
}

// MARK: - Bid

/// What a bid declares about its ad, beyond what rendering needs (OpenRTB 2.6 §4.2.3; AdCOM Ad, Display, Video, Audio).
public struct BidDeclaration: Sendable, Hashable {
    public var categories: [String]
    public var categoryTaxonomy: Int?
    public var attributes: [Int]
    /// `apis`, or the older `api`; AdCOM `api`.
    public var apis: [Int]
    /// 2.x `protocol`; AdCOM `video.ctype`, `audio.ctype`.
    public var streamSubtype: Int?
    /// AdCOM `display.ctype`.
    public var displaySubtype: Int?
    /// `dur`: seconds.
    public var duration: Int?
    public var slotInPod: Int?
    public var language: String?
    public var languageTag: String?
    /// AdCOM `mime`.
    public var mimes: [String]
    /// `w` / `h` as the bid gives them (`AdCandidate.size` falls back to the impression's).
    public var size: AdSize?
    /// `wratio` / `hratio`.
    public var ratio: AdSize?
    /// `seatbid.ext`.
    public var seatExt: JSONValue?
    public var dsa: BidDSA?

    public init(categories: [String] = [], categoryTaxonomy: Int? = nil, attributes: [Int] = [], apis: [Int] = [], streamSubtype: Int? = nil,
                displaySubtype: Int? = nil, duration: Int? = nil, slotInPod: Int? = nil, language: String? = nil, languageTag: String? = nil,
                mimes: [String] = [], size: AdSize? = nil, ratio: AdSize? = nil, seatExt: JSONValue? = nil, dsa: BidDSA? = nil) {
        self.categories = categories
        self.categoryTaxonomy = categoryTaxonomy
        self.attributes = attributes
        self.apis = apis
        self.streamSubtype = streamSubtype
        self.displaySubtype = displaySubtype
        self.duration = duration
        self.slotInPod = slotInPod
        self.language = language
        self.languageTag = languageTag
        self.mimes = mimes
        self.size = size
        self.ratio = ratio
        self.seatExt = seatExt
        self.dsa = dsa
    }
}
