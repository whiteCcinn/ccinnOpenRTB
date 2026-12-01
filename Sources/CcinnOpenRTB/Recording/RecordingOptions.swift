import CoreGraphics
import Foundation

/// What a recording shows and how long it may be.
struct RecordingOptions: Equatable, Sendable {
    /// What is around the device.
    enum Background: String, CaseIterable, Sendable, Identifiable {
        /// The canvas, as in the window.
        case window
        case white
        case black

        var id: Self { self }

        var title: String {
            switch self {
            case .window: "As in the window"
            case .white: "White"
            case .black: "Black"
            }
        }
    }

    /// The picture's shape. It stays the same for the whole file: a device that turns is drawn inside it.
    enum Shape: String, CaseIterable, Sendable, Identifiable {
        case device
        case square
        case wide

        var id: Self { self }

        var title: String {
            switch self {
            case .device: "The device"
            case .square: "Square (for a device that turns)"
            case .wide: "16:9"
            }
        }
    }

    enum Area: String, Sendable {
        case device
        /// The whole main window (launch arguments: documentation media).
        case window
    }

    static let defaultLimit = 120.0
    /// No recording is longer.
    static let hardLimit = 600.0
    static let limits: [Double] = [30, 60, defaultLimit, 300, hardLimit]

    var background = Background.window
    var shape = Shape.device
    var area = Area.device
    var sound = true
    var showsTouches = true
    var framesPerSecond = 30
    /// Seconds.
    var limit = RecordingOptions.defaultLimit

    var boundedLimit: Double { Self.bounded(limit: limit) }
    var boundedFramesPerSecond: Int { framesPerSecond > 30 ? 60 : 30 }

    static func bounded(limit: Double) -> Double {
        guard limit.isFinite, limit > 0 else { return defaultLimit }
        return min(hardLimit, max(1, limit))
    }
}

/// The options between launches.
enum RecordingPreferences {
    private static let prefix = "ccinn.recording."

    static func load(from defaults: UserDefaults = .standard) -> RecordingOptions {
        var options = RecordingOptions()
        if let value = defaults.string(forKey: prefix + "background").flatMap(RecordingOptions.Background.init) { options.background = value }
        if let value = defaults.string(forKey: prefix + "shape").flatMap(RecordingOptions.Shape.init) { options.shape = value }
        if let value = defaults.object(forKey: prefix + "sound") as? Bool { options.sound = value }
        if let value = defaults.object(forKey: prefix + "touches") as? Bool { options.showsTouches = value }
        if let value = defaults.object(forKey: prefix + "fps") as? Int { options.framesPerSecond = value > 30 ? 60 : 30 }
        if let value = defaults.object(forKey: prefix + "limit") as? Double { options.limit = RecordingOptions.bounded(limit: value) }
        return options
    }

    static func save(_ options: RecordingOptions, to defaults: UserDefaults = .standard) {
        defaults.set(options.background.rawValue, forKey: prefix + "background")
        defaults.set(options.shape.rawValue, forKey: prefix + "shape")
        defaults.set(options.sound, forKey: prefix + "sound")
        defaults.set(options.showsTouches, forKey: prefix + "touches")
        defaults.set(options.boundedFramesPerSecond, forKey: prefix + "fps")
        defaults.set(options.boundedLimit, forKey: prefix + "limit")
    }
}
