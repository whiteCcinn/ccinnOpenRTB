import Foundation

/// What the OM sessions of a render produce, in order: a session starting (its scripts load), one of its events, a
/// session finished (its scripts may go).
public enum OMOutput: Sendable, Hashable {
    /// The session of `key` started: VAST pod ad `key`, else 0.
    case started(Int)
    case event(Int, OMEvent)
    case finished(Int)
}

/// The OM ad sessions of one render, driven by the simulator's lifecycle events and geometry (pure).
///
/// | Kind | Sessions | Starts | Impression | Finishes |
/// |---|---|---|---|---|
/// | `.vast` | one per pod ad (native, `video` / `audio`) | the ad's first event (`loaded` normally) | `creativeView` | `complete`, `skip`, `close` / `closeLinear`, a player error, the next ad, `.closed` |
/// | `.display` | one (HTML or Native) | `.rendered` | at the start | `.closed` |
///
/// A session starts with `sessionStart`, `geometryChange` (the current geometry) and `loaded`; `geometryChange` follows
/// every change while it runs. Media events (VAST, a Native video asset at index 0): `start` (duration, volume), the
/// quartiles, `complete`, `pause`, `resume`, `volumeChange` (mute / unmute), `skipped`, `playerStateChange` (fullscreen
/// and expand / collapse), `adUserInteraction` (click, accepted invitation). A player error is `sessionError`, then the
/// end. Nothing reaches a session that has not started or has finished, and indices outside the render start nothing.
public struct OMRenderSessions: Sendable {
    public enum Kind: Sendable, Hashable {
        /// A VAST ad or pod: the properties of each ad, in pod order.
        case vast(creativeType: OMCreativeType, ads: [OMVideoProperties])
        /// One HTML or Native ad; `video`: the Native ad's video asset.
        case display(adSessionType: OMAdSessionType, creativeType: OMCreativeType, video: OMVideoProperties?)
    }

    private struct Session {
        var finished = false
        var impression = false
        var lastGeometry: OMGeometry
        var muted: Bool?
    }

    public let kind: Kind
    public let environment: OMEnvironment
    /// The latest geometry (sessions that start get it).
    public private(set) var geometry: OMGeometry
    private var sessions: [Int: Session] = [:]
    /// Keys in start order (outputs are deterministic).
    private var order: [Int] = []

    public init(kind: Kind, environment: OMEnvironment, geometry: OMGeometry) {
        self.kind = kind
        self.environment = environment
        self.geometry = geometry
    }

    /// Sessions running now, in start order.
    public var activeKeys: [Int] { order.filter { sessions[$0]?.finished == false } }

    public func adSessionType(of key: Int) -> OMAdSessionType {
        if case let .display(type, _, _) = kind { return type }
        return .native
    }

    public func creativeType(of key: Int) -> OMCreativeType {
        switch kind {
        case let .vast(type, _): type
        case let .display(_, type, _): type
        }
    }

    // MARK: Inputs

    public mutating func handle(_ event: AdLifecycleEvent, playback: OMPlayback?) -> [OMOutput] {
        switch kind {
        case let .vast(_, ads): vastEvent(event, ads: ads, playback: playback)
        case let .display(_, _, video): displayEvent(event, video: video, playback: playback)
        }
    }

    /// The ad moved, was covered or uncovered: `geometryChange` for every running session it changed for.
    public mutating func geometryChanged(_ newGeometry: OMGeometry) -> [OMOutput] {
        geometry = newGeometry
        var outputs: [OMOutput] = []
        for key in activeKeys where sessions[key]?.lastGeometry != newGeometry {
            sessions[key]?.lastGeometry = newGeometry
            outputs.append(.event(key, OMEvent(.geometryChange, data: newGeometry.payload)))
        }
        return outputs
    }

    /// The ad is gone (a new render, Reset, the device changed): every running session finishes.
    public mutating func finishAll() -> [OMOutput] {
        activeKeys.flatMap { finish($0) }
    }

    // MARK: VAST

