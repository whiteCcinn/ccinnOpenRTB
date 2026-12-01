import AppKit
import CcinnOpenRTBKit
import ImageIO
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

@MainActor
@Suite("Ad recorder", .serialized)
struct AdRecorderTests {
    @MainActor
    private final class Bench {
        let harness: SessionHarness
        let recorder: AdRecorder
        let source: FakeFrameSource
        let locator: FakeLocator
        let window: NSWindow
        let folder = RecordingTestFolder()
        /// The Mac's sleep, for this recorder alone.
        let workspace = NotificationCenter()
        var space: Int64? = 100_000_000_000
        var saved: [RecordingOptions] = []

        init(source: FakeFrameSource? = nil, located: DeviceGeometry? = RecordingPictures.geometry(), patience: Double = 60,
             unavailable: RecordingUnavailable? = nil, options: RecordingOptions = AdRecorderTests.options(), input: ParsedInput? = nil) {
            harness = SessionHarness(input ?? Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]))
            let fake = source ?? FakeFrameSource(picture: RecordingPictures.frame(time: 1))
            self.source = fake
            let locator = FakeLocator(located)
            self.locator = locator
            window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 272), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            var environment = RecorderEnvironment()
            environment.folder = folder.folder
            environment.makeSource = { _ in
                if let unavailable { throw unavailable }
                return fake
            }
            environment.makeLocator = { _, _ in locator }
            environment.workspace = workspace
            environment.tick = .milliseconds(2)
            environment.patience = patience
            environment.loadOptions = { options }
            let box = Box()
            environment.freeSpace = { box.bench?.space }
            environment.saveOptions = { box.bench?.saved.append($0) }
            recorder = AdRecorder(session: harness.session, environment: environment)
            recorder.window = window
            box.bench = self
        }

        @MainActor
        private final class Box {
            weak var bench: Bench?
        }

        func hasRecorded(_ frames: Double = 3) async -> Bool {
            await Wait.until(timeout: .seconds(60)) { recorder.elapsed >= frames / 30 }
        }

        func isIdle() async -> Bool { await Wait.until(timeout: .seconds(60)) { recorder.phase == .idle } }
    }

    private nonisolated static func options(_ change: (inout RecordingOptions) -> Void = { _ in }) -> RecordingOptions {
        var options = RecordingOptions()
        options.sound = false
        change(&options)
        return options
    }

    // MARK: States

    @Test func recordThenStopGivesAMovieToReview() async throws {
        let bench = Bench()
        #expect(bench.recorder.phase == .idle && !bench.recorder.isBusy)
        await bench.recorder.start()
        #expect(bench.recorder.phase == .recording)
        #expect(bench.source.configuration == FrameSourceConfiguration(framesPerSecond: 30, sound: false))
        #expect(await bench.hasRecorded())
        await bench.recorder.stop()
        #expect(bench.recorder.phase == .idle)
        #expect(bench.source.stops == 1)
        let recording = try #require(bench.recorder.reviewed)
        #expect(bench.recorder.recordings == [recording])
        #expect(recording.note == nil && recording.duration > 0.05 && recording.width == 224 && recording.height == 424)
        #expect(FileManager.default.fileExists(atPath: recording.file.path))
        #expect(bench.folder.files == [recording.file.lastPathComponent])
        #expect(bench.recorder.problem == nil)
        bench.recorder.delete(recording)
        #expect(bench.folder.files.isEmpty && bench.recorder.recordings.isEmpty && bench.recorder.reviewed == nil)
    }

    @Test func onlyOneRecordingAtATime() async throws {
        let bench = Bench()
        await bench.recorder.start()
        await bench.recorder.start()
        #expect(bench.source.starts == 1)
        #expect(await bench.hasRecorded())
        await bench.recorder.stop()
        await bench.recorder.stop()
        #expect(bench.recorder.recordings.count == 1)
    }

    @Test func stoppingWhileItStartsRecordsNothing() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let bench = Bench(source: FakeFrameSource(gate: gate, picture: RecordingPictures.frame()))
        let start = Task { await bench.recorder.start() }
        #expect(await Wait.until(timeout: .seconds(60)) { bench.source.starts == 1 })
        #expect(bench.recorder.phase == .starting)
        await bench.recorder.stop()
        open.yield()
        await start.value
        #expect(bench.recorder.phase == .idle && bench.recorder.recordings.isEmpty && bench.recorder.problem == nil)
        #expect(bench.source.stops == 1)
        #expect(bench.folder.files.isEmpty)
    }

    @Test func theNewestFewAreKept() async throws {
        let bench = Bench()
        for _ in 0..<(AdRecorder.keptRecordings + 2) {
            await bench.recorder.start()
            #expect(await bench.hasRecorded(1))
            await bench.recorder.stop()
        }
        #expect(bench.recorder.recordings.count == AdRecorder.keptRecordings)
        #expect(bench.folder.files.count == AdRecorder.keptRecordings, "\(bench.folder.files)")
    }

    // MARK: Ends

    @Test func itStopsAtItsLimit() async throws {
        let bench = Bench(options: Self.options { $0.limit = 1 })
        var problems: [String] = []
        // A virtual machine's encoder refuses a session now and then when many record at once.
        for _ in 0..<5 where bench.recorder.recordings.isEmpty {
            await bench.recorder.start()
            #expect(await bench.isIdle())
            if let problem = bench.recorder.problem { problems.append(problem) }
        }
        let recording = try #require(bench.recorder.recordings.first, "\(problems)")
        #expect(recording.duration >= 0.9 && recording.note?.contains("limit") == true, "\(recording)")
    }

    /// Pictures the encoder has no room for do not count: without any, it ends by the clock.
    @Test func itsLimitIsOfTimeToo() {
        func isOver(recorded: Double, running: Double) -> Bool {
            AdRecorder.hasReachedLimit(30, recorded: recorded, running: running, patience: 5)
        }
        #expect(isOver(recorded: 30, running: 30))
        #expect(!isOver(recorded: 29, running: 34.9), "its first picture came late")
        #expect(isOver(recorded: 2, running: 35))
        #expect(!isOver(recorded: 0, running: 0))
    }

    @Test func noRecordingIsLongerThanTenMinutes() {
        #expect(RecordingOptions.bounded(limit: 99_999) == 600)
        #expect(RecordingOptions.bounded(limit: .infinity) == 120)
        #expect(RecordingOptions.bounded(limit: -3) == 120)
        #expect(RecordingOptions.limits.allSatisfy { $0 <= RecordingOptions.hardLimit })
        #expect(RecordingOptions().limit == 120)
    }

    @Test func anotherDeviceEndsIt() async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded())
        bench.harness.session.device = try #require(DeviceCatalog.all.first { $0.id != bench.harness.session.device.id })
        #expect(await bench.isIdle())
        #expect(bench.recorder.recordings.first?.note?.contains("another device") == true)
    }

    @Test func turningTheDeviceDoesNot() async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded())
        bench.harness.session.landscape = true
        bench.locator.geometry = RecordingPictures.geometry(device: CGRect(x: 100, y: 100, width: 200, height: 100))
        let before = bench.recorder.elapsed
        #expect(await Wait.until(timeout: .seconds(60)) { bench.recorder.elapsed > before + 0.2 })
        #expect(bench.recorder.phase == .recording)
        await bench.recorder.stop()
        #expect(bench.recorder.recordings.first?.width == 224)
    }

    @Test func aSourceThatEndsKeepsWhatWasRecorded() async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded())
        bench.source.end("the capture stopped")
        #expect(await bench.isIdle())
        let recording = try #require(bench.recorder.recordings.first)
        #expect(recording.note?.contains("the capture stopped") == true)
    }

    @Test func aSourceWithoutPicturesIsAProblemAndLeavesNothing() async throws {
        let bench = Bench(source: FakeFrameSource(), patience: 0.05)
        await bench.recorder.start()
        #expect(await bench.isIdle())
        #expect(bench.recorder.recordings.isEmpty)
        #expect(bench.recorder.problem == RecordingError.noFrames.localizedDescription)
        #expect(bench.folder.files.isEmpty, "\(bench.folder.files)")
    }

    @Test func closingTheWindowLeavesNothingUnfinished() async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded())
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: bench.window)
        #expect(bench.recorder.phase == .idle && bench.recorder.recordings.isEmpty)
        #expect(bench.folder.files.isEmpty, "gone at once, as a quit leaves no time: \(bench.folder.files)")
        #expect(await Wait.until(timeout: .seconds(60)) { bench.source.stops == 1 })
    }

    @Test(arguments: [true, false])
    func closingTheWindowWhileItStartsEndsIt(starts: Bool) async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let bench = Bench(source: FakeFrameSource(startError: starts ? nil : RecordingUnavailable.noWindow, gate: gate, picture: RecordingPictures.frame()))
        let start = Task { await bench.recorder.start() }
        #expect(await Wait.until(timeout: .seconds(60)) { bench.source.starts == 1 })
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: bench.window)
        #expect(bench.recorder.phase == .idle)
        open.yield()
        await start.value
        #expect(bench.recorder.phase == .idle && bench.recorder.recordings.isEmpty && bench.recorder.problem == nil)
        #expect(bench.source.stops > 0 && bench.source.configuration == (starts ? FrameSourceConfiguration(framesPerSecond: 30, sound: false) : nil))
        #expect(bench.folder.files.isEmpty, "\(bench.folder.files)")
    }

    @Test func anotherWindowsClosingDoesNotStopIt() async throws {
        let bench = Bench(), other = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded())
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: other.window)
        #expect(bench.recorder.phase == .recording)
        await bench.recorder.stop()
    }

    @Test(arguments: ["sleep", "display", "minimised"])
    func sleepAndHidingKeepWhatWasRecorded(what: String) async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded())
        switch what {
        case "sleep": bench.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        case "display": bench.workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        default: NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: bench.window)
        }
        #expect(await bench.isIdle())
        #expect(bench.recorder.recordings.first?.note?.hasPrefix("Stopped") == true)
    }

    // MARK: Refusals

    @Test func aFullDiskRecordsNothing() async {
        let bench = Bench()
        bench.space = 10_000_000
        await bench.recorder.start()
        #expect(bench.recorder.phase == .idle && bench.source.starts == 0)
        #expect(bench.recorder.problem == RecordingError.notEnoughSpace.localizedDescription)
    }

    @Test func aDiskThatFillsEndsIt() async {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded())
        bench.space = 10_000_000
        #expect(await bench.isIdle())
        #expect(bench.recorder.recordings.first?.note?.contains("disk") == true)
    }

    @Test(arguments: [RecordingUnavailable.systemTooOld, .notAllowed, .noWindow])
    func whereItCannotRecordItSaysWhy(why: RecordingUnavailable) async {
        let bench = Bench(unavailable: why)
        await bench.recorder.start()
        #expect(bench.recorder.phase == .idle)
        #expect(bench.recorder.problem == why.localizedDescription)
        #expect(bench.recorder.problem?.isEmpty == false)
    }

    @Test func aSourceThatDoesNotStartIsAProblem() async {
        let bench = Bench(source: FakeFrameSource(startError: RecordingUnavailable.notAllowed))
        await bench.recorder.start()
        #expect(bench.recorder.phase == .idle && bench.folder.files.isEmpty)
        #expect(bench.recorder.problem?.contains("Screenshot") == true, "the still is offered: \(bench.recorder.problem ?? "")")
    }

    @Test func withoutADeviceThereIsNothingToRecord() async {
        let bench = Bench(located: nil)
        await bench.recorder.start()
        #expect(bench.recorder.phase == .idle && bench.source.starts == 0)
        #expect(bench.recorder.problem == RecordingError.noDevice.localizedDescription)
    }

    // MARK: Stills

    @Test func aStillIsThePictureOfTheDevice() async throws {
        let bench = Bench(source: FakeFrameSource(picture: RecordingPictures.frame()))
        let data = try await bench.recorder.still()
        let image = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(image.width == 224 && image.height == 424)
        #expect(RecordingPictures.pixel(image, x: 112, y: 212) == .device)
        #expect(bench.source.starts == 0, "no recording starts")
    }

    /// No capture: the window as AppKit draws it, never a permission prompt.
    @Test func withoutCaptureAStillIsDrawn() async throws {
        let bench = Bench(unavailable: .systemTooOld)
        bench.window.contentView?.wantsLayer = true
        bench.window.contentView?.layer?.backgroundColor = CGColor(srgbRed: 0, green: 0.5, blue: 0, alpha: 1)
        bench.window.orderFrontRegardless()
        defer { bench.window.orderOut(nil) }
        bench.locator.geometry?.window = bench.window.frame.size
        let data = try await bench.recorder.still()
        let image = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let pixel = RecordingPictures.pixel(image, x: image.width / 2, y: image.height / 2)
        #expect(pixel.green > 90 && pixel.red < 70, "\(pixel)")
    }

    // MARK: Record a render

    @Test func recordARenderRendersAndEndsAfterTheAdIsClosed() async throws {
        let bench = Bench()
        await bench.harness.paste()
        bench.harness.session.placement = .interstitial
        #expect(bench.harness.session.phase == .idle)
        await bench.recorder.start(rendering: true)
        #expect(await Wait.until(timeout: .seconds(60)) { bench.harness.session.phase == .ready })
        #expect(await bench.hasRecorded())
        #expect(bench.recorder.phase == .recording)
        let closed = bench.recorder.elapsed
        bench.harness.session.fireManually(.closed)
        #expect(await bench.isIdle())
        let recording = try #require(bench.recorder.recordings.first)
        #expect(recording.duration > closed + RenderWatch.momentAfterClose / 2, "the publisher app shows for a moment: \(recording.duration), \(closed)")
        #expect(recording.note == nil)
    }

    @Test func optionsAreRemembered() {
        let bench = Bench()
        bench.recorder.options.background = .black
        #expect(bench.saved.last?.background == .black)
        let defaults = UserDefaults(suiteName: "recorder-\(UUID().uuidString)") ?? .standard
        var options = RecordingOptions()
        options.background = .white
        options.shape = .square
        options.sound = false
        options.showsTouches = false
        options.framesPerSecond = 60
        options.limit = 300
        RecordingPreferences.save(options, to: defaults)
        #expect(RecordingPreferences.load(from: defaults) == options)
        #expect(RecordingPreferences.load(from: UserDefaults(suiteName: "recorder-\(UUID().uuidString)") ?? .standard) == RecordingOptions())
        defaults.set(9_000_000.0, forKey: "ccinn.recording.limit")
        defaults.set("purple", forKey: "ccinn.recording.background")
        let odd = RecordingPreferences.load(from: defaults)
        #expect(odd.limit == RecordingOptions.hardLimit && odd.background == .window)
    }

    // MARK: Review

    @Test func theReviewCutsWhenNeeded() async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded(30))
        await bench.recorder.stop()
        let recording = try #require(bench.recorder.reviewed)
        let model = RecordingReviewModel(recording: recording, recorder: bench.recorder)
        #expect(model.isWhole)
        #expect(try await model.movie() == recording.file)
        model.setStart(0.3)
        model.setEnd(0.1)
        #expect(model.range.duration >= TrimRange.shortest - 0.001 && model.range.start >= 0)
        model.setEnd(0.8)
        let cut = try await model.movie()
        #expect(cut != recording.file)
        #expect(abs(try await MovieFacts(cut).duration - model.range.duration) < 0.1)
        #expect(try await model.movie() == cut, "cut once")
        let gif = try #require(await model.makeGIF())
        #expect(gif.bytes > 0 && gif.width == 224 && gif.range == model.range)
        #expect(await model.makeGIF() == gif)
        model.delete()
        #expect(bench.folder.files.isEmpty, "\(bench.folder.files)")
    }

    /// A review that opens again is another model.
    @Test func whatTheReviewMadeBelongsToTheRecording() async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded(15))
        await bench.recorder.stop()
        let recording = try #require(bench.recorder.reviewed)
        func review() -> RecordingReviewModel {
            let model = RecordingReviewModel(recording: recording, recorder: bench.recorder)
            model.setEnd(0.3)
            return model
        }
        let first = review()
        let cut = try await first.movie()
        let gif = try #require(await first.makeGIF())
        let again = review()
        #expect(again.gif == gif)
        #expect(try await again.movie() == cut)
        #expect(await again.makeGIF() == gif)
        again.setEnd(0.4)
        _ = try await again.movie()
        #expect(bench.folder.files.count == 3, "the cut before is replaced: \(bench.folder.files)")
        review().delete()
        #expect(bench.folder.files.isEmpty, "\(bench.folder.files)")
    }

    @Test func whatWasMadeOfARecordingGoesWithIt() async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded(15))
        await bench.recorder.stop()
        let model = RecordingReviewModel(recording: try #require(bench.recorder.reviewed), recorder: bench.recorder)
        model.setEnd(0.3)
        _ = try await model.movie()
        _ = try #require(await model.makeGIF())
        for _ in 0..<AdRecorder.keptRecordings {
            await bench.recorder.start()
            #expect(await bench.hasRecorded(1))
            await bench.recorder.stop()
        }
        #expect(bench.recorder.recordings.count == AdRecorder.keptRecordings)
        #expect(bench.folder.files.count == AdRecorder.keptRecordings, "\(bench.folder.files)")
        #expect(bench.recorder.exports.isEmpty)
    }

    @Test func whatIsMadeTooLateIsNotKept() async throws {
        let bench = Bench()
        await bench.recorder.start()
        #expect(await bench.hasRecorded(1))
        await bench.recorder.stop()
        let recording = try #require(bench.recorder.reviewed)
        let late = try bench.recorder.exportFile(for: recording, type: "mp4")
        try Data("x".utf8).write(to: late)
        bench.recorder.delete(recording)
        let isKept = bench.recorder.updateExports(of: recording) { $0.cut = .init(file: late, range: TrimRange(start: 0, end: 1)) }
        #expect(!isKept)
        #expect(bench.folder.files.isEmpty && bench.recorder.exports.isEmpty, "\(bench.folder.files)")
    }

    @Test func savingReplacesAndAFailedSaveKeepsTheOldFile() throws {
        let folder = RecordingTestFolder()
        let file = try folder.folder.file(named: "new", extension: "mp4")
        let target = folder.folder.folder.appendingPathComponent("target.mp4")
        try Data("old".utf8).write(to: target)
        #expect(throws: (any Error).self) { try RecordingReviewModel.replace(target, with: file) }
        #expect(try Data(contentsOf: target) == Data("old".utf8))
        try Data("new".utf8).write(to: file)
        try RecordingReviewModel.replace(target, with: file)
        #expect(try Data(contentsOf: target) == Data("new".utf8))
        #expect(folder.files == ["new.mp4", "target.mp4"])
    }

    @Test func formats() {
        #expect(RecordingFormat.clock(0) == "0:00" && RecordingFormat.clock(65.9) == "1:05" && RecordingFormat.clock(.nan) == "0:00")
        #expect(RecordingFormat.length(120) == "2:00" && RecordingFormat.length(30) == "30 s")
    }
}

