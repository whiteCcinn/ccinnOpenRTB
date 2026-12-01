import CcinnOpenRTBKit
import SwiftUI

/// Where a button that sends something sends it, in the session's mode, in words (pure). What the Client, Sync and Prebid
/// tabs send is asked for by the user, so Simulated mode sends it like Real does; only Offline holds it back
/// (`DispatchPolicy`: `.bidRequest`, `.userSync`).
struct SendNotice: Equatable {
    enum Effect: Equatable {
        case sends, recordsOnly
    }

    /// Typed text (a host, a bidder) is a part of its own: shown as it is, never read as markup.
    struct Part: Equatable {
        var text: String
        var isStrong = false
    }

    var effect: Effect
    var parts: [Part]

    var text: String { parts.map(\.text).joined() }

    /// The Client's Send.
    static func client(url: String, redirects: RedirectPolicy, mode: SessionMode) -> SendNotice {
        let host = host(of: url)
        guard mode != .offline else { return offline("The request is", to: host) }
        let onwards = redirects == .all ? ", and to wherever it redirects" : ""
        return sends([Part(text: "Send makes a real request to "), host ?? Part(text: "the endpoint you enter"), Part(text: onwards)],
                     what: "it is not a tracker", mode: mode)
    }

    /// The Sync tab's Run.
    static func sync(startURL: String, mode: SessionMode) -> SendNotice {
        let host = host(of: startURL)
        guard mode != .offline else { return offline("The sync is", to: host) }
        return sends([Part(text: "Run makes real requests to "), host ?? Part(text: "the start URL"), Part(text: " and every host it redirects to")],
                     what: "a sync is not a tracker", mode: mode)
    }

    /// The Prebid tab's Run Auction.
    static func prebid(bidders: [String], mode: SessionMode) -> SendNotice {
        guard mode != .offline else { return offline("The bid requests are", to: nil) }
        return sends([Part(text: "Run Auction sends real bid requests to the servers of ")] + list(bidders), what: "they are not trackers", mode: mode)
    }

    // MARK: Words

    private static func sends(_ parts: [Part], what: String, mode: SessionMode) -> SendNotice {
        SendNotice(effect: .sends, parts: parts + [Part(text: mode == .simulated ? ", in Simulated too: \(what)." : ".")])
    }

    private static func offline(_ subject: String, to host: Part?) -> SendNotice {
        SendNotice(effect: .recordsOnly, parts: [Part(text: "Offline: nothing is sent")] + (host.map { [Part(text: " to "), $0] } ?? [])
            + [Part(text: ". \(subject) recorded in the Network log.")])
    }

    private static let nameLimit = 120
    private static let namedBidders = 4

    private static func strong(_ text: String) -> Part { Part(text: String(text.prefix(nameLimit)), isStrong: true) }

    /// The host of the URL as the request is made: the host named is the host asked.
    private static func host(of url: String) -> Part? {
        guard let url = URLText.requestURL(url), ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host, !host.isEmpty else { return nil }
        return strong(host.lowercased())
    }

    /// `a`, `a and b`, `a, b, c and 3 more`.
    private static func list(_ bidders: [String]) -> [Part] {
        var unique: [String] = []
        for bidder in bidders where !unique.contains(bidder) { unique.append(bidder) }
        guard !unique.isEmpty else { return [Part(text: "the bidders you add")] }
        let others = unique.count > namedBidders ? unique.count - namedBidders + 1 : 0
        let named = unique.prefix(others > 0 ? namedBidders - 1 : namedBidders).map(strong)
        let names = named + (others > 0 ? [Part(text: "\(others) more")] : [])
        return names.enumerated().flatMap { index, name -> [Part] in
            let separator = index == 0 ? "" : index == names.count - 1 ? " and " : ", "
            return [Part(text: separator), name]
        }
    }
}

/// The notice beside the button it is about.
struct SendNoticeLine: View {
    let notice: SendNotice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: notice.effect == .sends ? "network" : "wifi.slash")
                .foregroundStyle(notice.effect == .sends ? Theme.accent : .secondary)
                .accessibilityHidden(true)
            notice.parts.reduce(Text("")) { text, part in
                text + (part.isStrong ? Text(verbatim: part.text).fontWeight(.semibold).foregroundStyle(.primary) : Text(verbatim: part.text))
            }
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
