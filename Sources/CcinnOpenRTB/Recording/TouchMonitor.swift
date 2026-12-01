import AppKit

/// Reports the presses on the simulated device while a recording runs. It only watches: every event goes on as it is.
@MainActor
final class TouchMonitor {
    enum Change: Equatable {
        case press(CGPoint)
        case drag(CGPoint)
        case release
    }

    private weak var window: NSWindow?
    private let device: @MainActor () -> CGRect?
    private let report: @MainActor (Change) -> Void
    private var monitor: Any?
    private var isPressed = false

    /// - Parameters:
    ///   - device: where the device shows, window points from the top-left corner.
    ///   - report: window points from the top-left corner.
    init(window: NSWindow, device: @escaping @MainActor () -> CGRect?, report: @escaping @MainActor (Change) -> Void) {
        self.window = window
        self.device = device
        self.report = report
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            // Local monitors run on the main thread.
            MainActor.assumeIsolated { self?.see(event) }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func see(_ event: NSEvent) {
        guard let window, event.window === window else { return }
        let point = CGPoint(x: event.locationInWindow.x, y: window.frame.height - event.locationInWindow.y)
        switch event.type {
        case .leftMouseDown:
            guard device()?.contains(point) == true else { return }
            isPressed = true
            report(.press(point))
        case .leftMouseDragged where isPressed:
            report(.drag(point))
        case .leftMouseUp where isPressed:
            isPressed = false
            report(.release)
        default:
            break
        }
    }
}