@Suite("Recordings folder")
struct RecordingFolderTests {
    @Test func whatOthersLeftIsRemovedAtLaunchAndItsOwnAtQuit() throws {
        let bench = RecordingTestFolder()
        let manager = FileManager.default
        for process in ["111", "222", "not-a-process"] {
            try manager.createDirectory(at: bench.root.appendingPathComponent(process), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: bench.root.appendingPathComponent(process).appendingPathComponent("a.mp4"))
        }
        let own = try bench.folder.file(named: "mine", extension: "mp4")
        try Data("x".utf8).write(to: own)
        bench.folder.cleanAtLaunch { $0 == 222 }
        let left = try manager.contentsOfDirectory(atPath: bench.root.path)
        #expect(left == ["222"], "another running app keeps its files; an earlier process with this number left these: \(left)")
        _ = try bench.folder.file(named: "mine", extension: "mp4")
        bench.folder.cleanAtQuit()
        #expect(!manager.fileExists(atPath: bench.folder.folder.path))
        bench.folder.cleanAtQuit()
    }

    @Test func runningProcesses() {
        #expect(RecordingFolder.isRunning(ProcessInfo.processInfo.processIdentifier))
        #expect(RecordingFolder.isRunning(1), "another user's")
        #expect(!RecordingFolder.isRunning(0) && !RecordingFolder.isRunning(-1))
    }

