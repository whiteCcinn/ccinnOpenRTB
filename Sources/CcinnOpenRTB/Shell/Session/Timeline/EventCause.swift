import RTBKit

/// Why a lifecycle event happened, as the timeline says it (pure).
enum EventCause {
    /// What was known when it happened.
    struct Context {
        var markup: AdMarkup = .none
        /// Of the VAST ad the event is about.
        var playhead: Double?
        var duration: Double?
        /// What covers the publisher app.
        var coveredBy: String?
        /// 0…1 of the ad in view.
        var fractionInView = 1.0
        /// The player pauses when less than half of it is in view (inline placements).
        var pausesOutOfView = false
        /// Why the ad paused last.
        var pausedWhy: String?
        /// The ad had loaded out of view.
        var holdsImpression = false
    }

    private static let covers = " covers the app"
    private static let outOfView = "out of view"

    static let user = "the user"

    static func text(for event: AdLifecycleEvent, origin: String, in context: Context = Context()) -> String {
        if origin == LifecycleLogEntry.manualOrigin { return manual(event) }
        return switch event {
        case .won: "the bid won: the exchange sends it"
        case .rendered: context.holdsImpression ? "the loaded ad came into view" : rendered(context.markup)
        case .viewable(.mrc50): "50 % in view for 1 s"
        case .viewable(.mrc100): "100 % in view for 1 s"
        case .viewable(.video50), .videoViewability(.viewable, _): "50 % in view for 2 s of playback"
        case .videoViewability(.notViewable, _): "the ad ended before 2 s with 50 % in view"
        case .videoViewability(.undetermined, _): "an audio ad cannot be seen"
        case let .video(videoEvent, _): playback(videoEvent, context)
        case .companionView: "the companion is on screen"
        case .iconView: "the icon is on screen"
        case .click: context.markup.isHTML ? "the creative opened a link" : user
        case .companionClick, .iconClick, .videoClick: user
        case .closed: context.markup.isHTML ? user + ", or the creative" : user
        case let .loss(reason): "the bid lost (\(reason))"
        case let .error(code, _): code.title
        case let .verificationNotExecuted(_, _, reason): verification(reason)
        }
    }

    private static func manual(_ event: AdLifecycleEvent) -> String {
        switch event {
        case .loss: "you (Lose)"
        case .error: "you (Error)"
        default: "you (Fire)"
        }
    }

    private static func rendered(_ markup: AdMarkup) -> String {
        switch markup {
        case .html: "the creative's document loaded"
        case .image: "the image is on screen"
        case .native: "the assets are on screen"
        case .vast: "first frame of the ad"
        case .none: "the ad is on screen"
        }
    }

    private static func playback(_ event: VASTEvent, _ context: Context) -> String {
        let end = context.duration.map { " of \(ExpectedEventText.seconds($0))" } ?? ""
        switch event {
        case .loaded: return "the media is ready"
        case .creativeView, .start: return "first frame"
        case .firstQuartile: return "25 %" + end
        case .midpoint: return "50 %" + end
        case .thirdQuartile: return "75 %" + end
        case .complete: return "the end" + end
        case let .progress(offset): return ExpectedEventText.time(of: offset, duration: context.duration) + end
        case .pause:
            if let cover = context.coveredBy { return cover + covers }
            if context.pausesOutOfView, context.fractionInView < VASTPlayerConfiguration.visibilityThreshold { return outOfView }
            return user + at(context.playhead)
        case .resume:
            if let why = context.pausedWhy, why.hasSuffix(covers) { return "back in the app" }
            return context.pausedWhy == outOfView ? "in view again" : user + at(context.playhead)
        case .mute, .unmute, .skip, .close, .closeLinear:
            return user + at(context.playhead)
        default:
            return "the player"
        }
    }

    private static func at(_ playhead: Double?) -> String {
        playhead.map { ", at " + ExpectedEventText.seconds($0) } ?? ""
    }

    private static func verification(_ reason: VASTVerificationFailure) -> String {
        switch reason {
        case .rejected: "the verification script was refused"
        case .notSupported: "the player does not run it"
        case .loadFailed: "the verification script did not load"
        }
    }
}

private extension AdMarkup {
    var isHTML: Bool {
        if case .html = self { return true }
        return false
    }
}
