import CoreMedia
import CoreVideo
import Foundation

/// One picture of the window, and how its points map to the pixels.
///
/// `@unchecked Sendable`: the buffer is the source's finished picture; nobody writes to it after it is delivered.
struct CapturedFrame: @unchecked Sendable {
    let pixels: CVPixelBuffer
    /// When it was on the screen, seconds of the host clock.
    let time: Double
    /// The window's top-left corner in the buffer, pixels.
    var contentOrigin = CGPoint.zero
    var pixelsPerPoint: CGFloat
}

/// A buffer of sound on its way to the writer. `@unchecked Sendable`: nobody writes to it after it is delivered.
struct CapturedSound: @unchecked Sendable {
    let buffer: CMSampleBuffer
}

struct FrameSourceConfiguration: Equatable, Sendable {
    var framesPerSecond: Int
    var sound: Bool
}

/// Takes what a source delivers, on any thread. It must not block.
protocol FrameSink: Sendable {
    func captured(_ frame: CapturedFrame)
    func captured(_ sound: CapturedSound)
    /// Nothing more will come.
    func sourceEnded(_ reason: String)
}

/// Where the pictures come from: ScreenCaptureKit in the app, a fake in the tests.
protocol FrameSource: AnyObject, Sendable {
    func start(_ configuration: FrameSourceConfiguration, sink: any FrameSink) async throws
    func stop() async
    /// One picture of the window now.
    func still() async throws -> CapturedFrame
}

/// Why nothing can be recorded here.
enum RecordingUnavailable: LocalizedError, Equatable {
    case systemTooOld
    case notAllowed
    case noWindow

    var errorDescription: String? {
        switch self {
        case .systemTooOld:
            "Recording needs macOS 14.4 or later: before it, capturing even the app's own window takes the Screen Recording permission, "
                + "which this app does not ask for. Copy Screenshot and Save Screenshot… work."
        case .notAllowed:
            "macOS did not allow the app to capture its own window. It does not ask for the Screen Recording permission; "
                + "Copy Screenshot and Save Screenshot… still work."
        case .noWindow:
            "The window is not on the screen: bring it to the front and try again."
        }
    }
}

enum RecordingError: LocalizedError, Equatable {
    case noDevice
    case noFrames
    case notEnoughSpace
    case writer(String)
    case notAVideo
    case imageFailed

    var errorDescription: String? {
        switch self {
        case .noDevice: "The simulated device is not on the screen."
        case .noFrames: "The window delivered no picture."
        case .notEnoughSpace: "There is not enough free space on the disk to record."
        case let .writer(reason): "The movie could not be written: \(reason)"
        case .notAVideo: "The recording could not be read."
        case .imageFailed: "The picture could not be made."
        }
    }
}
