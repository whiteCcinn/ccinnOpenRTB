import Foundation

// The OM SDK's event vocabulary and payloads (OM SDK JS `constants.js` / `event-typedefs.js`, the shapes a verification
// script receives). Pure values; the simulator's OM service delivers them as `{adSessionId, timestamp, type, data}`.

/// `AdEventType` values the simulator sends.
public enum OMEventType: String, Sendable, Hashable, CaseIterable {
    case sessionStart, sessionError, sessionFinish
    case impression, loaded, geometryChange
    case start, firstQuartile, midpoint, thirdQuartile, complete, pause, resume, skipped, volumeChange
    case playerStateChange, adUserInteraction
}

/// One event of an ad session: its type and its `data` (`nil`: none).
public struct OMEvent: Sendable, Hashable {
    public var type: OMEventType
    public var data: JSONValue?

    public init(_ type: OMEventType, data: JSONValue? = nil) {
        self.type = type
        self.data = data
    }
}

public enum OMAdSessionType: String, Sendable, Hashable {
    /// Native ad session: the SDK draws the ad (VAST player, Native views); verification scripts run in their own web views.
    case native
    /// HTML ad session: the creative is a web view; its own scripts find the service in it.
    case html
}

public enum OMCreativeType: String, Sendable, Hashable {
    case htmlDisplay, nativeDisplay, video, audio

    /// `MediaType`: display for display creatives, video for video and audio.
    public var mediaType: String {
        switch self {
        case .htmlDisplay, .nativeDisplay: "display"
        case .video, .audio: "video"
        }
    }
}

/// `Reason`: why the ad is not fully in view.
public enum OMReason: String, Sendable, Hashable, CaseIterable {
    case notFound, hidden, backgrounded, viewport, obstructed, clipped
}

/// A rectangle in points, rounded to whole points (as the OM SDK reports them); non-finite values are 0, sizes never negative.
public struct OMRect: Sendable, Hashable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        func whole(_ value: Double) -> Double { value.isFinite ? min(1e7, max(-1e7, value.rounded())) : 0 }
        self.x = whole(x)
        self.y = whole(y)
        self.width = max(0, whole(width))
        self.height = max(0, whole(height))
    }

    public static let zero = OMRect(x: 0, y: 0, width: 0, height: 0)

    public var pixels: Int64 { Int64(width * height) }

    fileprivate func payload(pixels withPixels: Bool = true) -> [String: JSONValue] {
        var members: [String: JSONValue] = ["x": .double(x), "y": .double(y), "width": .double(width), "height": .double(height)]
        if withPixels { members["pixels"] = .int(pixels) }
        return members
    }
}

/// The ad view's geometry at one moment: the device viewport, the ad's frame, the part of it on screen, what covers it,
/// why it is not fully in view, and the percentage in view (the simulator's own exposed fraction).
public struct OMGeometry: Sendable, Hashable {
    public let viewportWidth: Double
    public let viewportHeight: Double
    public let ad: OMRect
    public let onScreen: OMRect
    public let obstructions: [OMRect]
    public let reasons: [OMReason]
    /// 0…100.
    public let percentageInView: Int

    public init(viewportWidth: Double, viewportHeight: Double, ad: OMRect, onScreen: OMRect, percentageInView: Int, reasons: [OMReason] = [],
                obstructions: [OMRect] = []) {
        let viewport = OMRect(x: 0, y: 0, width: viewportWidth, height: viewportHeight)
        self.viewportWidth = viewport.width
        self.viewportHeight = viewport.height
        self.ad = ad
        self.onScreen = onScreen
        self.obstructions = obstructions
        self.reasons = reasons
        self.percentageInView = min(100, max(0, percentageInView))
    }

    /// `GeometryChangeEventData`: `{viewport, adView}`.
    public var payload: JSONValue {
        .object(["viewport": viewportPayload, "adView": adViewPayload])
    }

    fileprivate var viewportPayload: JSONValue {
        .object(["width": .double(viewportWidth), "height": .double(viewportHeight)])
    }

