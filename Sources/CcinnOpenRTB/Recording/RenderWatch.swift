import Foundation
import RTBKit

/// What a session says about the ad on its device, for "Record a Render".
struct RenderSnapshot: Equatable {
    enum Ad: Equatable {
        /// Nothing rendered yet, or it is being prepared.
        case none
        /// Nothing will come: no bid, a failure, a lost bid, Real mode needed.
        case notShown
        case onDevice
    }

    var generation = 0
    var ad = Ad.none
    /// The full-screen ad was closed.
    var isClosed = false
    /// Every video of the ad was played to its end or skipped, or none could be played.
    var hasPlayedOut = false
    /// Neither a video nor full screen: it never ends by itself.
    var staysOnDevice = false
    /// A click-through covers the app.
    var isCovered = false
}

extension RenderSnapshot {
    @MainActor
    init(_ session: AdSession) {
        generation = session.generation
        switch session.phase {
        case .idle, .preparing: ad = .none
        case .ready: ad = .onDevice
        case .noBid, .needsRealMode, .failed, .lost: ad = .notShown
        }
        isClosed = session.isDismissed
        isCovered = session.foreground != nil
        staysOnDevice = !session.isVAST && !session.placement.isFullScreen
        if session.isVAST, let count = session.prepared?.vast?.ads.count {
            let fired = session.timeline.currentPlay?.progress.fired ?? [:]
            hasPlayedOut = count == 0 || (0..<count).allSatisfy { Self.isOver(adIndex: $0, fired: fired) }
        }
    }

    private static func isOver(adIndex: Int, fired: [AdLifecycleEvent: Int]) -> Bool {
        fired.keys.contains { event in
            switch event {
            case .video(.complete, adIndex), .video(.skip, adIndex), .error(_, adIndex): true
            default: false
            }
        }
    }
}

/// Decides when the recording of a render ends: a moment after the ad was closed or has played out; for an ad that stays
/// on the device, once nothing was done to it for a while. A touch (an end card tapped) or a page over the app puts it off.
struct RenderWatch {
    /// After an ad was closed, or could not be shown.
    static let momentAfterClose = 1.5
    /// After a video's end: its last frame or end card shows.
    static let momentAfterEnd = 3.0
    /// Without a touch, for an ad that stays.
    static let quietTime = 15.0

    /// The generation when it was started; a render makes a newer one.
    let startGeneration: Int
    private var since: (reason: Reason, time: Double)?

    private enum Reason: Equatable {
        case closed, notShown, playedOut, quiet
    }

    init(startGeneration: Int) {
        self.startGeneration = startGeneration
    }

    /// - Parameter lastTouch: when the device was last touched, on `time`'s clock.
    mutating func shouldStop(_ snapshot: RenderSnapshot, lastTouch: Double?, at time: Double) -> Bool {
        guard snapshot.generation != startGeneration, let reason = reason(for: snapshot) else {
            since = nil
            return false
        }
        if since?.reason != reason { since = (reason, time) }
        guard let since else { return false }
        switch reason {
        case .closed, .notShown: return time - since.time >= Self.momentAfterClose
        case .playedOut: return time - max(since.time, lastTouch ?? 0) >= Self.momentAfterEnd
        case .quiet: return time - max(since.time, lastTouch ?? 0) >= Self.quietTime
        }
    }

    private func reason(for snapshot: RenderSnapshot) -> Reason? {
        if snapshot.ad == .notShown { return .notShown }
        guard snapshot.ad == .onDevice, !snapshot.isCovered else { return nil }
        if snapshot.isClosed { return .closed }
        if snapshot.hasPlayedOut { return .playedOut }
        return snapshot.staysOnDevice ? .quiet : nil
    }
}
