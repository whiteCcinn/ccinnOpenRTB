import Foundation

/// What an HTML creative's text shows of itself.
struct HTMLCreativeTraits: Hashable {
    /// The tag that asks for `mraid.js`, as written.
    var mraidScript: String?
    /// The first call of the MRAID API, as written: `mraid.open(`.
    var mraidCall: String?
    /// It names Open Measurement.
    var namesOMID: Bool

    var isMRAID: Bool { mraidScript != nil || mraidCall != nil }

    static let longestTag = 80

    init(_ markup: String) {
        mraidScript = Self.tag(around: "mraid.js", in: markup)
        mraidCall = markup.range(of: #"\bmraid\.[A-Za-z]+ ?\("#, options: .regularExpression).map { String(markup[$0]) }
        namesOMID = markup.range(of: "omid", options: .caseInsensitive) != nil
    }

    /// The tag `text` is in; `text` itself when it is in none, or in a very long one.
    private static func tag(around text: String, in markup: String) -> String? {
        guard let found = markup.range(of: text, options: .caseInsensitive) else { return nil }
        guard let open = markup[..<found.lowerBound].lastIndex(of: "<"),
              let close = markup[found.upperBound...].firstIndex(of: ">"),
              markup[found.upperBound..<close].firstIndex(of: "<") == nil,
              markup.distance(from: open, to: close) < longestTag else { return String(markup[found]) }
        return String(markup[open...close])
    }
}

/// The facts an explanation of a shown ad is made from.
struct AdFacts {
    /// What is drawn.
    enum Media: Hashable {
        case html(HTMLCreativeTraits)
        case image
        /// `video`: one of its parts is a video.
        case native(video: Bool)
        case video
        case audio

        var isPlayed: Bool { self == .video || self == .audio }
        var isMRAID: Bool {
            if case let .html(traits) = self { return traits.isMRAID }
            return false
        }
    }

    let input: AdExplanationInput
    let bid: ExplainedBid
    let documents: AdDocuments
    let media: Media

    var presentation: AdPresentation { input.presentation }
    var slot: AdPresentation.Slot { presentation.slot }
    var rules: AdPresentation.Rules { presentation.rules }
    var candidate: AdCandidate { bid.candidate }
    var impression: BidRequestSummary.Impression? { bid.impression }

    init?(_ input: AdExplanationInput, bid: ExplainedBid) {
        guard let media = Self.media(of: bid, isAudio: input.presentation.isAudio) else { return nil }
        self.input = input
        self.bid = bid
        self.media = media
        documents = AdDocuments(input, bid: bid)
    }

    private static func media(of bid: ExplainedBid, isAudio: Bool) -> Media? {
        switch bid.deviceMarkup ?? bid.candidate.markup {
        case let .html(markup): .html(HTMLCreativeTraits(markup))
        case .image: .image
        case .native: .native(video: bid.native?.assets.contains { $0.vastSource != nil } ?? false)
        case .vast: isAudio ? .audio : .video
        case .none: nil
        }
    }

    // MARK: VAST

    var vastAds: [ResolvedVASTAd] { bid.vast?.ads ?? [] }
    /// The ads that play, with their place in the VAST.
    var playedAds: [(index: Int, ad: AdPresentation.PlayerAd)] {
        presentation.ads.enumerated().filter { $0.element.error == nil }.map { (index: $0.offset, ad: $0.element) }
    }

    var isPod: Bool { vastAds.count > 1 }
    /// Documents the player followed before the one with the ad.
    var wrapperCount: Int { vastAds.map { $0.origin.count - 1 }.max().map { max(0, $0) } ?? 0 }
    /// The declared durations of the ads that play, added up; `nil` when one has none.
    var totalDuration: Double? {
        let durations = playedAds.map(\.ad.duration)
        return durations.contains(nil) || durations.isEmpty ? nil : durations.compactMap { $0 }.reduce(0, +)
    }

    /// Why nothing of the VAST plays; `nil` when something does (or the bid is no VAST).
    var unplayable: VASTErrorCode?? {
        guard media.isPlayed else { return nil }
        guard !vastAds.isEmpty else { return .some(bid.vast?.failure) }
        return playedAds.isEmpty ? .some(presentation.ads.lazy.compactMap(\.error).first) : nil
    }

    /// The version the VAST the bid carries declares.
    var vastVersion: String? { bid.vast?.chain.first?.document?.version }

    // MARK: Trackers

    /// The trackers `event` fires, as the simulator plans them (nothing is sent by planning).
    func trackers(_ event: AdLifecycleEvent) -> [TrackerRequest] {
        let options = TrackingPlan.Options(exchangeSendsWinNotice: presentation.sendsWinNotice && !bid.markupFromWinNotice,
                                           runsOMIDVerifications: presentation.openMeasurement)
        var context = MacroContext()
        context.device = presentation.device
        return TrackingPlan.requests(for: event, candidate: candidate, native: bid.native, vast: bid.native == nil ? bid.vast : bid.nativeVideo,
                                     context: context, options: options)
    }

    func count(_ event: AdLifecycleEvent, _ categories: TrackerCategory...) -> Int {
        trackers(event).count { categories.contains($0.category) }
    }
}

/// Numbers as the explanation writes them.
enum AdWording {
    /// "5 s", "7.5 s", "25 s".
    static func seconds(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "0 s" }
        let clamped = min(value, 1e9)
        return number((clamped * 10).rounded() / 10) + " s"
    }

    static func percent(_ fraction: Double) -> String {
        guard fraction.isFinite else { return "0 %" }
        return number((min(1, max(0, fraction)) * 100).rounded()) + " %"
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e12 ? String(Int(value)) : String(value)
    }

    static func size(_ size: AdSize) -> String { "\(size.width)×\(size.height)" }

    /// "1 URL", "3 URLs".
    static func count(_ value: Int, _ noun: String) -> String { value == 1 ? "1 \(noun)" : "\(value) \(noun)s" }

    /// "a, b and c".
    static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        return items.count == 1 ? last : items.dropLast().joined(separator: ", ") + " and " + last
    }

    /// A money amount without a locale, to the millionth: 0.0085, 8.5, 2.
    static func amount(_ value: Double) -> String {
        guard value.isFinite, abs(value) < 1e12 else { return "0" }
        var text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
        while text.hasSuffix("0") { text.removeLast() }
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    /// Text from the pasted input inside a sentence: short, on one line, and without the mark of code.
    static func quoted(_ text: String, limit: Int = 60) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").replacingOccurrences(of: "`", with: "'")
        return line.count > limit ? line.prefix(limit) + "…" : line
    }
}
