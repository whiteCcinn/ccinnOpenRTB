import AppKit
import AVFoundation
import os
@testable import CcinnOpenRTB

/// A source that delivers what the test gives it, without a window server.
final class FakeFrameSource: FrameSource, @unchecked Sendable {
    private struct State {
        var sink: (any FrameSink)?
        var configuration: FrameSourceConfiguration?
        var stops = 0
        var starts = 0
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    /// Thrown by `start`.
    let startError: (any Error)?
    /// Held until it is resumed (a start that takes a while).
    let gate: AsyncStream<Void>?
    let picture: CapturedFrame?

    init(startError: (any Error)? = nil, gate: AsyncStream<Void>? = nil, picture: CapturedFrame? = nil) {
        self.startError = startError
        self.gate = gate
        self.picture = picture
    }

    var configuration: FrameSourceConfiguration? { state.withLockUnchecked { $0.configuration } }
    var stops: Int { state.withLockUnchecked { $0.stops } }
    var starts: Int { state.withLockUnchecked { $0.starts } }

    func start(_ configuration: FrameSourceConfiguration, sink: any FrameSink) async throws {
        state.withLockUnchecked { $0.starts += 1 }
        if let gate { for await _ in gate { break } }
        if let startError { throw startError }
        state.withLockUnchecked {
            $0.sink = sink
            $0.configuration = configuration
        }
        if let picture { sink.captured(picture) }
    }

    func stop() async {
        state.withLockUnchecked {
            $0.stops += 1
            $0.sink = nil
        }
    }

    func still() async throws -> CapturedFrame {
        guard let picture else { throw RecordingUnavailable.notAllowed }
        return picture
    }

    func send(_ frame: CapturedFrame) { state.withLockUnchecked { $0.sink }?.captured(frame) }
    func end(_ reason: String) { state.withLockUnchecked { $0.sink }?.sourceEnded(reason) }
}

@MainActor
final class FakeLocator: DeviceLocating {
    var geometry: DeviceGeometry?
    private(set) var looks = 0

    init(_ geometry: DeviceGeometry?) {
        self.geometry = geometry
    }

    func locate() -> DeviceGeometry? {
        looks += 1
        return geometry
    }
}

/// Pictures with known colours.
enum RecordingPictures {
    struct Pixel: Equatable {
        var red: Int
        var green: Int
        var blue: Int

        static let canvas = Pixel(red: 60, green: 64, blue: 70)
        static let device = Pixel(red: 200, green: 40, blue: 90)

        func isNear(_ other: Pixel, within tolerance: Int) -> Bool {
            abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance && abs(blue - other.blue) <= tolerance
        }
    }

    /// A 400×300-point window at 2 pixels a point; the device is at (150, 50), 100×200 points.
    static let window = CGSize(width: 400, height: 300)
    static let device = CGRect(x: 150, y: 50, width: 100, height: 200)

    static func geometry(device: CGRect = RecordingPictures.device, viewport: CGRect = CGRect(x: 0, y: 30, width: 400, height: 270),
                         scale: CGFloat = 0.25, radius: CGFloat = 0) -> DeviceGeometry {
        DeviceGeometry(window: window, viewport: viewport, device: device, scale: scale,
                       outline: DeviceOutline(pieces: [.init(frame: CGRect(x: 0, y: 0, width: device.width / scale, height: device.height / scale), radius: radius)]),
                       canvasColor: RecordingColor(red: 60 / 255, green: 64 / 255, blue: 70 / 255))
    }

    /// The window: canvas, and the device in `color`.
    static func frame(device color: Pixel = .device, at rect: CGRect = RecordingPictures.device, scale: CGFloat = 2, time: Double = 0,
                      origin: CGPoint = .zero) -> CapturedFrame {
        let width = Int(window.width * scale + origin.x), height = Int(window.height * scale + origin.y)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made)
        guard let buffer = made else { preconditionFailure("no pixel buffer") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let left = Int(origin.x + rect.minX * scale), right = Int(origin.x + rect.maxX * scale)
        let top = Int(origin.y + rect.minY * scale), bottom = Int(origin.y + rect.maxY * scale)
        func row(_ isDevice: Bool) -> [UInt32] {
            (0..<width).map { x in
                let pixel = isDevice && (left..<right).contains(x) ? color : Pixel.canvas
                return 0xFF00_0000 | UInt32(pixel.red) << 16 | UInt32(pixel.green) << 8 | UInt32(pixel.blue)
            }
        }
        let inside = row(true), outside = row(false)
        for y in 0..<height { base?.advanced(by: y * rowBytes).copyMemory(from: (top..<bottom).contains(y) ? inside : outside, byteCount: width * 4) }
        return CapturedFrame(pixels: buffer, time: time, contentOrigin: origin, pixelsPerPoint: scale)
    }

    /// The pixel of `image` at `x`, `y`, counted from the top-left corner, sRGB.
    static func pixel(_ image: CGImage, x: Int, y: Int) -> Pixel {
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { pointer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: pointer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        }
        return Pixel(red: Int(bytes[0]), green: Int(bytes[1]), blue: Int(bytes[2]))
    }

    /// A tone, stereo floating point, as ScreenCaptureKit delivers it.
    static func sound(at time: Double, seconds: Double = 0.1) -> CMSampleBuffer? {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 48_000)) else { return nil }
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 {
            for index in 0..<Int(buffer.frameLength) { buffer.floatChannelData?[channel][index] = Float(sin(Double(index) * 2 * .pi * 440 / 48_000)) * 0.5 }
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000),
                                        presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 48_000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: format.formatDescription, sampleCount: CMItemCount(buffer.frameLength), sampleTimingEntryCount: 1,
                             sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        guard let sample else { return nil }
        CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
                                                       bufferList: buffer.audioBufferList)
        return sample
    }
}

/// A folder of its own for a test, removed with it.
final class RecordingTestFolder {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("recorder-tests-\(UUID().uuidString)", isDirectory: true)
    let folder: RecordingFolder

    init() {
        folder = RecordingFolder(root: root, process: ProcessInfo.processInfo.processIdentifier)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.folder.path)) ?? []).sorted() }
}

/// Facts of a written movie.
struct MovieFacts {
    var duration: Double
    var size: CGSize
    var times: [Double]
    var hasSound: Bool
    var transferFunction: String?
    let asset: AVURLAsset

    init(_ file: URL) async throws {
        asset = AVURLAsset(url: file)
        duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.notAVideo }
        size = try await track.load(.naturalSize)
        hasSound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        let description = try await track.load(.formatDescriptions).first
        transferFunction = description.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        times = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { times.append(sample.presentationTimeStamp.seconds) }
        }
    }

    func image(at time: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }
}
