import Foundation

extension ExpectedEvents {
    /// What has happened in a play so far.
    public struct Progress: Sendable, Hashable {
        public enum Stage: Sendable, Hashable {
            /// Fetching or resolving the markup.
            case preparing
            case onDevice
            /// Held until the user decides (a win notice that delivers the markup needs Real mode).
            case waiting(String)
            case notRendered(String)
            case lost
        }

        public struct Playback: Sendable, Hashable {
            public var playhead: Double
            public var duration: Double?
            public var isPlaying: Bool

            public init(playhead: Double, duration: Double? = nil, isPlaying: Bool) {
                self.playhead = playhead
                self.duration = duration
                self.isPlaying = isPlaying
            }
        }

        public var stage: Stage
        /// The ad is off the device: another play, or Reset.
        public var hasEnded: Bool
        /// How often each event fired.
        public var fired: [AdLifecycleEvent: Int]
        /// The last playback state of each pod ad.
        public var playback: [Int: Playback]
        /// 0…1 of the ad in view.
        public var fractionInView: Double
        /// What covers the publisher app (a click-through opened it), by name.
        public var coveredBy: String?
        /// The ad has loaded, and its impression waits for it to be in view.
        public var holdsImpression: Bool

        public init(stage: Stage = .preparing, hasEnded: Bool = false, fired: [AdLifecycleEvent: Int] = [:], playback: [Int: Playback] = [:],
                    fractionInView: Double = 1, coveredBy: String? = nil, holdsImpression: Bool = false) {
            self.holdsImpression = holdsImpression
            self.stage = stage
            self.hasEnded = hasEnded
            self.fired = fired
            self.playback = playback
            self.fractionInView = fractionInView
            self.coveredBy = coveredBy
        }

        /// How often `event` fired; an error or loss counts whatever its code, a verification whatever its reason (one expected
        /// event stands for all of them).
        public func count(of event: AdLifecycleEvent) -> Int {
            switch event {
            case let .error(_, adIndex):
                fired.reduce(0) { total, entry in
                    if case .error(_, adIndex) = entry.key { total + entry.value } else { total }
                }
            case .loss:
                fired.reduce(0) { total, entry in
                    if case .loss = entry.key { total + entry.value } else { total }
                }
            case let .verificationNotExecuted(adIndex, verificationIndex, _):
                fired.reduce(0) { total, entry in
                    if case .verificationNotExecuted(adIndex, verificationIndex, _) = entry.key { total + entry.value } else { total }
                }
            default:
                fired[event] ?? 0
            }
        }
    }

    public enum State: Sendable, Hashable {
        case fired(times: Int)
        /// When it will happen.
        case notYet(String)
        /// Why it cannot.
        case notApplicable(String)
        /// What holds it back.
        case blocked(String)
    }

    /// The events that happen by themselves and send something. `expected` is all of them: `fired` + `notYet` + `blocked`.
    public struct Summary: Sendable, Hashable {
        public var fired = 0
        public var notYet = 0
        public var blocked = 0

        public init(fired: Int = 0, notYet: Int = 0, blocked: Int = 0) {
            self.fired = fired
            self.notYet = notYet
            self.blocked = blocked
        }

        public var expected: Int { fired + notYet + blocked }
    }

    public static func summary(of events: [ExpectedEvent], in progress: Progress) -> Summary {
        var summary = Summary()
        for event in events where event.trigger == .automatic && event.requestCount > 0 {
            switch state(of: event, in: progress) {
            case .fired: summary.fired += 1
            case .notYet: summary.notYet += 1
            case .blocked: summary.blocked += 1
            case .notApplicable: break
            }
        }
        return summary
    }

    public static func state(of expected: ExpectedEvent, in progress: Progress) -> State {
        let times = expected.aliases.reduce(expected.event.map(progress.count(of:)) ?? 0) { $0 + progress.count(of: $1) }
        if times > 0 { return .fired(times: times) }
        if let reason = impossible(expected, in: progress) { return .notApplicable(reason) }
        if progress.hasEnded, expected.trigger != .automatic { return .notApplicable("it did not happen in this play") }
        if let reason = heldBack(expected, in: progress) { return .blocked(reason) }
        if progress.hasEnded { return .blocked("the play ended first") }
        if let reason = outOfView(expected, in: progress) { return .blocked(reason) }
        return .notYet(when(expected, in: progress))
    }

    // MARK: Cannot happen

    private static func impossible(_ expected: ExpectedEvent, in progress: Progress) -> String? {
        if case let .never(reason) = expected.moment { return reason }
        if expected.requestCount == 0 { return nothingToSend(expected.event) }
        if progress.stage == .lost { return "the bid lost the auction" }
        switch expected.event {
        case let .videoViewability(.notViewable, adIndex)?:
            return progress.count(of: .videoViewability(.viewable, adIndex: adIndex)) > 0 ? "the ad was viewable" : nil
        case let .video(.progress(offset), adIndex)?:
            guard let length = duration(of: expected, in: progress), offset.seconds(inAdOf: length) > length else { return nil }
            return "at \(ExpectedEventText.time(of: offset, duration: length)): ad \(adIndex &+ 1) ends at \(ExpectedEventText.seconds(length))"
        case let .error(_, adIndex?)?:
            return progress.count(of: .video(.complete, adIndex: adIndex)) > 0 ? "the ad played to its end" : nil
        default:
            return nil
        }
    }

