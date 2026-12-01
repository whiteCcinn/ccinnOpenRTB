import CoreMedia
import Foundation
import os

/// From captured pictures to the movie: keeps the newest picture only, and on every beat draws it and hands it to the
/// writer. What the encoder has no room for is dropped; nothing is queued.
final class RecordingPipeline: FrameSink, @unchecked Sendable {
    // `@unchecked Sendable`: `inbox` is behind its lock; everything else is used on `queue` only.

    /// What arrives from other threads.
    private struct Inbox {
        var frame: CapturedFrame?
        var sequence = 0
        var geometry = GeometryTrack()
        var touches = TouchTrack()
        /// Sound on its way to the writer.
        var waitingSounds = 0
    }

    /// Some 2 s of sound; more is dropped, as late pictures are.
    private static let soundLimit = 100

    /// What the recorder shows and decides by.
    struct Progress: Equatable, Sendable {
        var duration = 0.0
        var frames = 0
        var dropped = 0
        /// Why it cannot go on.
        var failure: String?
    }

    private let file: URL
    private let options: RecordingOptions
    private let inbox = OSAllocatedUnfairLock(uncheckedState: Inbox())
    private let shared = OSAllocatedUnfairLock(initialState: Progress())
    private let queue = DispatchQueue(label: "io.github.whiteccinn.ccinnopenrtb.recording", qos: .userInitiated)
    private var beat: (any DispatchSourceTimer)?
    private var writer: MovieWriter?
    private var composer: FrameComposer?
    private var start = 0.0
    private var lastIndex = -1
    private var drawn: Drawn?
    private var isOver = false

    /// The last picture, reused while nothing changes.
    private struct Drawn {
        let sequence: Int
        let geometry: DeviceGeometry
        let rings: [TouchTrack.Ring]
        let buffer: CVPixelBuffer
    }

    init(file: URL, options: RecordingOptions) {
        self.file = file
        self.options = options
    }

    // MARK: In

    func captured(_ frame: CapturedFrame) {
        inbox.withLockUnchecked { inbox in
            // Only the newest: the one before it was shown, or is late.
            inbox.frame = frame
            inbox.sequence &+= 1
        }
    }

    func captured(_ sound: CapturedSound) {
        guard options.sound else { return }
        let fits = inbox.withLockUnchecked { inbox in
            guard inbox.waitingSounds < Self.soundLimit else { return false }
            inbox.waitingSounds += 1
            return true
        }
        guard fits else { return }
        queue.async { [self] in
            inbox.withLockUnchecked { $0.waitingSounds -= 1 }
            writer?.append(sound.buffer)
        }
    }

    func sourceEnded(_ reason: String) {
        shared.withLock { if $0.failure == nil { $0.failure = reason } }
    }

    func place(_ geometry: DeviceGeometry, at time: Double) {
        inbox.withLockUnchecked { $0.geometry.record(geometry, at: time) }
    }

    func touch(_ change: @Sendable (inout TouchTrack) -> Void) {
        guard options.showsTouches else { return }
        inbox.withLockUnchecked { change(&$0.touches) }
    }

    var progress: Progress { shared.withLock { $0 } }

    var latestFrame: CapturedFrame? { inbox.withLockUnchecked { $0.frame } }

    // MARK: Beat

    /// Beats at the recording's frame rate until `finish` or `cancel`.
    func run() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = 1 / Double(options.boundedFramesPerSecond)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.beat(at: RecordingClock.now()) }
        queue.async { [self] in
            guard !isOver else { return }
            beat = timer
            timer.activate()
        }
    }

    /// One beat at `time` (tests drive this without the timer).
    func step(at time: Double) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                self.beat(at: time)
                done.resume()
            }
        }
    }

    private func beat(at time: Double) {
        guard !isOver else { return }
        let (frame, sequence, geometries, touches) = inbox.withLockUnchecked { ($0.frame, $0.sequence, $0.geometry, $0.touches) }
        guard let frame, let geometry = geometries.geometry(shownAt: frame.time) else { return }
        do {
            try begin(frame, geometry: geometry, at: time)
        } catch {
            fail(error)
            return
        }
        guard let writer, let composer else { return }
        if let reason = writer.failure {
            fail(RecordingError.writer(reason))
            return
        }
        let rate = Double(options.boundedFramesPerSecond)
        let index = Int(((time - start) * rate + 0.25).rounded(.down))
        guard index > lastIndex else { return }

        let length = CMTime(value: 1, timescale: CMTimeScale(options.boundedFramesPerSecond))
        let timestamp = Self.time(start) + CMTimeMultiply(length, multiplier: Int32(clamping: index))
        let rings = touches.rings(at: time)
        let buffer: CVPixelBuffer
        if let drawn, drawn.sequence == sequence, drawn.geometry == geometry, drawn.rings == rings {
            buffer = drawn.buffer
        } else {
            // Autoreleased: Core Image's temporaries of 30 pictures a second.
            guard let next = writer.nextBuffer(at: timestamp) else { return publish() }
            autoreleasepool { composer.draw(frame, geometry: geometry, rings: rings, into: next) }
            drawn = Drawn(sequence: sequence, geometry: geometry, rings: rings, buffer: next)
            buffer = next
        }
        // Every beat up to this one that a busy Mac missed is this picture, too.
        if writer.append(buffer, at: timestamp, lasting: length) { lastIndex = index }
        publish()
    }

    private func begin(_ frame: CapturedFrame, geometry: DeviceGeometry, at time: Double) throws {
        guard writer == nil else { return }
        let region = RecordingFraming.region(of: geometry, area: options.area)
        let size = RecordingFraming.canvas(for: region, pixelsPerPoint: frame.pixelsPerPoint, shape: options.shape)
        start = time
        writer = try MovieWriter(file: file, size: size, framesPerSecond: options.boundedFramesPerSecond, sound: options.sound, start: Self.time(time))
        composer = FrameComposer(canvas: size, background: options.background, area: options.area)
    }

    private func publish() {
        guard let writer else { return }
        let progress = (writer.duration, writer.frames, writer.dropped)
        shared.withLock { ($0.duration, $0.frames, $0.dropped) = progress }
    }

    private func fail(_ error: any Error) {
        shared.withLock { if $0.failure == nil { $0.failure = error.localizedDescription } }
        stopBeating()
    }

    private func stopBeating() {
        beat?.cancel()
        beat = nil
        drawn = nil
    }

    // MARK: Out

    /// Completes the movie.
    func finish() async throws -> URL {
        let writer: MovieWriter? = await withCheckedContinuation { done in
            queue.async { [self] in
                stopBeating()
                guard !isOver else { return done.resume(returning: nil) }
                isOver = true
                self.writer?.close()
                done.resume(returning: self.writer)
            }
        }
        guard let writer else { throw RecordingError.noFrames }
        try await writer.complete()
        return writer.file
    }

    /// Stops and removes the unfinished movie (also at quit: returns once the file is gone).
    func cancel() {
        queue.sync {
            stopBeating()
            guard !isOver else { return }
            isOver = true
            writer?.cancel()
        }
    }

    /// Microseconds: exact enough for the host clock, and far from overflowing.
    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 1_000_000) }
}