    @Test func namesAreNotPathsAndDoNotCollide() throws {
        #expect(RecordingFolder.fileName("../../etc/passwd") == "etc-passwd")
        #expect(RecordingFolder.fileName("") == "Recording" && RecordingFolder.fileName("...") == "Recording")
        #expect(RecordingFolder.fileName(String(repeating: "a", count: 500)).count == 80)
        let bench = RecordingTestFolder()
        let first = try bench.folder.file(named: "a", extension: "mp4")
        try Data().write(to: first)
        let second = try bench.folder.file(named: "a", extension: "mp4")
        #expect(second.lastPathComponent == "a 2.mp4")
        let mode = try FileManager.default.attributesOfItem(atPath: bench.folder.folder.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }

    /// A movie has its final name only once it is complete: until then its workspace has the name.
    @Test func aMovieInTheMakingHasItsName() throws {
        let bench = RecordingTestFolder()
        let first = try bench.folder.file(named: "a", extension: "mp4")
        try FileManager.default.createDirectory(at: first.deletingPathExtension().appendingPathExtension("partial"), withIntermediateDirectories: false)
        #expect(try bench.folder.file(named: "a", extension: "mp4").lastPathComponent == "a 2.mp4")
    }

    @Test func thereIsAlwaysAFreeName() throws {
        let bench = RecordingTestFolder()
        let first = try bench.folder.file(named: "a", extension: "mp4")
        for name in ["a"] + (2..<1_000).map({ "a \($0)" }) {
            try Data().write(to: first.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension("mp4"))
        }
        let names = try (0..<2).map { _ in try bench.folder.file(named: "a", extension: "mp4") }
        #expect(Set(names).count == 2 && names.allSatisfy { $0.pathExtension == "mp4" && !FileManager.default.fileExists(atPath: $0.path) }, "\(names)")
    }
}

@Suite("Record a render")
struct RenderWatchTests {
    /// The watch behind a reference: `#expect` takes no mutating calls.
    private final class Watched {
        private var watch: RenderWatch

