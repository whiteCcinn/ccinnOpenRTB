import AppKit
import CcinnOpenRTBKit
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The Record button in the header and the review: they draw (smoke), and with `CCINN_RECORDING_SNAPSHOTS=<dir>` they are
/// written as PNGs, for looking at them.
@MainActor
@Suite("Recording views", .serialized)
struct RecordingViewsTests {
    private static func png(of view: some View, size: CGSize, dark: Bool, name: String, settle: Duration = .milliseconds(150),
                            ready: @MainActor () -> Bool = { true }) async throws -> NSBitmapImageRep {
        let window = ClickWindow(view.environment(\.colorScheme, dark ? .dark : .light).background(Color(nsColor: .windowBackgroundColor)), size: size)
        defer { window.close() }
        window.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        _ = await Wait.until(timeout: .seconds(20), ready)
        try await Task.sleep(for: settle)
        let content = try #require(window.window.contentView)
        content.layoutSubtreeIfNeeded()
        let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        if let directory = ProcessInfo.processInfo.environment["CCINN_RECORDING_SNAPSHOTS"] {
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return bitmap
    }

    private static func pixels(of bitmap: NSBitmapImageRep, matching: (NSColor) -> Bool) -> Int {
        var count = 0
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) where bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB).map(matching) == true { count += 1 }
        }
        return count
    }

    private static func environment(_ folder: RecordingTestFolder, source: FakeFrameSource) -> RecorderEnvironment {
        var environment = RecorderEnvironment()
        environment.folder = folder.folder
        environment.freeSpace = { nil }
        environment.makeSource = { _ in source }
        let locator = FakeLocator(RecordingPictures.geometry())
        environment.makeLocator = { _, _ in locator }
        environment.tick = .milliseconds(5)
        environment.saveOptions = { _ in }
        environment.loadOptions = {
            var options = RecordingOptions()
            options.sound = false
            return options
        }
        return environment
    }

    @Test(arguments: [false, true])
    func theButtonIsRedWithTheTimeWhileRecording(dark: Bool) async throws {
        let folder = RecordingTestFolder()
        let source = FakeFrameSource(picture: RecordingPictures.frame(time: 1))
        let recorder = AdRecorder(session: SessionHarness(Fixtures.input([])).session, environment: Self.environment(folder, source: source))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        recorder.window = window
        func isRed(_ color: NSColor) -> Bool { color.redComponent > color.greenComponent + 0.3 && color.redComponent > color.blueComponent + 0.3 }
        let size = CGSize(width: 160, height: 44)
        let idle = try await Self.png(of: RecordButtons(recorder: recorder), size: size, dark: dark, name: "button-idle")
        await recorder.start()
        #expect(await Wait.until(timeout: .seconds(60)) { recorder.elapsed >= 1 })
        let recording = try await Self.png(of: RecordButtons(recorder: recorder), size: size, dark: dark, name: "button-recording")
        await recorder.stop()
        let before = Self.pixels(of: idle, matching: isRed), after = Self.pixels(of: recording, matching: isRed)
        #expect(before > 10, "a red dot: \(before)")
        #expect(after > before * 3, "a red button: \(after), \(before)")
    }

    /// The header at the pane's smallest width, with the device that has the most controls.
    @Test(arguments: [false, true])
    func theHeaderHasTheButton(dark: Bool) async throws {
        let session = SessionHarness(Fixtures.input([])).session
        session.device = try #require(DeviceCatalog.all.first { $0.family == .foldable })
        let bitmap = try await Self.png(of: SimulatorPane(session: session), size: CGSize(width: 520, height: 500), dark: dark, name: "header")
        #expect(bitmap.pixelsWide > 0)
    }

    @Test(arguments: [false, true])
    func theReviewDraws(dark: Bool) async throws {
        let folder = RecordingTestFolder()
        let source = FakeFrameSource(picture: RecordingPictures.frame(time: 1))
        let recorder = AdRecorder(session: SessionHarness(Fixtures.input([])).session, environment: Self.environment(folder, source: source))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        recorder.window = window
        await recorder.start()
        #expect(await Wait.until(timeout: .seconds(60)) { recorder.elapsed >= 0.5 })
        await recorder.stop(.limit)
        let recording = try #require(recorder.reviewed)
        let bitmap = try await Self.png(of: RecordingReview(recording: recording, recorder: recorder).fixedSize(), size: CGSize(width: 380, height: 600), dark: dark,
                                        name: "review", settle: .milliseconds(600))
        let accent = Self.pixels(of: bitmap) { $0.blueComponent > $0.redComponent + 0.25 }
        #expect(accent > 20, "the cut's handles: \(accent)")
        #expect(RecordingReview.privacyNote.contains("nothing is uploaded"))
    }
}
