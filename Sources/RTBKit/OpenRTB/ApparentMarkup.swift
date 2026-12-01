import Foundation

/// What a piece of markup plainly is, by its own text: a VAST document, a Native response object, or HTML. The bid's
/// `mtype`, its impression or its AdCOM media may say otherwise; the bid is still rendered as it says, and the user may
/// choose to read it as what it is (`AdCandidate.read(as:)`).
public enum ApparentMarkup: String, Sendable, Hashable, CaseIterable {
    case vast, native, html

    /// "VAST", "Native", "HTML".
    public var title: String {
        switch self {
        case .vast: "VAST"
        case .native: "Native"
        case .html: "HTML"
        }
    }

    /// What `markup` plainly is when it is not what its case says; `nil` when they agree, or it cannot be told.
    static func contradicting(_ markup: AdMarkup, sniffed: MarkupSniffer.Kind) -> ApparentMarkup? {
        let declared: ApparentMarkup
        let text: String
        switch markup {
        case let .html(adm): (declared, text) = (.html, adm)
        case let .native(adm): (declared, text) = (.native, adm)
        case let .vast(.xml(adm)): (declared, text) = (.vast, adm)
        case .vast(.url), .image, .none: return nil
        }
        let apparent: ApparentMarkup? = switch sniffed {
        case .vast: .vast
        case .native: .native
        case .html: MarkupSniffer.isPlainlyHTML(text) ? .html : nil
        case .url: nil
        }
        return apparent == declared ? nil : apparent
    }
}

extension AdCandidate {
    /// This bid with its inline markup read as `reading`, whatever the bid says: the format the reading renders as, and
    /// the same markup text. The bid itself when its markup is not inline text.
    public func read(as reading: ApparentMarkup) -> AdCandidate {
        let text: String
        switch markup {
        case let .html(adm), let .native(adm), let .vast(.xml(adm)): text = adm
        case .vast(.url), .image, .none: return self
        }
        var candidate = self
        switch reading {
        case .vast:
            candidate.markup = .vast(.xml(text))
            if format != .video, format != .audio { candidate.format = MarkupSniffer.vastLooksAudioOnly(text) ? .audio : .video }
        case .native:
            candidate.markup = .native(text)
            candidate.format = .native
        case .html:
            candidate.markup = .html(text)
            candidate.format = .banner
        }
        return candidate
    }
}
