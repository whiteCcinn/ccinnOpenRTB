import AppKit
import CcinnOpenRTBKit
import RTBKit

/// Recording from the command line, for documentation media (with the options of `LaunchOptions`):
///
///     --record <file.mp4|file.gif|file.png>  [--record-seconds <s>]  [--record-steps "wait 2; tap 200,640; back"]
///     [--record-background window|white|black]  [--record-shape device|square|wide]  [--record-area device|window]
///     [--record-fps 30|60]  [--record-sound]  [--record-no-touches]  [--record-width <GIF pixels>]
///     [--record-window <width>x<height>]
///
/// Renders a built-in sample, records it, writes the file and quits; the exit status says whether it worked. Simulated and
/// Offline only: Real mode is refused, and a window that is in it is not recorded.
struct RecordLaunch: Equatable {
    enum FileFormat: String, Equatable {
        case mp4, gif, png
    }

    static let defaultStillDelay = 3.0
    /// After the last step.
    static let closingMoment = 1.0

    var file: URL
    var format: FileFormat
    var seconds: Double?
    var steps: [RecordStep] = []
    var options = RecordingOptions()
    var gifWidth = GIFExporter.defaultWidth
    var windowSize: CGSize?

    enum Refusal: LocalizedError, Equatable {
        case format
        case steps(String)
        case realMode
        case sample
        case device(String)
        case window
        case notRecorded(String)

        var errorDescription: String? {
            switch self {
            case .format: "--record needs a file ending in .mp4, .gif or .png"
            case let .steps(step): "--record-steps: \"\(step)\" is not a step"
            case .realMode: "--record never records Real mode: its trackers would be sent. Use --mode simulated or offline"
            case .sample: "--record needs --sample with a built-in sample's id"
            case let .device(id): "--device: there is no device \"\(id)\""
            case .window: "the main window did not appear"
            case let .notRecorded(reason): reason
            }
        }
    }