    fileprivate var adViewPayload: JSONValue {
        var onScreenMembers = onScreen.payload()
        onScreenMembers["obstructions"] = .array(obstructions.map { .object($0.payload(pixels: false)) })
        return .object([
            "percentageInView": .int(Int64(percentageInView)),
            "pixelsInView": .int(onScreen.pixels),
            "geometry": .object(ad.payload()),
            "onScreenGeometry": .object(onScreenMembers),
            "reasons": .array(reasons.map { .string($0.rawValue) }),
            "measuringElement": .bool(false),
        ])
    }
}

/// `VideoPosition`.
public enum OMVideoPosition: String, Sendable, Hashable {
    case preroll, midroll, postroll, standalone
}

/// `VastProperties` of a video or audio ad, sent with `loaded`; `duration` (not sent) stands in for `start` until the
/// player knows the media's.
public struct OMVideoProperties: Sendable, Hashable {
    public var skippable: Bool
    /// Seconds; `nil` when not skippable or unknown.
    public var skipOffset: Double?
    public var autoPlay: Bool
    public var position: OMVideoPosition
    public var duration: Double?

    public init(skippable: Bool, skipOffset: Double?, autoPlay: Bool, position: OMVideoPosition, duration: Double? = nil) {
        self.skippable = skippable
        self.skipOffset = skipOffset.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.autoPlay = autoPlay
        self.position = position
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    /// The played Linear's `skipoffset` (a percent offset needs its `Duration`) and `Duration`; the simulator's player
    /// always autoplays.
    public init(ad: ResolvedVASTAd, position: OMVideoPosition) {
        let linear = ad.inline.playedLinear
        let duration = linear?.duration
        let offset: Double? = switch linear?.skipOffset {
        case let .seconds(value)?: value
        case .percent?: duration.map { linear?.skipOffset?.seconds(inAdOf: $0) ?? 0 }
        case nil: nil
        }
        self.init(skippable: linear?.skipOffset != nil, skipOffset: offset, autoPlay: true, position: position, duration: duration)
    }

    /// `LoadedVideoEventData`.
    public func loadedPayload(creativeType: OMCreativeType) -> JSONValue {
        var members: [String: JSONValue] = [
            "skippable": .bool(skippable), "autoPlay": .bool(autoPlay), "position": .string(position.rawValue),
            "creativeType": .string(creativeType.rawValue), "mediaType": .string(creativeType.mediaType),
            "impressionType": .string(OMEnvironment.impressionType),
        ]
        if skippable, let skipOffset { members["skipOffset"] = .double(skipOffset) }
        return .object(members)
    }
}

/// `VideoPlayerState`.
public enum OMPlayerState: String, Sendable, Hashable {
    case minimized, collapsed, normal, expanded, fullscreen
}

/// `InteractionType`.
public enum OMInteraction: String, Sendable, Hashable {
    case click, invitationAccept
}

/// A media event of a video or audio session.
public enum OMMediaEvent: Sendable, Hashable {
    /// `duration` in seconds; `volume` 0…1 (the player's; the Mac's own volume is reported as 1).
    case start(duration: Double, volume: Double)
    case firstQuartile, midpoint, thirdQuartile, complete, pause, resume, skipped
    case volumeChange(Double)
    case playerStateChange(OMPlayerState)
    case interaction(OMInteraction)

    public var event: OMEvent {
        switch self {
        case let .start(duration, volume):
            var data = Self.volume(volume)
            data["duration"] = .double(duration.isFinite && duration > 0 ? duration : 0)
            return OMEvent(.start, data: .object(data))
        case .firstQuartile: return OMEvent(.firstQuartile)
        case .midpoint: return OMEvent(.midpoint)
        case .thirdQuartile: return OMEvent(.thirdQuartile)
        case .complete: return OMEvent(.complete)
        case .pause: return OMEvent(.pause)
        case .resume: return OMEvent(.resume)
        case .skipped: return OMEvent(.skipped)
        case let .volumeChange(volume): return OMEvent(.volumeChange, data: .object(Self.volume(volume)))
        case let .playerStateChange(state): return OMEvent(.playerStateChange, data: .object(["state": .string(state.rawValue)]))
        case let .interaction(type): return OMEvent(.adUserInteraction, data: .object(["interactionType": .string(type.rawValue)]))
        }
    }

