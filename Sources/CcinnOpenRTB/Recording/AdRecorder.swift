import AppKit
import Observation

/// What a recorder is made of (tests replace the parts that need a window on a screen).
struct RecorderEnvironment {
    var folder = RecordingFolder.app
    var freeSpace: @MainActor () -> Int64? = { RecordingFolder.app.freeSpace() }
    /// Throws `RecordingUnavailable` where nothing can be recorded.
    var makeSource: @MainActor (NSWindow) throws -> any FrameSource = RecorderEnvironment.windowSource
    var makeLocator: @MainActor (NSWindow, AdSession) -> any DeviceLocating = { window, session in
        DeviceLocator(window: window) { [weak session] in session?.layout }
    }
    /// Where the Mac's sleep is announced.
    var workspace = NSWorkspace.shared.notificationCenter
    /// How often the device is looked for, and the recording's end decided.
    var tick: Duration = .milliseconds(16)
    /// Seconds without any picture from the source.
    var patience = 5.0
    var loadOptions: @MainActor () -> RecordingOptions = { RecordingPreferences.load() }
    var saveOptions: @MainActor (RecordingOptions) -> Void = { RecordingPreferences.save($0) }

    @MainActor
    static func windowSource(_ window: NSWindow) throws -> any FrameSource {
        guard #available(macOS 14.4, *) else { throw RecordingUnavailable.systemTooOld }
        guard let source = WindowFrameSource(window: window) else { throw RecordingUnavailable.noWindow }
        return source
    }
}

/// Records the simulated device of one window. One recording at a time; what it recorded stays in the app's folder, the
/// newest few, until it is saved, deleted or the app quits.
@MainActor
@Observable
final class AdRecorder {
    enum Phase: Equatable {
        case idle
        case starting
        case recording
        case finishing
    }

    enum StopReason: Equatable {
        case user
        case limit
        case renderEnded
        case deviceChanged
        case windowHidden
        case sleep
        case diskFull
        case failure(String)

        /// For the review; nothing when the user stopped it.
        @MainActor
        func note(limit: Double) -> String? {
            switch self {
            case .user, .renderEnded: nil
            case .limit: "Stopped at its limit of \(RecordingFormat.length(limit))."
            case .deviceChanged: "Stopped: another device was chosen."
            case .windowHidden: "Stopped: the window was hidden."
            case .sleep: "Stopped: the Mac or its display went to sleep."
            case .diskFull: "Stopped: the disk is almost full."
            case let .failure(reason): "Stopped early: \(reason)"
            }
        }
    }

    static let keptRecordings = 5
    private static let spaceCheckInterval = 2.0

    private(set) var phase = Phase.idle
    /// Seconds recorded.
    private(set) var elapsed = 0.0
    /// Newest first.
    private(set) var recordings: [Recording] = []
    /// What was made of the recordings.
    private(set) var exports: [Recording.ID: RecordingExports] = [:]
    /// The recording under review.
    var reviewed: Recording?
    /// What went wrong last, for the user.
    var problem: String?
    var options: RecordingOptions { didSet { environment.saveOptions(options) } }

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored let session: AdSession
    @ObservationIgnored private let environment: RecorderEnvironment
    @ObservationIgnored private var run: Run?
    @ObservationIgnored private var stopsWhileStarting = false

    /// One recording in the making.
    private final class Run {
        let pipeline: RecordingPipeline
        let source: any FrameSource
        let locator: any DeviceLocating
        let options: RecordingOptions
        let deviceID: String
        var watch: RenderWatch?
        var touches: TouchMonitor?
        var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
        var loop: Task<Void, Never>?
        var lastTouch: Double?
        var lastSpaceCheck: Double
        /// Its source delivers since then.
        var startedAt: Double

        init(pipeline: RecordingPipeline, source: any FrameSource, locator: any DeviceLocating, options: RecordingOptions, deviceID: String, now: Double) {
            self.pipeline = pipeline
            self.source = source
            self.locator = locator
            self.options = options
            self.deviceID = deviceID
            lastSpaceCheck = now
            startedAt = now
        }
    }

    init(session: AdSession, environment: RecorderEnvironment? = nil) {
        let environment = environment ?? RecorderEnvironment()
        self.session = session
        self.environment = environment
        options = environment.loadOptions()
    }

    var isBusy: Bool { phase != .idle }

    // MARK: Start and stop