    /// `nil`: the arguments do not ask for a recording.
    init?(arguments: [String] = ProcessInfo.processInfo.arguments) throws {
        guard arguments.contains("--record") else { return nil }
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            let value = arguments[index + 1]
            return value.hasPrefix("--") ? nil : value
        }
        guard let path = value("--record"), let format = FileFormat(rawValue: (path as NSString).pathExtension.lowercased()) else { throw Refusal.format }
        file = URL(fileURLWithPath: path)
        self.format = format
        seconds = value("--record-seconds").flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? min($0, RecordingOptions.hardLimit) : nil }
        steps = try RecordStep.parse(value("--record-steps") ?? "")
        options.background = value("--record-background").flatMap(RecordingOptions.Background.init) ?? .window
        options.area = value("--record-area").flatMap(RecordingOptions.Area.init) ?? .device
        // A device that turns stays large in a square.
        let turns = options.area == .device && steps.contains { $0 == .rotate || $0 == .fold }
        options.shape = value("--record-shape").flatMap(RecordingOptions.Shape.init) ?? (turns ? .square : .device)
        options.framesPerSecond = value("--record-fps") == "60" ? 60 : 30
        options.sound = arguments.contains("--record-sound") && format == .mp4
        options.showsTouches = !arguments.contains("--record-no-touches")
        options.limit = RecordingOptions.bounded(limit: seconds.map { $0 + 60 } ?? RecordingOptions.defaultLimit)
        if let width = value("--record-width").flatMap(Int.init) {
            gifWidth = min(max(width, GIFExporter.widths.lowerBound), GIFExporter.widths.upperBound)
        }
        let size = (value("--record-window") ?? "").lowercased().split(separator: "x").compactMap { Double($0) }
        if size.count == 2, size.allSatisfy({ (400...6_000).contains($0) }) { windowSize = CGSize(width: size[0], height: size[1]) }
    }

    /// Whether this may be recorded.
    func check(_ launch: LaunchOptions, samples: [Sample]) throws {
        guard launch.mode != .real else { throw Refusal.realMode }
        guard samples.contains(where: { $0.id == launch.sampleID }) else { throw Refusal.sample }
        if let id = launch.deviceID, DeviceCatalog.device(id: id) == nil { throw Refusal.device(id) }
    }

    // MARK: Run

    /// Records if the arguments ask for it, then quits. Returns at once when they do not.
    @MainActor
    static func runIfRequested(session: AdSession, launch: LaunchOptions) async -> Bool {
        do {
            guard let request = try RecordLaunch() else { return false }
            let samples = session.services.samples()
            try request.check(launch, samples: samples)
            print(try await request.run(session: session, launch: launch, samples: samples))
            quit(status: EXIT_SUCCESS)
        } catch {
            FileHandle.standardError.write(Data("CcinnOpenRTB: \(error.localizedDescription)\n".utf8))
            quit(status: EXIT_FAILURE)
        }
        return true
    }

    @MainActor
    private static func quit(status: Int32) {
        RecordingFolder.app.cleanAtQuit()
        exit(status)
    }

    @MainActor
    private func run(session: AdSession, launch: LaunchOptions, samples: [Sample]) async throws -> String {
        var setup = launch
        setup.renders = false
        await setup.apply(to: session, samples: samples)
        let window = try await mainWindow()
        if let windowSize {
            window.setContentSize(windowSize)
            window.center()
        }
        // The first layout and the sample's parse.
        try await Task.sleep(for: .seconds(1))
        guard session.mode != .real else { throw Refusal.realMode }

        let recorder = AdRecorder(session: session, environment: environment)
        recorder.window = window
        let player = RecordStepPlayer(session: session, window: window)
        if format == .png { return try await still(recorder, player: player, session: session, renders: launch.renders) }

        await recorder.start(rendering: launch.renders)
        guard recorder.phase == .recording else { throw Refusal.notRecorded(recorder.problem ?? "nothing was recorded") }
        await player.play(steps) { recorder.phase == .recording && session.mode != .real }
        if let seconds {
            await wait { recorder.phase != .recording || recorder.elapsed >= seconds || session.mode == .real }
            await recorder.stop()
        } else if !steps.isEmpty {
            try await Task.sleep(for: .seconds(Self.closingMoment))
            await recorder.stop()
        }
        await wait { recorder.phase == .idle }
        guard session.mode != .real else { throw Refusal.realMode }
        guard let recording = recorder.recordings.first else { throw Refusal.notRecorded(recorder.problem ?? "nothing was recorded") }
        return try await write(recording)
    }

    @MainActor
    private func still(_ recorder: AdRecorder, player: RecordStepPlayer, session: AdSession, renders: Bool) async throws -> String {
        if renders { session.render() }
        await player.play(steps) { session.mode != .real }
        try await Task.sleep(for: .seconds(seconds ?? Self.defaultStillDelay))
        guard session.mode != .real else { throw Refusal.realMode }
        try await recorder.still(area: options.area).write(to: file, options: .atomic)
        return file.path
    }

    private func write(_ recording: Recording) async throws -> String {
        switch format {
        case .gif:
            let range = TrimRange(start: 0, end: recording.duration)
            // Beside the recording, then into place: a failed export leaves what was there.
            let made = recording.file.deletingPathExtension().appendingPathExtension("export.gif")
            defer { try? FileManager.default.removeItem(at: made) }
            let plan = try await GIFExporter.export(recording, range: range, width: gifWidth, file: made)
            try Self.replace(file, with: made)
            let bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            return "\(file.path): \(plan.width)×\(plan.height), \(plan.times.count) pictures, \(RecordingFormat.length(plan.duration)), \(Format.bytes(bytes))"
        case .mp4, .png:
            try Self.replace(file, with: recording.file)
            return "\(file.path): \(recording.width)×\(recording.height), \(RecordingFormat.length(recording.duration)), \(Format.bytes(recording.bytes))"
        }
    }

    /// A copy of `source` in place of `file`, at once; a folder of that name is refused.
    private static func replace(_ file: URL, with source: URL) throws {
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), isFolder.boolValue {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: file.path])
        }
        try Data(contentsOf: source, options: .mappedIfSafe).write(to: file, options: .atomic)
    }

    @MainActor
    private var environment: RecorderEnvironment {
        var environment = RecorderEnvironment()
        let options = options
        environment.loadOptions = { options }
        // A script does not change the user's options.
        environment.saveOptions = { _ in }
        if options.area == .window {
            let makeSource = environment.makeSource
            environment.makeSource = { window in
                if #available(macOS 14.4, *), let source = WindowFrameSource(window: window, showsChildWindows: true) { return source }
                return try makeSource(window)
            }
        }
        return environment
    }

    @MainActor
    private func mainWindow() async throws -> NSWindow {
        for _ in 0..<100 {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }) {
                window.makeKeyAndOrderFront(nil)
                // It is pictured as the user sees it: active.
                NSRunningApplication.current.activate(options: .activateAllWindows)
                return window
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Refusal.window
    }

    @MainActor
    private func wait(until done: () -> Bool) async {
        while !done() { try? await Task.sleep(for: .milliseconds(20)) }
    }
}
