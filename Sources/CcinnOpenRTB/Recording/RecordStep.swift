import AppKit
import RTBKit

/// What a scripted recording does, in order: `wait 2; tap 200,640; drag 300,400 60,400; back; rotate; press 1180,60`.
/// Points are the device's, from its screens' top-left corner; those of `press` are the window's, from its own.
enum RecordStep: Equatable {
    case wait(Double)
    case tap(CGPoint)
    case press(CGPoint)
    case drag(CGPoint, CGPoint)
    case rotate
    case fold
    case back
    case render
    case close
    case scroll(Double)
    case visibility(Double)
    case zoom(ZoomSetting)

    static let limit = 200

    static func parse(_ text: String) throws -> [RecordStep] {
        let parts = text.split(whereSeparator: { $0 == ";" || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return try parts.prefix(limit).map { part in
            guard let step = RecordStep(part) else { throw RecordLaunch.Refusal.steps(part) }
            return step
        }
    }

    init?(_ text: String) {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0 == ":" }).map(String.init)
        guard let name = words.first?.lowercased() else { return nil }
        let arguments = Array(words.dropFirst())
        let number = arguments.count == 1 ? Double(arguments[0]).flatMap { $0.isFinite ? $0 : nil } : nil
        switch (name, arguments.count) {
        case ("wait", 1):
            guard let number, (0...RecordingOptions.hardLimit).contains(number) else { return nil }
            self = .wait(number)
        case ("tap", 1):
            guard let point = Self.point(arguments[0]) else { return nil }
            self = .tap(point)
        case ("press", 1):
            guard let point = Self.point(arguments[0]) else { return nil }
            self = .press(point)
        case ("drag", 2):
            guard let start = Self.point(arguments[0]), let end = Self.point(arguments[1]) else { return nil }
            self = .drag(start, end)
        case ("rotate", 0): self = .rotate
        case ("fold", 0): self = .fold
        case ("back", 0): self = .back
        case ("render", 0): self = .render
        case ("close", 0): self = .close
        case ("scroll", 1):
            guard let number else { return nil }
            self = .scroll(number)
        case ("visibility", 1):
            guard let number, (0...1).contains(number) else { return nil }
            self = .visibility(number)
        case ("zoom", 1):
            if arguments[0].lowercased() == "fit" {
                self = .zoom(.fit)
            } else if let number, number > 0 {
                self = .zoom(.scale(ZoomSetting.clamped(number)))
            } else {
                return nil
            }
        default: return nil
        }
    }

    private static func point(_ text: String) -> CGPoint? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false).map { Double($0) }
        guard parts.count == 2, let x = parts[0], let y = parts[1], x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }
}

/// Plays steps on a window's device. Presses are mouse events posted to the app, as the user's are.
@MainActor
struct RecordStepPlayer {
    private static let press: Duration = .milliseconds(90)
    private static let frame: Duration = .milliseconds(16)

    let session: AdSession
    let window: NSWindow

    func play(_ steps: [RecordStep], whilst goOn: () -> Bool) async {
        let locator = DeviceLocator(window: window) { [weak session] in session?.layout }
        locator.takeFirstClicks()
        for step in steps where goOn() {
            await play(step, locator: locator, whilst: goOn)
        }
    }

    private func play(_ step: RecordStep, locator: DeviceLocator, whilst goOn: () -> Bool) async {
        switch step {
        case let .wait(seconds):
            let end = RecordingClock.now() + seconds
            while goOn(), RecordingClock.now() < end { try? await Task.sleep(for: Self.frame) }
        case let .tap(point):
            await drag(from: point, to: point, moves: 0, locator: locator)
        case let .press(point):
            let location = CGPoint(x: point.x, y: window.frame.height - point.y)
            post(.leftMouseDown, atWindowPoint: location)
            try? await Task.sleep(for: Self.press)
            post(.leftMouseUp, atWindowPoint: location)
        case let .drag(start, end):
            await drag(from: start, to: end, moves: 24, locator: locator)
        case .rotate: session.landscape.toggle()
        case .fold: session.folded.toggle()
        case .back: session.returnToApp()
        case .render: session.render()
        case .close: session.fireManually(.closed)
        case let .scroll(delta): await scroll(by: -delta)
        case let .visibility(fraction): session.setVisibleFraction(fraction)
        case let .zoom(zoom): session.zoom = zoom
        }
    }

    private func drag(from start: CGPoint, to end: CGPoint, moves: Int, locator: DeviceLocator) async {
        post(.leftMouseDown, at: start, locator: locator)
        if moves == 0 { try? await Task.sleep(for: Self.press) }
        for move in 0..<moves {
            try? await Task.sleep(for: Self.frame)
            let part = Double(move + 1) / Double(moves)
            post(.leftMouseDragged, at: CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part), locator: locator)
        }
        post(.leftMouseUp, at: end, locator: locator)
    }

    /// A finger's scroll, not a jump.
    private func scroll(by delta: Double) async {
        let moves = 30
        for move in 0..<moves {
            let part = Double(move) / Double(moves)
            let share = 2 * (1 - part) / Double(moves + 1)
            session.scrollFeed(by: delta * share)
            try? await Task.sleep(for: Self.frame)
        }
    }

    private func post(_ type: NSEvent.EventType, at point: CGPoint, locator: DeviceLocator) {
        guard let location = locator.windowPoint(ofScreenPoint: point) else { return }
        post(type, atWindowPoint: location)
    }

    private func post(_ type: NSEvent.EventType, atWindowPoint location: CGPoint) {
        guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                             pressure: type == .leftMouseUp ? 0 : 1) else { return }
        NSApp.postEvent(event, atStart: false)
    }
}
