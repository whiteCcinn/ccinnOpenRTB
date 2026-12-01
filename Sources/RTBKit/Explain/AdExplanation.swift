import Foundation

/// What kind of ad is on the device, taught for this very ad: a title and a line in plain words, how one can tell, what
/// happens on the phone, when money changes hands, and the words it uses. Plain text; `` `code` `` marks protocol names.
public struct AdExplanation: Sendable, Hashable {
    /// What the title's icon shows.
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case nothing, preparing
        case banner, richMedia, image, native, video, pod, audio, interstitial, rewarded, tv
        case noBid, lost, waitsForWinNotice, notShown
    }

    public var kind: Kind
    /// What a person would say: "Rewarded video".
    public var title: String
    /// The same for a narrow place: "Rewarded".
    public var shortTitle: String
    /// One line in plain words.
    public var summary: String
    /// "How you can tell": what the pasted text says.
    public var evidence: [AdEvidence]
    /// What nothing said, so the simulator assumed it: it can be wrong.
    public var assumptions: [String]
    /// "What happens on the phone", in order.
    public var steps: [String]
    /// What the device is called there: "phone", "tablet", "TV".
    public var deviceNoun: String
    /// "When money changes hands", in order.
    public var money: [AdMoneyMoment]
    /// Where a specification leaves it to the exchange.
    public var warnings: [String]
    /// "Words to know": only the ones this ad uses.
    public var terms: [AdTerm]
    /// What is missing when there is no ad.
    public var missing: [String]

    public init(kind: Kind, title: String, shortTitle: String? = nil, summary: String, evidence: [AdEvidence] = [], assumptions: [String] = [],
                steps: [String] = [], deviceNoun: String = "phone", money: [AdMoneyMoment] = [], warnings: [String] = [], terms: [AdTerm] = [], missing: [String] = []) {
        self.kind = kind
        self.title = title
        self.shortTitle = shortTitle ?? title
        self.summary = summary
        self.evidence = evidence
        self.assumptions = assumptions
        self.steps = steps
        self.deviceNoun = deviceNoun
        self.money = money
        self.warnings = warnings
        self.terms = terms
        self.missing = missing
    }
}

/// What is written at one place.
public struct AdQuote: Sendable, Hashable {
    /// `seatbid[0].bid[0].mtype`. Empty: `value` is a piece of the markup, or a choice made in the simulator.
    public var path: String
    public var value: String

    public init(path: String = "", value: String) {
        self.path = path
        self.value = value
    }

    /// As one reads it: `imp[0].rwdd = 1`, `<VAST version="4.2">`.
    public var code: String { path.isEmpty ? value : path + " = " + value }
}

/// Something that says what the ad is, and what it says in plain words.
public struct AdEvidence: Sendable, Hashable {
    public enum Origin: String, Sendable, Hashable, CaseIterable {
        case response, request, markup, simulator
    }

    public var origin: Origin
    public var quotes: [AdQuote]
    public var meaning: String

    public init(_ origin: Origin, _ quotes: [AdQuote], _ meaning: String) {
        self.origin = origin
        self.quotes = quotes
        self.meaning = meaning
    }

    public init(_ origin: Origin, path: String = "", value: String, _ meaning: String) {
        self.init(origin, [AdQuote(path: path, value: value)], meaning)
    }

    public var code: String { quotes.map(\.code).joined(separator: "\n") }
}

/// A moment of the ad's life that a tracker or notice counts.
public struct AdMoneyMoment: Sendable, Hashable {
    /// "First frame of the video".
    public var moment: String
    /// "The exchange calls `burl` …".
    public var effect: String

    public init(_ moment: String, _ effect: String) {
        self.moment = moment
        self.effect = effect
    }
}

/// A word of the trade.
public struct AdTerm: Sendable, Hashable {
    public var name: String
    public var text: String
    /// Where it is specified: "OpenRTB 2.6 §4.2.3".
    public var reference: String?

    public init(_ name: String, _ text: String, _ reference: String? = nil) {
        self.name = name
        self.text = text
        self.reference = reference
    }
}