    /// - Parameter rendering: "Record a Render": renders once recording, and stops when the ad is over.
    func start(rendering: Bool = false) async {
        guard phase == .idle else { return }
        guard let window else {
            problem = RecordingUnavailable.noWindow.localizedDescription
            return
        }
        problem = nil
        // Its preview would play into the recording.
        reviewed = nil
        phase = .starting
        stopsWhileStarting = false
        elapsed = 0
        let run: Run
        do {
            run = try prepareRun(in: window)
        } catch {
            phase = .idle
            problem = error.localizedDescription
            return
        }
        self.run = run
        // The window may close while the source starts; another recording may have started by then.
        observe(window, run: run)
        do {
            try await run.source.start(FrameSourceConfiguration(framesPerSecond: run.options.boundedFramesPerSecond, sound: run.options.sound),
                                       sink: run.pipeline)
        } catch {
            if self.run === run { problem = error.localizedDescription }
            return await give(up: run)
        }
        guard self.run === run, !stopsWhileStarting else { return await give(up: run) }
        run.startedAt = RecordingClock.now()
        run.pipeline.run()
        phase = .recording
        if rendering {
            run.watch = RenderWatch(startGeneration: session.generation)
            session.render()
        }
        run.loop = Task { [weak self] in await self?.loop(run) }
    }

    func stop(_ reason: StopReason = .user) async {
        switch phase {
        case .idle, .finishing: return
        case .starting:
            stopsWhileStarting = true
            return
        case .recording: break
        }
        guard let run else { return }
        phase = .finishing
        end(run)
        await run.source.stop()
        do {
            let file = try await run.pipeline.finish()
            guard self.run === run else { return }
            keep(try await Recording.read(file, note: reason.note(limit: run.options.boundedLimit)))
        } catch {
            guard self.run === run else { return }
            problem = Self.explanation(of: error, reason: reason, run: run.pipeline.progress)
        }
        self.run = nil
        phase = .idle
    }

    /// The window closes or the app quits: the recording ends now and its unfinished file is removed.
    func abandon() {
        guard let run else { return }
        self.run = nil
        end(run)
        run.pipeline.cancel()
        let source = run.source
        Task { await source.stop() }
        phase = .idle
    }

    private func give(up run: Run) async {
        end(run)
        run.pipeline.cancel()
        await run.source.stop()
        guard self.run === run else { return }
        self.run = nil
        phase = .idle
    }

    private func prepareRun(in window: NSWindow) throws -> Run {
        if let space = environment.freeSpace(), space < RecordingFolder.reservedSpace * 2 { throw RecordingError.notEnoughSpace }
        let source = try environment.makeSource(window)
        let locator = environment.makeLocator(window, session)
        guard let geometry = locator.locate() else { throw RecordingError.noDevice }
        let file = try environment.folder.file(named: name, extension: "mp4")
        let pipeline = RecordingPipeline(file: file, options: options)
        let now = RecordingClock.now()
        pipeline.place(geometry, at: now)
        return Run(pipeline: pipeline, source: source, locator: locator, options: options, deviceID: session.device.id, now: now)
    }

    private var name: String {
        let time = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                              timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        return "\(session.device.name) \(time)"
    }

    // MARK: While recording

    private func loop(_ run: Run) async {
        while self.run === run, phase == .recording {
            if let reason = look(at: run, now: RecordingClock.now()) {
                await stop(reason)
                return
            }
            try? await Task.sleep(for: environment.tick)
        }
    }

    /// Follows the device and decides whether the recording is over.
    private func look(at run: Run, now: Double) -> StopReason? {
        if let geometry = run.locator.locate() { run.pipeline.place(geometry, at: now) }
        let progress = run.pipeline.progress
        // Tenths: the button shows seconds, and the view is not drawn for every beat.
        if abs(progress.duration - elapsed) >= 0.1 { elapsed = progress.duration }
        if let failure = progress.failure { return .failure(failure) }
        if Self.hasReachedLimit(run.options.boundedLimit, recorded: progress.duration, running: now - run.startedAt, patience: environment.patience) {
            return .limit
        }
        if progress.frames == 0, now - run.startedAt > environment.patience { return .failure(RecordingError.noFrames.localizedDescription) }
        if session.device.id != run.deviceID { return .deviceChanged }
        if now - run.lastSpaceCheck >= Self.spaceCheckInterval {
            run.lastSpaceCheck = now
            if let space = environment.freeSpace(), space < RecordingFolder.reservedSpace { return .diskFull }
        }
        if run.watch?.shouldStop(RenderSnapshot(session), lastTouch: run.lastTouch, at: now) == true { return .renderEnded }
        return nil
    }

    /// Its limit of pictures, or of time where the encoder takes none.
    /// - Parameter patience: how late the first picture may be.
    nonisolated static func hasReachedLimit(_ limit: Double, recorded: Double, running: Double, patience: Double) -> Bool {
        recorded >= limit || running >= limit + patience
    }

