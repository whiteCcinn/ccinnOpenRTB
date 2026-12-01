import AppKit
import CoreMedia
import os
@preconcurrency import ScreenCaptureKit

/// The app's own window through ScreenCaptureKit, which draws what `cacheDisplay` does not: web content and video layers.
///
/// Only `SCShareableContent.currentProcess` (macOS 14.4) is asked: what it lists, the app's own windows, is captured
/// without the Screen Recording permission, and asking never prompts. Never `SCShareableContent.current`, which does.
/// The sound is the app's own (its players and its web content), never another app's or the microphone's.
@available(macOS 14.4, *)
final class WindowFrameSource: NSObject, FrameSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    // `@unchecked Sendable`: all mutable state is in `state`.
    private struct State {
        var stream: SCStream?
        var sink: (any FrameSink)?
    }

    /// Frames ScreenCaptureKit may hold at once (a window's frame is some 20 MB): late ones are dropped, never queued.
    private static let queueDepth = 4

    private let windowID: CGWindowID
    private let showsChildWindows: Bool
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let queue = DispatchQueue(label: "io.github.whiteccinn.ccinnopenrtb.capture", qos: .userInteractive)

    @MainActor
    init?(window: NSWindow, showsChildWindows: Bool = false) {
        // A window that is not on the screen has no window-server number.
        guard window.windowNumber > 0, let id = CGWindowID(exactly: window.windowNumber) else { return nil }
        windowID = id
        self.showsChildWindows = showsChildWindows
    }

    func start(_ configuration: FrameSourceConfiguration, sink: any FrameSink) async throws {
        let target = try await target()
        let settings = settings(for: target.filter, configuration: configuration)
        let stream = SCStream(filter: target.filter, configuration: settings, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if configuration.sound { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        state.withLockUnchecked { $0 = State(stream: stream, sink: sink) }
        do {
            try await Self.start(stream)
        } catch {
            state.withLockUnchecked { $0 = State() }
            throw Self.explained(error)
        }
    }

    func stop() async {
        let stream = state.withLockUnchecked { state in
            defer { state = State() }
            return state.stream
        }
        guard let stream else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            stream.stopCapture { _ in done.resume() }
        }
    }

    func still() async throws -> CapturedFrame {
        let target = try await target()
        let settings = settings(for: target.filter, configuration: FrameSourceConfiguration(framesPerSecond: 30, sound: false))
        let box: SampleBox = try await withCheckedThrowingContinuation { done in
            SCScreenshotManager.captureSampleBuffer(contentFilter: target.filter, configuration: settings) { buffer, error in
                if let buffer {
                    done.resume(returning: SampleBox(buffer: buffer))
                } else {
                    done.resume(throwing: error.map(Self.explained) ?? RecordingError.noFrames)
                }
            }
        }
        guard let frame = Self.frame(from: box.buffer, fallbackScale: CGFloat(target.filter.pointPixelScale)) else { throw RecordingError.noFrames }
        return frame
    }

    // MARK: The stream's output

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, let sink = state.withLockUnchecked({ $0.sink }) else { return }
        switch type {
        case .screen:
            guard let frame = Self.frame(from: sampleBuffer, fallbackScale: 1) else { return }
            sink.captured(frame)
        case .audio:
            sink.captured(CapturedSound(buffer: sampleBuffer))
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let sink = state.withLockUnchecked { state in
            defer { state = State() }
            return state.sink
        }
        sink?.sourceEnded(error.localizedDescription)
    }

    // MARK: Target

    private struct Target: @unchecked Sendable {
        let filter: SCContentFilter
    }

    private struct SampleBox: @unchecked Sendable {
        let buffer: CMSampleBuffer
    }

    private func target() async throws -> Target {
        let id = windowID
        return try await withCheckedThrowingContinuation { done in
            SCShareableContent.getCurrentProcessShareableContent { content, error in
                if let window = content?.windows.first(where: { $0.windowID == id }) {
                    done.resume(returning: Target(filter: SCContentFilter(desktopIndependentWindow: window)))
                } else {
                    done.resume(throwing: error.map(Self.explained) ?? RecordingUnavailable.noWindow)
                }
            }
        }
    }

    private static func start(_ stream: SCStream) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            stream.startCapture { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }

    private func settings(for filter: SCContentFilter, configuration: FrameSourceConfiguration) -> SCStreamConfiguration {
        let settings = SCStreamConfiguration()
        let scale = max(1, CGFloat(filter.pointPixelScale))
        settings.width = Self.pixels(filter.contentRect.width * scale)
        settings.height = Self.pixels(filter.contentRect.height * scale)
        settings.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, min(60, configuration.framesPerSecond))))
        settings.queueDepth = Self.queueDepth
        settings.pixelFormat = kCVPixelFormatType_32BGRA
        settings.colorSpaceName = CGColorSpace.sRGB
        settings.showsCursor = false
        settings.ignoreShadowsSingleWindow = true
        // The window's rounded corners are the canvas's (the composer fills them), not white.
        settings.shouldBeOpaque = false
        // The app's popovers and menus are not the ad; they are part of its window.
        settings.includeChildWindows = showsChildWindows
        settings.capturesAudio = configuration.sound
        settings.excludesCurrentProcessAudio = false
        settings.sampleRate = 48_000
        settings.channelCount = 2
        return settings
    }

    private static func pixels(_ value: CGFloat) -> Int {
        guard value.isFinite else { return 2 }
        return Int(min(16_384, max(2, value.rounded(.up))))
    }

    /// `nil` for a frame without a picture (nothing changed, the window is hidden).
    private static func frame(from buffer: CMSampleBuffer, fallbackScale: CGFloat) -> CapturedFrame? {
        guard let pixels = buffer.imageBuffer else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        let info = attachments?.first ?? [:]
        // A window that was resized since the capture began is scaled to the buffer (`contentScale`).
        let display = (info[.scaleFactor] as? NSNumber).map { CGFloat($0.doubleValue) } ?? fallbackScale
        let content = (info[.contentScale] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1
        var origin = CGPoint.zero
        if let value = info[.contentRect] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: value) {
            origin = CGPoint(x: rect.minX * display, y: rect.minY * display)
        }
        let scale = display * content
        let time = buffer.presentationTimeStamp.seconds
        return CapturedFrame(pixels: pixels, time: time.isFinite ? time : RecordingClock.now(), contentOrigin: origin,
                             pixelsPerPoint: scale.isFinite && scale > 0 ? scale : 1)
    }

    private static func explained(_ error: any Error) -> any Error {
        let error = error as NSError
        guard error.domain == SCStreamErrorDomain else { return error }
        switch error.code {
        case SCStreamError.Code.userDeclined.rawValue, SCStreamError.Code.missingEntitlements.rawValue: return RecordingUnavailable.notAllowed
        case SCStreamError.Code.noWindowList.rawValue, SCStreamError.Code.noCaptureSource.rawValue: return RecordingUnavailable.noWindow
        default: return error
        }
    }
}

/// The host clock, which captured pictures and sound are stamped with.
enum RecordingClock {
    static func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
}
