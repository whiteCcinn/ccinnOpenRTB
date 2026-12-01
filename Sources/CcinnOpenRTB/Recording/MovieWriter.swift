import AVFoundation
import Foundation

/// An H.264 MP4 (with AAC sound) written while it is recorded. Frames the encoder is not ready for are dropped, never
/// queued. The file has its final name only once it is complete.
///
/// `@unchecked Sendable`: everything is used on the caller's one serial queue, but `complete`, which runs once nothing else does.
final class MovieWriter: @unchecked Sendable {
    /// Bits per pixel and frame: text and flat colours need more than a film.
    private static let bitsPerPixel = 0.16
    private static let bitRates = 1_000_000.0...20_000_000.0
    /// Seconds without any sound after which the sound track is closed: an open track without data holds the pictures back.
    private static let soundPatience = 2.0
    private static let claimAttempts = 10

    let file: URL
    let size: PixelSize
    /// A folder of its own while the movie is written: the encoder puts files of its own beside it.
    private let workspace: URL
    private let partial: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let start: CMTime
    private var end: CMTime
    private var lastSound: CMTime
    /// Whether the sound track still takes sound, and pictures wait for it.
    private(set) var hasOpenSound: Bool
    private var isOver = false

    private(set) var frames = 0
    private(set) var dropped = 0

    /// - Parameters:
    ///   - wanted: the movie's place; where another movie has taken it by now, `file` is one beside it.
    ///   - start: the first picture's time on the host clock, which `append` and sound buffers use.
    init(file wanted: URL, size: PixelSize, framesPerSecond: Int, sound: Bool, start: CMTime) throws {
        (file, workspace) = try Self.claim(wanted)
        self.size = size
        self.start = start
        end = start
        lastSound = start
        partial = workspace.appendingPathComponent(file.lastPathComponent)
        writer = try AVAssetWriter(outputURL: partial, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let rate = Double(size.width * size.height * framesPerSecond) * Self.bitsPerPixel
        var settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: min(Self.bitRates.upperBound, max(Self.bitRates.lowerBound, rate)),
                AVVideoMaxKeyFrameIntervalDurationKey: 1,
                AVVideoExpectedSourceFrameRateKey: framesPerSecond,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ] as [String: Any],
        ]
        // Before macOS 15 the file takes the pictures' own tags (`RecordingColorSpace`), which say the same.
        if #available(macOS 15, *) {
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ]
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width,
            kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        guard writer.canAdd(video) else { throw RecordingError.writer("the video format is not supported") }
        writer.add(video)

        if sound {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000,
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecordingError.writer("the sound format is not supported") }
            writer.add(input)
            audio = input
        } else {
            audio = nil
        }
        hasOpenSound = audio != nil
        guard writer.startWriting() else {
            throw RecordingError.writer(writer.error?.localizedDescription ?? "the writer did not start")
        }
        writer.startSession(atSourceTime: start)
    }

    /// A free name: its movie's once the workspace is made, which only one of several recordings of the same second can do.
    private static func claim(_ wanted: URL) throws -> (file: URL, workspace: URL) {
        let manager = FileManager.default
        try manager.createDirectory(at: wanted.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for _ in 0..<claimAttempts {
            let file = RecordingFolder.free(wanted)
            let workspace = RecordingFolder.workspace(of: file)
            do {
                try manager.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                return (file, workspace)
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw RecordingError.writer("its name is taken")
    }

    /// Seconds of pictures so far.
    var duration: Double { max(0, (end - start).seconds) }

    /// Why the writer gave up, if it did.
    var failure: String? {
        writer.status == .failed ? writer.error?.localizedDescription ?? "unknown error" : nil
    }

    /// A buffer to draw the picture of `time` in; `nil` when the encoder is behind (the picture is dropped).
    func nextBuffer(at time: CMTime) -> CVPixelBuffer? {
        closeSilentTrack(at: time)
        guard !isOver, writer.status == .writing, video.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else {
            dropped += 1
            return nil
        }
        var buffer: CVPixelBuffer?
        // Bounded: the pool hands out no more buffers than these, also while the encoder keeps some.
        let limit = [kCVPixelBufferPoolAllocationThresholdKey as String: 12] as CFDictionary
        CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &buffer)
        if buffer == nil { dropped += 1 }
        return buffer
    }

    /// - Returns: whether the picture is in the file.
    @discardableResult
    func append(_ buffer: CVPixelBuffer, at time: CMTime, lasting duration: CMTime) -> Bool {
        closeSilentTrack(at: time)
        guard !isOver, writer.status == .writing, video.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: time) else {
            dropped += 1
            return false
        }
        frames += 1
        end = time + duration
        return true
    }

    func append(_ sound: CMSampleBuffer) {
        guard !isOver, hasOpenSound, let audio, writer.status == .writing, sound.isValid, sound.presentationTimeStamp >= start,
              audio.isReadyForMoreMediaData, audio.append(sound) else { return }
        lastSound = sound.presentationTimeStamp
    }

    /// Also when there is no room for pictures: they may be waiting for this sound.
    private func closeSilentTrack(at time: CMTime) {
        guard !isOver, hasOpenSound, writer.status == .writing, (time - lastSound).seconds > Self.soundPatience else { return }
        hasOpenSound = false
        audio?.markAsFinished()
    }

    /// No more pictures or sound: everything is in the file but its index. On the caller's queue, before `complete`.
    func close() {
        guard !isOver else { return }
        isOver = true
        guard frames > 0, writer.status == .writing else { return }
        video.markAsFinished()
        if hasOpenSound { audio?.markAsFinished() }
        writer.endSession(atSourceTime: end)
    }

    /// Completes the closed file. Throws, and leaves nothing behind, when there is no picture in it or it could not be written.
    func complete() async throws {
        guard isOver, frames > 0, writer.status == .writing else {
            let reason = failure
            discard()
            throw reason.map(RecordingError.writer) ?? RecordingError.noFrames
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            writer.finishWriting { done.resume() }
        }
        guard writer.status == .completed else {
            let reason = writer.error?.localizedDescription ?? "it was not completed"
            discard()
            throw RecordingError.writer(reason)
        }
        do {
            try FileManager.default.moveItem(at: partial, to: file)
            try? FileManager.default.removeItem(at: workspace)
        } catch {
            discard()
            throw RecordingError.writer(error.localizedDescription)
        }
    }

    /// Stops at once and removes the unfinished file.
    func cancel() {
        guard !isOver else { return }
        isOver = true
        discard()
    }

    private func discard() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: workspace)
    }
}