    /// `mediaPlayerVolume` and its deprecated alias `videoPlayerVolume`, and `deviceVolume`.
    private static func volume(_ value: Double) -> [String: JSONValue] {
        let player = value.isFinite ? min(1, max(0, value)) : 1
        return ["mediaPlayerVolume": .double(player), "videoPlayerVolume": .double(player), "deviceVolume": .double(1)]
    }
}

/// What the player knows when an event happens.
public struct OMPlayback: Sendable, Hashable {
    public var duration: Double?
    public var muted: Bool

    public init(duration: Double?, muted: Bool) {
        self.duration = duration
        self.muted = muted
    }
}

/// The app, device and integration every session of a render describes in `sessionStart`.
public struct OMEnvironment: Sendable, Hashable {
    public var partner: OMPartner
    /// The publisher app's bundle id.
    public var appID: String
    public var device: DeviceProfile
    /// The content the ad plays in (`app.content.url`), if known.
    public var contentURL: String?

    public init(partner: OMPartner, appID: String, device: DeviceProfile, contentURL: String?) {
        self.partner = partner
        self.appID = appID
        self.device = device
        self.contentURL = contentURL
    }

    /// The impression type the simulator's integration declares: the ad's first frame / first render.
    static let impressionType = "beginToRender"

    /// `DeviceCategory`.
    public var deviceCategory: String {
        device.family == .ctv ? "ctv" : "mobile"
    }

    /// `SessionStartEventData` without `verificationParameters` (the service adds each script's own).
    func sessionStartPayload(adSessionType: OMAdSessionType, creativeType: OMCreativeType) -> JSONValue {
        let partnerInfo: [String: JSONValue] = ["partnerName": .string(partner.name), "partnerVersion": .string(partner.version)]
        var jsInfo = partnerInfo
        jsInfo["omidImplementer"] = .string("omsdk")
        jsInfo["serviceVersion"] = .string(OpenMeasurement.serviceVersion)
        let context: [String: JSONValue] = [
            "apiVersion": .string("1.0"),
            "environment": .string("app"),
            // Injected scripts run in their own web views and cannot reach the ad; a creative's own scripts are in it.
            "accessMode": .string(adSessionType == .html ? "full" : "limited"),
            "adSessionType": .string(adSessionType.rawValue),
            "omidNativeInfo": .object(partnerInfo),
            "omidJsInfo": .object(jsInfo),
            "app": .object(["libraryVersion": .string(OpenMeasurement.serviceVersion), "appId": .string(appID)]),
            "deviceInfo": .object(["deviceType": .string(device.model), "os": .string(device.os), "osVersion": .string(device.osVersion)]),
            "deviceCategory": .string(deviceCategory),
            "supports": .array([.string("clid"), .string("vlid")]),
            "canMeasureVisibility": .bool(true),
        ]
        return .object([
            "context": .object(context),
            "impressionType": .string(Self.impressionType),
            "creativeType": .string(creativeType.rawValue),
            "mediaType": .string(creativeType.mediaType),
            "supportsLoadedEvent": .bool(true),
            "pageUrl": .null,
            "contentUrl": contentURL.map(JSONValue.string) ?? .null,
        ])
    }

    /// `ImpressionEventData`: the creative and the geometry at the impression.
    func impressionPayload(creativeType: OMCreativeType, geometry: OMGeometry) -> JSONValue {
        .object([
            "mediaType": .string(creativeType.mediaType), "creativeType": .string(creativeType.rawValue),
            "impressionType": .string(Self.impressionType), "viewport": geometry.viewportPayload, "adView": geometry.adViewPayload,
        ])
    }

    /// `LoadedDisplayEventData`.
    func loadedDisplayPayload(creativeType: OMCreativeType) -> JSONValue {
        .object(["creativeType": .string(creativeType.rawValue), "mediaType": .string(creativeType.mediaType),
                 "impressionType": .string(Self.impressionType)])
    }
}