        init(startGeneration: Int) { watch = RenderWatch(startGeneration: startGeneration) }

        func shouldStop(_ snapshot: RenderSnapshot, lastTouch: Double?, at time: Double) -> Bool {
            watch.shouldStop(snapshot, lastTouch: lastTouch, at: time)
        }
    }

    private func snapshot(_ change: (inout RenderSnapshot) -> Void) -> RenderSnapshot {
        var snapshot = RenderSnapshot(generation: 5, ad: .onDevice)
        change(&snapshot)
        return snapshot
    }

    @Test func theRenderBeforeItDoesNotEndIt() {
        let watch = Watched(startGeneration: 5)
        #expect(!watch.shouldStop(snapshot { $0.isClosed = true }, lastTouch: nil, at: 0))
        #expect(!watch.shouldStop(snapshot { $0.isClosed = true }, lastTouch: nil, at: 100))
    }

    @Test func aMomentAfterTheAdIsClosed() {
        let watch = Watched(startGeneration: 4)
        #expect(!watch.shouldStop(snapshot { _ in }, lastTouch: nil, at: 50), "a full-screen ad stays until it is closed")
        #expect(!watch.shouldStop(snapshot { $0.isClosed = true }, lastTouch: nil, at: 60))
        let closed = snapshot { $0.isClosed = true }
        let justBefore: Double = 60 + RenderWatch.momentAfterClose - 0.1
        #expect(!watch.shouldStop(closed, lastTouch: nil, at: justBefore))
        #expect(watch.shouldStop(snapshot { $0.isClosed = true }, lastTouch: nil, at: 60 + RenderWatch.momentAfterClose))
    }

