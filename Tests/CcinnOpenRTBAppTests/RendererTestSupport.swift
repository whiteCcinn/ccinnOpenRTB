import AppKit
import AVFoundation
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
@testable import CcinnOpenRTB

/// A transport that fails every request: renderer tests must never reach the network.
struct OfflineTransport: HTTPTransport {
    struct Offline: Error {}

    func perform(_ request: HTTPRequest) async throws -> HTTPResponse {
        throw Offline()
    }
}

/// A host that records everything the renderers report.
@MainActor
final class RecordingHost: AdRenderingHost {
    struct Navigation: Equatable {
        var url: String
        var trigger: String
        /// Set when a VAST companion's own document opened it (`navigate(to:trigger:source:vastAdIndex:)`).
        var vastAdIndex: Int?
    }

    struct NotFound: Error {}

    let monitor: NetworkMonitor
    var device: DeviceProfile
    private(set) var events: [AdLifecycleEvent] = []
    private(set) var navigations: [Navigation] = []
    private(set) var statuses: [PlaybackStatus] = []
    private(set) var logs: [RendererLogEntry] = []
    var contents: [String: Data] = [:]

    init(device: DeviceProfile = RendererFixtures.phone) {
        monitor = NetworkMonitor(transport: OfflineTransport(), publishInterval: .zero)
        self.device = device
    }

    /// The playhead of the last `playbackChanged` when each event was reported (what the host's `[ADPLAYHEAD]` reads).
    private(set) var playheadAtEvents: [Double?] = []

    func report(_ event: AdLifecycleEvent) {
        events.append(event)
        playheadAtEvents.append(statuses.last?.playhead)
    }

    private(set) var forcedOrientations: [ForcedOrientation?] = []
    func forceOrientation(_ orientation: ForcedOrientation?) { forcedOrientations.append(orientation) }

    func navigate(to url: String, trigger: String, source: String) { navigations.append(Navigation(url: url, trigger: trigger)) }

    func navigate(to url: String, trigger: String, source: String, vastAdIndex: Int) {
        navigations.append(Navigation(url: url, trigger: trigger, vastAdIndex: vastAdIndex))
    }

    /// Fetch through the monitor (samples, `data:`) instead of `contents`.
    var fetchesThroughMonitor = false

    struct Fetch: Equatable {
        var url: String
        var trigger: String
        var source: String
    }

    private(set) var fetches: [Fetch] = []

    /// How long `fetchContent` takes (a hanging image server).
    var fetchDelay: Duration?

    func fetchContent(_ url: String, trigger: String, source: String) async throws -> Data {
        fetches.append(Fetch(url: url, trigger: trigger, source: source))
        if let fetchDelay { try await Task.sleep(for: fetchDelay) }
        if fetchesThroughMonitor {
            return try await monitor.fetchContent(url, trigger: trigger, source: source, parentID: nil, userAgent: device.userAgent).data
        }
        guard let data = contents[url] else { throw NotFound() }
        return data
    }

    func playbackChanged(_ status: PlaybackStatus) { statuses.append(status) }

    func rendererLog(_ entry: RendererLogEntry) { logs.append(entry) }

    /// What the session would list after dispatching Real-mode script trackers.
    var scriptTrackers: [ScriptTracker] = []

    /// What `resolveVAST` answers (tests pin the resolution; the session's resolver is covered by the session suites).
    var vastResolution = ResolvedVAST()
    private(set) var resolvedSources: [VASTSource] = []

    func resolveVAST(_ source: VASTSource) async -> ResolvedVAST {
        resolvedSources.append(source)
        return vastResolution
    }

    /// The VAST events reported for one pod ad, in order.
    func videoEvents(adIndex: Int) -> [VASTEvent] {
        events.compactMap { event in
            if case let .video(videoEvent, index) = event, index == adIndex { return videoEvent }
            return nil
        }
    }
}

/// A playback engine driven by the test.
@MainActor
final class FakeEngine: PlaybackEngine {
    var onEvent: ((PlaybackEngineEvent) -> Void)?
    var avPlayer: AVPlayer? { nil }
    private(set) var loaded: [URL] = []
    private(set) var isPlaying = false
    private(set) var muted: Bool?
    private(set) var stops = 0

