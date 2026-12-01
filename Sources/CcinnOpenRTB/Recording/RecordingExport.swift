import AVFoundation
import Foundation

/// A finished recording in the app's folder.
struct Recording: Identifiable, Equatable, Sendable {
    let id: UUID
    let file: URL
    /// Seconds.
    let duration: Double
    let width: Int
    let height: Int
    let bytes: Int
    let hasSound: Bool
    /// Why it ended, when the user did not end it.
    var note: String?

    /// Reads `file`'s facts.
    static func read(_ file: URL, note: String? = nil) async throws -> Recording {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.notAVideo }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        let sound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        guard duration.isFinite, duration > 0, size.width > 0, size.height > 0 else { throw RecordingError.notAVideo }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        return Recording(id: UUID(), file: file, duration: duration, width: Int(size.width), height: Int(size.height), bytes: bytes, hasSound: sound, note: note)
    }
}

/// What was last made of a recording.
struct RecordingExports: Equatable {
    struct Cut: Equatable {
        var file: URL
        var range: TrimRange
    }

    struct GIF: Equatable {
        var file: URL
        var width: Int
        var height: Int
        var bytes: Int
        var duration: Double
        /// The part of the recording it shows.
        var range: TrimRange
    }

    var cut: Cut?
    var gif: GIF?

    var files: [URL] { [cut?.file, gif?.file].compactMap { $0 } }
}

/// The part of a recording that is kept, seconds.
struct TrimRange: Equatable, Sendable {
    static let shortest = 0.2

    var start: Double
    var end: Double

    var duration: Double { end - start }

    /// Inside 0…`total`, and never shorter than `shortest` (or all of a shorter recording).
    static func clamped(start: Double, end: Double, total: Double) -> TrimRange {
        let total = total.isFinite ? max(0, total) : 0
        let least = min(shortest, total)
        let first = min(max(0, start.isFinite ? start : 0), total - least)
        let last = min(total, max(first + least, end.isFinite ? end : total))
        return TrimRange(start: first, end: last)
    }

    func isWhole(of total: Double) -> Bool { start <= 0.02 && end >= total - 0.02 }
}

/// Cuts a recording (encoded again: it starts at exactly that picture in every player).
enum MovieTrimmer {
    static func trim(_ recording: Recording, to range: TrimRange, file: URL) async throws {
        let range = TrimRange.clamped(start: range.start, end: range.end, total: recording.duration)
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: recording.file), presetName: AVAssetExportPresetHighestQuality) else {
            throw RecordingError.notAVideo
        }
        try? FileManager.default.removeItem(at: file)
        session.outputURL = file
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.timeRange = CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 600), end: CMTime(seconds: range.end, preferredTimescale: 600))
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { done.resume() }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: file)
            throw RecordingError.writer(session.error?.localizedDescription ?? "the export did not complete")
        }
    }
}

/// An animated GIF of a recording: small enough to paste into an issue or a chat.
enum GIFExporter {
    static let framesPerSecond = 12
    static let defaultWidth = 480
    static let widths = 64...1_200
    static let longest = 20.0

    struct Plan: Equatable {
        var width: Int
        var height: Int
        /// Seconds in the recording, the pictures' places.
        var times: [Double]
        var duration: Double

        /// - Parameter size: the recording's pixels; a GIF is never larger.
        init(size: CGSize, range: TrimRange, width: Int = GIFExporter.defaultWidth) {
            let bounded = min(max(GIFExporter.widths.lowerBound, width), GIFExporter.widths.upperBound)
            let scale = size.width > 0 ? min(1, CGFloat(bounded) / size.width) : 1
            self.width = max(1, Int((size.width * scale).rounded()))
            self.height = max(1, Int((size.height * scale).rounded()))
            let length = min(GIFExporter.longest, max(0, range.duration.isFinite ? range.duration : 0))
            duration = length
            let count = max(1, Int((length * Double(GIFExporter.framesPerSecond)).rounded(.down)))
            times = (0..<count).map { range.start + Double($0) / Double(GIFExporter.framesPerSecond) }
        }

        /// When picture `index` shows, hundredths of a second (8 or 9 apart: 12 a second on average).
        func hundredths(_ index: Int) -> Int { Int((Double(index) * 100 / Double(GIFExporter.framesPerSecond)).rounded()) }
    }

    /// - Parameter progress: 0…1, on any thread.
    @discardableResult
    static func export(_ recording: Recording, range: TrimRange, width: Int = defaultWidth, file: URL,
                       progress: @Sendable (Double) -> Void = { _ in }) async throws -> Plan {
        let range = TrimRange.clamped(start: range.start, end: range.end, total: recording.duration)
        let plan = Plan(size: CGSize(width: recording.width, height: recording.height), range: range, width: width)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.file))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        do {
            let writer = try GIFWriter(file: file, width: plan.width, height: plan.height)
            for (index, time) in plan.times.enumerated() {
                try Task.checkCancellation()
                let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 6_000)).image
                try writer.append(image, at: plan.hundredths(index))
                progress(Double(index + 1) / Double(plan.times.count))
            }
            try writer.finish(at: Int((plan.duration * 100).rounded()))
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        return plan
    }
}