    @Test func aVideoEndsAMomentAfterItsEndOrTheLastTouch() {
        let watch = Watched(startGeneration: 4)
        let over = snapshot { $0.hasPlayedOut = true }
        #expect(!watch.shouldStop(over, lastTouch: nil, at: 10))
        #expect(!watch.shouldStop(over, lastTouch: 12, at: 13.5), "its end card is tapped")
        #expect(!watch.shouldStop(snapshot { $0.hasPlayedOut = true; $0.isCovered = true }, lastTouch: 12, at: 40), "the store is looked at")
        #expect(!watch.shouldStop(over, lastTouch: 12, at: 41))
        #expect(watch.shouldStop(over, lastTouch: 12, at: 41 + RenderWatch.momentAfterEnd))
    }

    @Test func aBannerEndsWhenNothingIsDoneToIt() {
        let watch = Watched(startGeneration: 4)
        let banner = snapshot { $0.staysOnDevice = true }
        #expect(!watch.shouldStop(banner, lastTouch: nil, at: 0))
        #expect(!watch.shouldStop(banner, lastTouch: 10, at: 16))
        #expect(watch.shouldStop(banner, lastTouch: 10, at: 10 + RenderWatch.quietTime))
    }

    @Test func anAdThatIsNotShownEndsIt() {
        let watch = Watched(startGeneration: 4)
        #expect(!watch.shouldStop(snapshot { $0.ad = .none }, lastTouch: nil, at: 0), "being prepared")
        #expect(!watch.shouldStop(snapshot { $0.ad = .notShown }, lastTouch: nil, at: 5))
        #expect(watch.shouldStop(snapshot { $0.ad = .notShown }, lastTouch: nil, at: 7))
    }

