import Foundation
import RTBKit

/// One play of an auction in the session's timeline: a render (or a Lose) of a bid on a device and placement.
struct TimelinePlay: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case render, lose
    }

    let id: Int
    let kind: Kind
    /// `nil`: there was no bid to render.
    let candidateID: String?
    /// 0: the auction's first play (`AuctionReplays`).
    let replay: Int
    let deviceName: String
    let placement: Placement
    /// The mode it started in; later changes are rows.
    let mode: SessionMode
    let startedAt: Date
    /// Seconds from its start to its end (another play, Reset); `nil`: on the device.
    var endedAfter: Double?
    /// What the ad can produce; `nil` until it is known.
    var catalogue: ExpectedEvents.Catalogue?
    /// What happened; once it ended, all that ever did.
    var progress: ExpectedEvents.Progress
    /// How far an ended play got; `nil`: still going, or not known yet.
    var endedSummary: ExpectedEvents.Summary?
    /// Rows the log no longer keeps.
    var droppedRows = 0

    var title: String {
        if kind == .lose { return replay > 0 ? "Lost · replay \(replay)" : "Lost" }
        guard candidateID != nil else { return "Nothing to render" }
        return replay > 0 ? "Replay \(replay)" : "First play"
    }

    /// `bid 0.0 · Pixel 8 · Interstitial · Simulated`.
    var subtitle: String {
        [candidateID.map { "bid " + $0 }, deviceName, placement.rawValue, mode.title].compactMap { $0 }.joined(separator: " · ")
    }
}
