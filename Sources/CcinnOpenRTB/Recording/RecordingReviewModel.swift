import AppKit
import Observation
import UniformTypeIdentifiers

/// What can be done with a finished recording. Nothing here uploads: files are copied where the user says.
@MainActor
@Observable
final class RecordingReviewModel {
    struct GIF: Equatable {
        var file: URL
        var width: Int
        var height: Int
        var bytes: Int
        var duration: Double
        /// The part of the recording it shows.
        var range: TrimRange
    }

    let recording: Recording
    var range: TrimRange
    /// What is being made, for the progress line.
    private(set) var busy: String?
    private(set) var progress: Double?
    private(set) var gif: GIF?
    var problem: String?

    @ObservationIgnored private weak var recorder: AdRecorder?
    @ObservationIgnored private var trimmed: (range: TrimRange, file: URL)?

    init(recording: Recording, recorder: AdRecorder) {
        self.recording = recording
        self.recorder = recorder
        range = TrimRange.clamped(start: 0, end: recording.duration, total: recording.duration)
    }

    var isWhole: Bool { range.isWhole(of: recording.duration) }

    func setStart(_ start: Double) {
        range = TrimRange.clamped(start: min(start, range.end - TrimRange.shortest), end: range.end, total: recording.duration)
    }

    func setEnd(_ end: Double) {
        range = TrimRange.clamped(start: range.start, end: max(end, range.start + TrimRange.shortest), total: recording.duration)
    }

    /// The kept part as a movie: the recording itself, or a cut made when needed.
    func movie() async throws -> URL {
        if isWhole { return recording.file }
        if let trimmed, trimmed.range == range, FileManager.default.fileExists(atPath: trimmed.file.path) { return trimmed.file }
        guard let recorder else { throw RecordingError.notAVideo }
        if let old = trimmed?.file { try? FileManager.default.removeItem(at: old) }
        let file = try recorder.exportFile(for: recording, suffix: " trimmed", type: "mp4")
        let range = range
        try await MovieTrimmer.trim(recording, to: range, file: file)
        trimmed = (range, file)
        return file
    }

    /// The GIF of the kept part (its first 20 s).
    @discardableResult
    func makeGIF() async -> GIF? {
        if let gif, gif.range == range { return gif }
        let report: @Sendable (Double) -> Void = { [weak self] part in
            Task { @MainActor in self?.advance(to: part) }
        }
        return await perform("Making the GIF…") { [self] in
            guard let recorder else { throw RecordingError.notAVideo }
            if let old = gif?.file { try? FileManager.default.removeItem(at: old) }
            gif = nil
            let file = try recorder.exportFile(for: recording, type: "gif")
            let range = range
            let recording = recording
            let plan = try await Task.detached(priority: .userInitiated) {
                try await GIFExporter.export(recording, range: range, file: file, progress: report)
            }.value
            let bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            let made = GIF(file: file, width: plan.width, height: plan.height, bytes: bytes, duration: plan.duration, range: range)
            gif = made
            return made
        }
    }

    private func advance(to part: Double) {
        guard busy != nil else { return }
        progress = max(progress ?? 0, part)
    }

    // MARK: Actions

    func saveMovie() {
        Task { if let file = await madeMovie() { await save(file, as: .mpeg4Movie) } }
    }

    func copyMovie() {
        Task { if let file = await madeMovie() { Self.copy(file) } }
    }

    func shareMovie(from view: NSView?) {
        Task { if let file = await madeMovie() { Self.share(file, from: view) } }
    }

    func revealMovie() {
        Task { if let file = await madeMovie() { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
    }

    func saveGIF() {
        Task { if let gif = await makeGIF() { await save(gif.file, as: .gif) } }
    }

    func copyGIF() {
        Task { if let gif = await makeGIF() { Self.copy(gif.file) } }
    }

    func delete() {
        for file in [trimmed?.file, gif?.file].compactMap({ $0 }) { try? FileManager.default.removeItem(at: file) }
        recorder?.delete(recording)
    }

    private func madeMovie() async -> URL? {
        await perform("Cutting the recording…") { [self] in try await movie() }
    }

    private func perform<Result>(_ what: String, _ work: () async throws -> Result) async -> Result? {
        guard busy == nil else { return nil }
        busy = what
        progress = nil
        problem = nil
        defer {
            busy = nil
            progress = nil
        }
        do {
            return try await work()
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    private func save(_ file: URL, as type: UTType) async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = file.lastPathComponent
        guard await panel.begin() == .OK, let target = panel.url else { return }
        do {
            try Self.replace(target, with: file)
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Copies to a file beside the target first: a failed copy leaves the old target as it was.
    static func replace(_ target: URL, with file: URL) throws {
        let manager = FileManager.default
        let waiting = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).part")
        do {
            try manager.copyItem(at: file, to: waiting)
            if manager.fileExists(atPath: target.path) {
                _ = try manager.replaceItemAt(target, withItemAt: waiting)
            } else {
                try manager.moveItem(at: waiting, to: target)
            }
        } catch {
            try? manager.removeItem(at: waiting)
            throw error
        }
    }

    private static func copy(_ file: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([file as NSURL])
    }

    private static func share(_ file: URL, from view: NSView?) {
        guard let view, view.window != nil else { return }
        NSSharingServicePicker(items: [file]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }
}