    /// A pod is over when each of its ads is: played, skipped or failed.
    @MainActor
    @Test func aPodIsOverWhenItsLastAdIs() async {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.vast(.xml("<VAST/>")), format: .video)]), resolved: Fixtures.vast(ads: 2))
        await harness.paste()
        harness.session.placement = .interstitial
        await harness.renderAndWait()
        #expect(harness.session.phase == .ready)
        #expect(!RenderSnapshot(harness.session).hasPlayedOut)
        harness.session.fireManually(.video(.complete, adIndex: 0))
        #expect(!RenderSnapshot(harness.session).hasPlayedOut)
        harness.session.fireManually(.video(.skip, adIndex: 1))
        #expect(RenderSnapshot(harness.session).hasPlayedOut)
        #expect(!RenderSnapshot(harness.session).staysOnDevice)
    }
}

@Suite("Recording from the command line")
struct RecordLaunchTests {
    private func launch(_ arguments: String...) throws -> RecordLaunch? { try RecordLaunch(arguments: ["app"] + arguments) }

    @Test func nothingIsRecordedUnasked() throws {
        #expect(try launch("--sample", "x") == nil)
    }

    @Test func theArguments() throws {
        let plain = try #require(try launch("--record", "/tmp/a.mp4"))
        #expect(plain.format == .mp4 && plain.file.path == "/tmp/a.mp4" && plain.seconds == nil && plain.steps.isEmpty)
        #expect(plain.options.shape == .device && plain.options.background == .window && !plain.options.sound && plain.options.showsTouches)
        let full = try #require(try launch("--record", "/tmp/a.MP4", "--record-seconds", "8.5", "--record-steps", "wait 2; tap 200,640; rotate", "--record-background",
                                           "white", "--record-fps", "60", "--record-sound", "--record-no-touches", "--record-area", "window", "--record-window", "1500x900"))
        #expect(full.seconds == 8.5 && full.steps == [.wait(2), .tap(CGPoint(x: 200, y: 640)), .rotate])
        #expect(full.options.background == .white && full.options.framesPerSecond == 60 && full.options.sound && !full.options.showsTouches)
        #expect(full.options.shape == .device, "the whole window keeps its shape")
        #expect(try launch("--record", "/tmp/a.mp4", "--record-steps", "wait 1; rotate")?.options.shape == .square, "a device that turns")
        #expect(full.options.area == .window && full.windowSize == CGSize(width: 1_500, height: 900))
        let gif = try #require(try launch("--record", "/tmp/a.gif", "--record-sound", "--record-width", "99999", "--record-seconds", "nan", "--record-window", "1x1"))
        #expect(gif.format == .gif && !gif.options.sound && gif.gifWidth == 1_200 && gif.seconds == nil && gif.windowSize == nil)
        #expect(try launch("--record", "/tmp/a.mp4", "--record-seconds", "99999")?.options.boundedLimit == 600)
    }

    @Test func badArgumentsAreRefused() {
        #expect(throws: RecordLaunch.Refusal.format) { try launch("--record") }
        #expect(throws: RecordLaunch.Refusal.format) { try launch("--record", "--sample") }
        #expect(throws: RecordLaunch.Refusal.format) { try launch("--record", "/tmp/a.mov") }
        #expect(throws: RecordLaunch.Refusal.steps("jump")) { try launch("--record", "/tmp/a.mp4", "--record-steps", "wait 1; jump") }
    }

    /// Documentation media are made of built-in samples, and never with trackers that are sent.
    @Test func realModeAndOtherInputAreRefused() throws {
        let samples = [Sample(id: "known", title: "", group: "", response: "{}")]
        let record = try #require(try launch("--record", "/tmp/a.mp4"))
        func check(_ arguments: String...) throws { try record.check(LaunchOptions(arguments: ["app"] + arguments), samples: samples) }
        try check("--sample", "known")
        try check("--sample", "known", "--mode", "offline")
        #expect(throws: RecordLaunch.Refusal.realMode) { try check("--sample", "known", "--mode", "real") }
        #expect(throws: RecordLaunch.Refusal.sample) { try check("--sample", "unknown") }
        #expect(throws: RecordLaunch.Refusal.sample) { try check() }
        #expect(throws: RecordLaunch.Refusal.device("nokia")) { try check("--sample", "known", "--device", "nokia") }
        #expect(!LaunchOptions(arguments: ["app", "--record", "/tmp/a.mp4"]).isEmpty, "a recording without a sample is answered, not ignored")
    }

    @Test(arguments: [("wait 2", RecordStep.wait(2)), ("tap 10,20", .tap(CGPoint(x: 10, y: 20))), ("press 30,4", .press(CGPoint(x: 30, y: 4))), ("TAP:10,20", .tap(CGPoint(x: 10, y: 20))),
                      ("drag 1,2 3,4", .drag(CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4))), ("rotate", .rotate), ("fold", .fold), ("back", .back),
                      ("render", .render), ("close", .close), ("scroll -200", .scroll(-200)), ("visibility 0.5", .visibility(0.5)), ("zoom fit", .zoom(.fit)),
                      ("zoom 1.5", .zoom(.scale(1.5)))])
    func steps(text: String, step: RecordStep) {
        #expect(RecordStep(text) == step)
    }

    @Test(arguments: ["", "wait", "wait -1", "wait nan", "wait 99999", "tap", "tap 1", "tap 1,", "tap a,b", "tap inf,2", "press", "press 5", "press 1,nan", "drag 1,2", "zoom", "zoom -1", "visibility 2", "rotate 3", "device iphone-duo"])
    func notSteps(text: String) {
        #expect(RecordStep(text) == nil)
    }

    @Test func manySteps() throws {
        #expect(try RecordStep.parse("").isEmpty)
        #expect(try RecordStep.parse(" ; wait 1 ;\n back; ") == [.wait(1), .back])
        #expect(try RecordStep.parse(Array(repeating: "back", count: 5_000).joined(separator: ";")).count == RecordStep.limit)
    }
}
