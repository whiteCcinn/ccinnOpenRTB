import Foundation

/// How long an ad has been on screen (pure): it counts while it runs and stands still while the ad is covered, not shown
/// yet or asking a question, as an SDK's close and reward timers do.
struct AdTimer: Equatable, Sendable {
    private var counted: TimeInterval = 0
    private var runningSince: Date?

    var isRunning: Bool { runningSince != nil }

    mutating func setRunning(_ running: Bool, at now: Date) {
        guard running != isRunning else { return }
        counted = elapsed(at: now)
        runningSince = running ? now : nil
    }

    /// Seconds counted by `now`; a clock set back takes nothing away.
    func elapsed(at now: Date) -> TimeInterval {
        counted + max(0, runningSince.map { now.timeIntervalSince($0) } ?? 0)
    }
}
