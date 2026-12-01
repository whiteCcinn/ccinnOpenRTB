import Foundation

/// The Prebid tab's words, as plain values (tested without views).
enum PrebidPresentation {
    /// How to start, before there is an ad unit.
    static let setupFacts = [
        PaneFact(symbol: "person.2", title: "Bidders", text: "Any bid adapter of the chosen Prebid.js release, with the params its documentation names."),
        PaneFact(symbol: "rectangle.dashed", title: "Sizes", text: "300x250, 320x50 …, or the player’s size for video."),
        PaneFact(symbol: "play.fill", title: "Run Auction", text: "Loads the page with Prebid.js on the device and asks every bidder once."),
    ]

    static let exampleNote = "The example is Prebid’s public AppNexus test placement: running it asks AppNexus."

    enum Result: CaseIterable, Sendable {
        case bids, timeline, syncs, log

        var symbol: String {
            switch self {
            case .bids: "hammer"
            case .timeline: "clock"
            case .syncs: "link"
            case .log: "text.alignleft"
            }
        }

        /// Before a run.
        var title: String {
            switch self {
            case .bids: "No auction yet"
            case .timeline: "Nothing has happened yet"
            case .syncs: "No user syncs yet"
            case .log: "Nothing logged yet"
            }
        }

        var text: String {
            switch self {
            case .bids: "Each bid appears here with its bidder, price, size and format. Render shows one on the device."
            case .timeline: "Prebid’s events with their times: each bidder’s request, response, no-bid and timeout."
            case .syncs: "The user syncs the adapters ask for are listed here, not loaded. The Sync tab can run one."
            case .log: "Prebid’s warnings, such as invalid params, and the answers the browser’s CORS rules keep from the page."
            }
        }

        /// After a run that had none.
        var emptyTitle: String {
            switch self {
            case .bids: "No bids"
            case .timeline: "Nothing happened"
            case .syncs: "No user syncs"
            case .log: "Nothing logged"
            }
        }

        var emptyText: String {
            switch self {
            case .bids: "The Timeline has each bidder’s no-bid or timeout; the Log has invalid params and refused answers."
            case .timeline: "The page reported no event. The Network window has the requests it made."
            case .syncs: "No adapter asked for a user sync. Consent and the bidders’ own settings decide whether they do."
            case .log: "Prebid.js had no warning, and the browser’s rules refused no answer."
            }
        }
    }
}