    func load(_ url: URL) { loaded.append(url) }
    func play() { isPlaying = true }
    func pause() { isPlaying = false }
    func setMuted(_ muted: Bool) { self.muted = muted }

    func stop() {
        isPlaying = false
        stops += 1
    }

    func send(_ event: PlaybackEngineEvent) { onEvent?(event) }

    /// Ticks from `from` to `to` (inclusive) every `step` seconds.
    func tick(from: Double, to: Double, step: Double = 0.1) {
        var playhead = from
        while playhead <= to + 1e-9 {
            send(.tick(playhead))
            playhead += step
        }
    }
}

enum Wait {
    /// Polls `condition` on the main actor until it holds (or fails the wait after `timeout`).
    @MainActor
    static func until(timeout: Duration = .seconds(60), _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            if clock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return true
    }

    /// The same for a condition that has to ask the web view.
    @MainActor
    static func until(timeout: Duration = .seconds(60), _ condition: () async -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while await !condition() {
            if clock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }
}

/// A window with `view` filling its content; clicks are given in content coordinates (origin top-left).
@MainActor
final class ClickWindow {
    /// The test's app is never active, and AppKit gives the click that activates an app only to views that ask for it:
    /// SwiftUI's buttons do, its gestures do not. Without this, no tap gesture ever sees a test's click.
    private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
        var deliversToGestures = true

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { deliversToGestures || super.acceptsFirstMouse(for: event) }
    }

    let window: NSWindow
    let size: CGSize

    /// - Parameter deliversToGestures: `false`: only buttons see the clicks.
    init(_ view: some View, size: CGSize, deliversToGestures: Bool = true) {
        self.size = size
        let hosting = FirstMouseHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.deliversToGestures = deliversToGestures
        hosting.frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size), styleMask: [.titled],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        window.makeKey()
    }

    /// A press handled this fast is a tap to SwiftUI. Its tap gesture drops a press released too late on the wall clock
    /// (measured: 0.5 s is a tap, 0.8 s is not; event timestamps do not matter), so a stalled runner can lose one.
    static let certainTap: TimeInterval = 0.3

    /// - Returns: how long the press and its release took to handle.
    @discardableResult
    func click(x: CGFloat, y: CGFloat) -> TimeInterval {
        timed {
            send(.leftMouseDown, CGPoint(x: x, y: y))
            send(.leftMouseUp, CGPoint(x: x, y: y))
        }
    }

    /// Press at `start`, drag to `end` in `steps` moves, release there.
    /// - Returns: how long all of it took to handle.
    @discardableResult
    func drag(from start: CGPoint, to end: CGPoint, steps: Int = 8) -> TimeInterval {
        timed {
            send(.leftMouseDown, start)
            for step in 1...max(1, steps) {
                let part = CGFloat(step) / CGFloat(max(1, steps))
                send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
            }
            send(.leftMouseUp, end)
        }
    }

    private func timed(_ press: () -> Void) -> TimeInterval {
        let start = ProcessInfo.processInfo.systemUptime
        press()
        return ProcessInfo.processInfo.systemUptime - start
    }

    func send(_ type: NSEvent.EventType, _ point: CGPoint) {
        if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                          eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
            window.sendEvent(event)
        }
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }
}

enum TestImages {
    /// A solid PNG of `width` × `height` pixels.
    static func png(width: Int = 4, height: Int = 2) -> Data {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else { return Data() }
        for x in 0..<width {
            for y in 0..<height { bitmap.setColor(.systemTeal, atX: x, y: y) }
        }
        return bitmap.representation(using: .png, properties: [:]) ?? Data()
    }
}

/// Keeps a test's hosts alive for the whole test. Renderer models hold their host weakly (in the app the session and the
/// views own it): a test that drops the host it was handed — `let (model, _, engine) = make()` — would see the player
/// stop before it loads anything, and a wait time out (the "flaky" first-run timeouts during integration were exactly this).
@MainActor
final class KeepAlive {
    private var objects: [AnyObject] = []

    func hold<Object: AnyObject>(_ object: Object) -> Object {
        objects.append(object)
        return object
    }
}