    private static func nothingToSend(_ event: AdLifecycleEvent?) -> String {
        switch event {
        case .won?: "the bid has no win notice"
        case .rendered?: "the bid has no billing notice or impression tracker"
        default: "no tracker in the ad asks for it"
        }
    }

    // MARK: Held back

    private static func heldBack(_ expected: ExpectedEvent, in progress: Progress) -> String? {
        switch progress.stage {
        case let .waiting(reason), let .notRendered(reason): return reason
        case .preparing, .onDevice, .lost: break
        }
        if progress.count(of: .closed) > 0 { return "the ad was closed" }
        if case let .videoViewability(.viewable, adIndex)? = expected.event,
           progress.count(of: .videoViewability(.notViewable, adIndex: adIndex)) > 0 {
            return "the ad ended before 2 s with 50 % in view"
        }
        guard let adIndex = expected.event?.vastAdIndex else { return nil }
        return adOver(expected, adIndex: adIndex, in: progress)
    }

    /// Why nothing more of VAST ad `adIndex` comes.
    private static func adOver(_ expected: ExpectedEvent, adIndex: Int, in progress: Progress) -> String? {
        let code = progress.fired.keys.lazy.compactMap { key -> VASTErrorCode? in
            if case .error(let code, adIndex) = key { code } else { nil }
        }.min { $0.rawValue < $1.rawValue }
        switch expected.event {
        case .companionView?, .companionClick?, .verificationNotExecuted?, .error?, nil:
            // An end card shows whatever became of the ad.
            return nil
        case .videoClick?:
            // The last frame of a skipped or finished ad stays clickable.
            return code.map { "the ad stopped with error \($0.rawValue)" }
        default:
            break
        }
        if progress.count(of: .video(.skip, adIndex: adIndex)) > 0 { return "the ad was skipped: the rest of it does not play" }
        if progress.count(of: .video(.closeLinear, adIndex: adIndex)) > 0 { return "the ad was closed" }
        if let code { return "the ad stopped with error \(code.rawValue)" }
        return progress.count(of: .video(.complete, adIndex: adIndex)) > 0 ? "the ad has ended" : nil
    }

    private static func outOfView(_ expected: ExpectedEvent, in progress: Progress) -> String? {
        if expected.event == .rendered, progress.holdsImpression {
            return progress.coveredBy.map { "the ad has loaded: \($0) covers it" }
                ?? "the ad has loaded, and nobody has seen it: it waits for the first of it in view"
        }
        guard case let .inView(percent, _, _) = expected.moment, progress.stage == .onDevice else { return nil }
        if let cover = progress.coveredBy { return "\(cover) covers the ad" }
        let fraction = progress.fractionInView.isFinite ? min(1, max(0, progress.fractionInView)) : 0
        // `ViewabilityTracker` takes 99.9 % for all of it.
        guard fraction < min(0.999, Double(percent) / 100) else { return nil }
        return "\(Int(fraction * 100)) % in view: it needs \(percent) %"
    }

    // MARK: Not yet

    private static func when(_ expected: ExpectedEvent, in progress: Progress) -> String {
        let length = duration(of: expected, in: progress)
        switch expected.moment {
        case .win: return "when the bid wins"
        case .mediaReady: return "when the media is ready"
        case .firstFrame: return "at the first frame"
        case let .rendered(text), let .shown(text), let .action(text), let .onlyIf(text), let .never(text): return text
        case let .inView(percent, seconds, adIndex):
            let playback = adIndex == nil ? "" : " of playback"
            return "after \(seconds) s\(playback) with \(percent) % in view" + pause(adIndex, in: progress)
        case let .playhead(offset):
            let end = length.map { " of \(ExpectedEventText.seconds($0))" } ?? ""
            return "at " + ExpectedEventText.time(of: offset, duration: length) + end + pause(expected.event?.vastAdIndex, in: progress)
        case .adEnd:
            return "at the end" + (length.map { " (\(ExpectedEventText.seconds($0)))" } ?? "") + pause(expected.event?.vastAdIndex, in: progress)
        }
    }

    private static func pause(_ adIndex: Int?, in progress: Progress) -> String {
        guard let adIndex, let playback = progress.playback[adIndex], !playback.isPlaying else { return "" }
        if let cover = progress.coveredBy { return "; paused while \(cover) covers the ad" }
        return "; paused at " + ExpectedEventText.seconds(playback.playhead)
    }

    /// The media's own duration once known, else the declared one.
    private static func duration(of expected: ExpectedEvent, in progress: Progress) -> Double? {
        let playing = expected.event?.vastAdIndex.flatMap { progress.playback[$0]?.duration }
        return (playing ?? expected.duration).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
}

/// How times are written in an event's when and why.
public enum ExpectedEventText {
    /// `7.5 s`, `3.75 s`, `15 s`.
    public static func seconds(_ value: Double) -> String {
        guard value.isFinite else { return "? s" }
        var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), min(1e9, max(0, value)))
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + " s"
    }

    /// `5 s`, or `50 % of the ad` while the duration is unknown.
    public static func time(of offset: VASTOffset, duration: Double?) -> String {
        if case let .percent(value) = offset {
            guard let duration, duration.isFinite, duration > 0 else {
                return (value.isFinite ? String(Int(min(100, max(0, value)))) : "?") + " % of the ad"
            }
        }
        return seconds(offset.seconds(inAdOf: duration ?? 0))
    }
}