    private mutating func vastEvent(_ event: AdLifecycleEvent, ads: [OMVideoProperties], playback: OMPlayback?) -> [OMOutput] {
        switch event {
        case let .video(videoEvent, adIndex):
            guard ads.indices.contains(adIndex) else { return [] }
            var outputs: [OMOutput] = []
            if sessions[adIndex] == nil {
                outputs += activeKeys.flatMap { finish($0) }
                outputs += start(adIndex, loaded: ads[adIndex].loadedPayload(creativeType: creativeType(of: adIndex)))
            }
            guard sessions[adIndex]?.finished == false else { return outputs }
            switch videoEvent {
            case .creativeView:
                outputs += impression(adIndex)
            case .complete:
                outputs += media(adIndex, .complete) + finish(adIndex)
            case .skip:
                outputs += media(adIndex, .skipped) + finish(adIndex)
            case .close, .closeLinear:
                outputs += finish(adIndex)
            default:
                outputs += mediaEvents(adIndex, videoEvent, playback: playback, fallbackDuration: ads[adIndex].duration)
            }
            return outputs
        case let .videoClick(adIndex):
            return media(adIndex, .interaction(.click))
        case let .error(code, adIndex):
            let keys = adIndex.map { [$0] } ?? activeKeys
            return keys.filter { sessions[$0]?.finished == false }.flatMap { key in
                [.event(key, OMEvent(.sessionError, data: .object(["errorType": .string("video"),
                                                                     "message": .string("VAST error \(code.rawValue)")])))] + finish(key)
            }
        case .closed:
            return finishAll()
        default:
            return []
        }
    }

    // MARK: Display

    private mutating func displayEvent(_ event: AdLifecycleEvent, video: OMVideoProperties?, playback: OMPlayback?) -> [OMOutput] {
        switch event {
        case .rendered:
            guard sessions[0] == nil else { return [] }
            let type = creativeType(of: 0)
            let loaded = video?.loadedPayload(creativeType: type) ?? environment.loadedDisplayPayload(creativeType: type)
            return start(0, loaded: loaded) + impression(0)
        case let .video(videoEvent, 0) where video != nil:
            switch videoEvent {
            case .complete: return media(0, .complete)
            case .skip: return media(0, .skipped)
            default: return mediaEvents(0, videoEvent, playback: playback, fallbackDuration: video?.duration)
            }
        case .videoClick(0) where video != nil:
            return media(0, .interaction(.click))
        case .closed:
            return finishAll()
        default:
            return []
        }
    }

    // MARK: Session steps

    private mutating func start(_ key: Int, loaded: JSONValue) -> [OMOutput] {
        sessions[key] = Session(lastGeometry: geometry)
        order.append(key)
        let start = environment.sessionStartPayload(adSessionType: adSessionType(of: key), creativeType: creativeType(of: key))
        return [.started(key), .event(key, OMEvent(.sessionStart, data: start)), .event(key, OMEvent(.geometryChange, data: geometry.payload)),
                .event(key, OMEvent(.loaded, data: loaded))]
    }

    private mutating func impression(_ key: Int) -> [OMOutput] {
        guard sessions[key]?.finished == false, sessions[key]?.impression == false else { return [] }
        sessions[key]?.impression = true
        return [.event(key, OMEvent(.impression, data: environment.impressionPayload(creativeType: creativeType(of: key), geometry: geometry)))]
    }

    private mutating func finish(_ key: Int) -> [OMOutput] {
        guard sessions[key]?.finished == false else { return [] }
        sessions[key]?.finished = true
        return [.event(key, OMEvent(.sessionFinish)), .finished(key)]
    }

    private func media(_ key: Int, _ event: OMMediaEvent) -> [OMOutput] {
        guard sessions[key]?.finished == false else { return [] }
        return [.event(key, event.event)]
    }

    /// The media events of the player actions without a session step.
    private mutating func mediaEvents(_ key: Int, _ event: VASTEvent, playback: OMPlayback?, fallbackDuration: Double?) -> [OMOutput] {
        switch event {
        case .start:
            let muted = playback?.muted ?? sessions[key]?.muted ?? false
            let duration = playback?.duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? fallbackDuration ?? 0
            return media(key, .start(duration: duration, volume: muted ? 0 : 1))
        case .firstQuartile: return media(key, .firstQuartile)
        case .midpoint: return media(key, .midpoint)
        case .thirdQuartile: return media(key, .thirdQuartile)
        case .pause: return media(key, .pause)
        case .resume: return media(key, .resume)
        case .mute, .unmute:
            sessions[key]?.muted = event == .mute
            return media(key, .volumeChange(event == .mute ? 0 : 1))
        case .fullscreen: return media(key, .playerStateChange(.fullscreen))
        case .exitFullscreen: return media(key, .playerStateChange(.normal))
        case .playerExpand: return media(key, .playerStateChange(.expanded))
        case .playerCollapse: return media(key, .playerStateChange(.collapsed))
        case .acceptInvitation, .acceptInvitationLinear: return media(key, .interaction(.invitationAccept))
        default: return []
        }
    }
}