    private func observe(_ window: NSWindow, run: Run) {
        run.touches = TouchMonitor(window: window, device: { [weak run] in
            run?.locator.locate().map { $0.device.intersection($0.viewport) }
        }, report: { [weak run] change in
            let now = RecordingClock.now()
            run?.lastTouch = now
            run?.pipeline.touch { touches in
                switch change {
                case let .press(point): touches.press(at: point, time: now)
                case let .drag(point): touches.drag(to: point, time: now)
                case .release: touches.release(time: now)
                }
            }
        })
        func on(_ name: Notification.Name, of object: AnyObject?, in center: NotificationCenter = .default, _ act: @escaping @MainActor (AdRecorder) -> Void) {
            let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    act(self)
                }
            }
            run.observers.append((center, token))
        }
        func stop(_ reason: StopReason) -> @MainActor (AdRecorder) -> Void {
            { recorder in Task { await recorder.stop(reason) } }
        }
        on(NSWindow.willCloseNotification, of: window) { $0.abandon() }
        on(NSWindow.didMiniaturizeNotification, of: window, stop(.windowHidden))
        on(NSApplication.didHideNotification, of: nil, stop(.windowHidden))
        on(NSApplication.willTerminateNotification, of: nil) { $0.abandon() }
        let workspace = environment.workspace
        on(NSWorkspace.willSleepNotification, of: nil, in: workspace, stop(.sleep))
        on(NSWorkspace.screensDidSleepNotification, of: nil, in: workspace, stop(.sleep))
        on(NSWorkspace.sessionDidResignActiveNotification, of: nil, in: workspace, stop(.sleep))
    }

    private func end(_ run: Run) {
        run.touches?.stop()
        run.touches = nil
        for observer in run.observers { observer.center.removeObserver(observer.token) }
        run.observers = []
        run.loop = nil
    }

    private static func explanation(of error: any Error, reason: StopReason, run: RecordingPipeline.Progress) -> String {
        if case let .failure(reason) = reason { return reason }
        return run.failure ?? error.localizedDescription
    }

    // MARK: What was recorded

    private func keep(_ recording: Recording) {
        recordings.insert(recording, at: 0)
        for old in recordings.dropFirst(Self.keptRecordings) { removeFiles(of: old) }
        recordings = Array(recordings.prefix(Self.keptRecordings))
        reviewed = recording
    }

    func delete(_ recording: Recording) {
        removeFiles(of: recording)
        recordings.removeAll { $0.id == recording.id }
        if reviewed?.id == recording.id { reviewed = nil }
    }

    private func removeFiles(of recording: Recording) {
        let made = exports.removeValue(forKey: recording.id)?.files ?? []
        for file in [recording.file] + made { try? FileManager.default.removeItem(at: file) }
    }

    /// Changes what was made of `recording`; the files it no longer has are removed, and so is what was made too late.
    /// - Returns: whether the recording is still there.
    @discardableResult
    func updateExports(of recording: Recording, _ change: (inout RecordingExports) -> Void) -> Bool {
        let before = exports[recording.id] ?? RecordingExports()
        var after = before
        change(&after)
        let isKept = recordings.contains { $0.id == recording.id }
        exports[recording.id] = isKept ? after : nil
        for file in Set(before.files + after.files).subtracting(isKept ? after.files : []) { try? FileManager.default.removeItem(at: file) }
        return isKept
    }

    /// A new file beside the recordings (a trimmed copy, a GIF).
    func exportFile(for recording: Recording, suffix: String = "", type: String) throws -> URL {
        try environment.folder.file(named: recording.file.deletingPathExtension().lastPathComponent + suffix, extension: type)
    }

    /// The device now, as PNG; where the window cannot be captured, as AppKit draws it.
    func still(area: RecordingOptions.Area = .device) async throws -> Data {
        guard let window else { throw RecordingUnavailable.noWindow }
        let locator = environment.makeLocator(window, session)
        guard let geometry = locator.locate() else { throw RecordingError.noDevice }
        var options = options
        options.area = area
        let frame: CapturedFrame
        if let latest = run?.pipeline.latestFrame, phase == .recording {
            frame = latest
        } else {
            do {
                frame = try await environment.makeSource(window).still()
            } catch is RecordingUnavailable {
                frame = try await StillCapture.drawnFrame(of: window)
            }
        }
        return try StillCapture.png(of: frame, geometry: geometry, options: options)
    }
}

enum RecordingFormat {
    /// `1:05`, `0:08`.
    static func clock(_ seconds: Double) -> String {
        let whole = Int(min(359_999, max(0, seconds.isFinite ? seconds : 0)))
        return "\(whole / 60):" + (whole % 60 < 10 ? "0" : "") + "\(whole % 60)"
    }

    /// `8.4 s`, `1:05`.
    static func length(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds < 60 else { return clock(seconds) }
        return seconds.formatted(.number.precision(.fractionLength(seconds == seconds.rounded() ? 0 : 1))) + " s"
    }
}
