import CcinnOpenRTBKit
import Foundation
import RTBKit

/// One row of the session's timeline (the Log tab).
struct LifecycleLogEntry: Identifiable, Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        /// Fired; `requests` requests were dispatched.
        case fired(requests: Int)
        case alreadyFired
        case contradictsOutcome
        case ignored(String)
        /// Something that happened and fires nothing.
        case note
        /// The render failed, and why.
        case notRendered(String)
        /// The render waits for the user, and for what.
        case waiting(String)
    }

    /// Requests kept per row; the outcome counts them all.
    static let requestLimit = 200
    /// The origin of a change of the session around the ad: its mode, its device.
    static let modeOrigin = "mode"
    static let manualOrigin = "manual"

    let id: Int
    /// The play it belongs to; `nil` before any.
    let playID: Int?
    let time: Date
    /// Seconds since its play's render; `nil` before any play.
    let offset: Double?
    let label: String
    /// Who said so: "renderer", "manual", "viewability", "exchange", "device", "mode", …
    let origin: String
    let event: AdLifecycleEvent?
    /// Why it happened.
    let why: String?
    /// The session's mode then.
    let mode: SessionMode
    var outcome: Outcome
    /// What it produced, as recorded when it fired (at most `requestLimit`); the monitor has their later state.
    var requests: [NetworkEntry] = []

    /// A separator between rows, not an event of the ad.
    var isSeparator: Bool { outcome == .note && origin == Self.modeOrigin }
}
