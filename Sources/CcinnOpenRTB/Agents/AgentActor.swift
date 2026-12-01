import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit

/// Why an agent may not do something.
struct AgentRefusal: Error, Equatable {
    var code: String
    var text: String

    static let notMarked = AgentRefusal(code: "window_not_allowed", text: "The user has not let agents use this window (the agent button in its toolbar). Render without `session` to use a window of the agents' own.")
    static let realMode = AgentRefusal(code: "real_mode", text: "This session is in Real mode: no tool acts in it, and none can change that. Ask the user, or render in a window of the agents' own.")
    static let confirming = AgentRefusal(code: "user_is_deciding", text: "The app is asking the user something in this window (Real mode, or following a click). Nothing is done until they answered.")
    static let closed = AgentRefusal(code: "window_closed", text: "The window was closed.")
    static let offline = AgentRefusal(code: "offline", text: "This window is Offline, and only the user can change that. Use `new_window`, or leave `offline` out to render what loads without the network.")
    static let rendersOff = AgentRefusal(code: "reading_only", text: "The user lets agents read only. To render, they turn on Settings ▸ Coding agents ▸ “Also render what they send”.")
}

/// The only place where agents act on a session. What it cannot do is not in it: there is no way from here into Real mode, out
/// of Offline, to a notice or any other tracker sent, to following a click's redirects, to a file.
///
/// Every act is checked in the same turn it happens in (`check`): what was allowed before an `await` may not be after it.
@MainActor
struct AgentActor {
    private let entry: AgentSessions.Entry
    private let sessions: AgentSessions
    private let access: @MainActor () -> AgentAccess
    private let agentName: String

    init(_ entry: AgentSessions.Entry, in sessions: AgentSessions, access: @escaping @MainActor () -> AgentAccess, agentName: String) {
        self.entry = entry
        self.sessions = sessions
        self.access = access
        self.agentName = agentName
    }

    /// The session, when an agent may act in it now.
    func check() throws(AgentRefusal) -> AdSession {
        guard access().allows(.acting) else { throw .rendersOff }
        guard let session = entry.session else { throw .closed }
        guard sessions.agentsMayUse(entry) else { throw .notMarked }
        guard session.mode != .real else { throw .realMode }
        guard session.realModeConfirmation == nil, session.followConfirmation == nil, entry.window?.attachedSheet == nil else { throw .confirming }
        return session
    }

    /// What `render` takes.
    struct RenderOrder {
        var response: String
        var request: String
        var device: DeviceProfile?
        var placement: Placement?
        var bid: String?
        /// Stricter only: an agent cannot leave Offline.
        var offline = false
    }

    /// Puts the documents into the window and renders the bid, in the mode the window is in.
    /// - Returns: the play it started.
    func render(_ order: RenderOrder) async throws(AgentRefusal) -> AdSession {
        var session = try check()
        // The last ad goes before its device or input changes under it.
        if session.phase != .idle { session.reset() }
        if order.offline, !session.monitor.offline { session.useOfflineMode() }
        session.responseText = order.response
        session.requestText = order.request
        if let device = order.device { session.device = device }
        await session.parseNow()
        do throws(AgentRefusal) {
            session = try check()
            // Someone typed meanwhile: what they typed is not rendered for an agent.
            guard session.responseText == order.response, session.requestText == order.request else { throw AgentRefusal.confirming }
        } catch {
            note("put a response into this window; it was not rendered", session)
            throw error
        }
        if let bid = order.bid, let candidate = session.parsed.candidates.first(where: { $0.id == bid || $0.bidID == bid }) {
            session.selectedCandidateID = candidate.id
        }
        if let placement = order.placement { session.placement = placement }
        session.render()
        // In the play it started.
        note("renders a response it sends", session)
        return session
    }

    func back() throws(AgentRefusal) {
        let session = try check()
        note("goes back", session)
        session.returnToApp()
        session.dismissClickThroughNotice()
    }

    func rotate() throws(AgentRefusal) {
        let session = try check()
        guard session.device.family != .ctv else { return }
        note("rotates the device", session)
        session.landscape.toggle()
    }

    func setInView(_ fraction: Double) throws(AgentRefusal) {
        let session = try check()
        note("sets \(Int((min(1, max(0, fraction)) * 100).rounded())) % of the ad in view", session)
        session.setVisibleFraction(fraction)
    }

    /// Closes the ad, as its close button does.
    func close() throws(AgentRefusal) {
        let session = try check()
        note("closes the ad", session)
        session.fireManually(.closed)
    }

    /// A tap at a point of the device's screen.
    /// - Returns: why there was nothing to tap; `nil`: it was tapped.
    func tap(x: Double, y: Double) throws(AgentRefusal) -> String? {
        let session = try check()
        guard let window = entry.window else { return "The session has no window." }
        let point = CGPoint(x: x, y: y)
        let screen = session.layout.contentFrame
        guard point.x >= 0, point.y >= 0, point.x <= screen.width, point.y <= screen.height else {
            return "(\(Int(x)), \(Int(y))) is outside the screen, which is \(Int(screen.width))×\(Int(screen.height)) points."
        }
        guard let device = DeviceOnScreen(window: window, layout: session.layout),
              let target = device.windowPoint(of: CGPoint(x: screen.minX + x, y: screen.minY + y)) else {
            return "The device is not on the screen at that point (the window is hidden, or scrolled)."
        }
        note("taps (\(Int(x)), \(Int(y)))", session)
        AgentTap.post(at: target, in: window, canvas: device.hosting)
        return nil
    }

    /// A row in the session's log for what an agent does.
    private func note(_ what: String, _ session: AdSession) {
        session.log("\(agentName) \(what)", origin: Self.origin, outcome: .note)
    }

    static let origin = "agent"
}

/// A press and its release, through the event queue: a control that tracks the mouse finds the release there and cannot hang
/// the app. The window need not be in front.
@MainActor
enum AgentTap {
    /// How long the device takes a click also while another app is active.
    private static let firstClickTime: Duration = .milliseconds(500)

    static func post(at point: CGPoint, in window: NSWindow, canvas: CanvasHostingView?) {
        if let canvas, !canvas.takesFirstClick {
            canvas.takesFirstClick = true
            Task { [weak canvas] in
                try? await Task.sleep(for: firstClickTime)
                canvas?.takesFirstClick = false
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        for (type, offset, pressure) in [(NSEvent.EventType.leftMouseDown, 0.0, Float(1)), (.leftMouseUp, 0.08, 0)] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: now + offset, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: pressure) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }
}

/// Where the simulated device is in a window.
@MainActor
struct DeviceOnScreen {
    private let window: NSWindow
    private let canvas: CanvasScrollView
    private let style: DeviceFrameStyle
    private let scale: CGFloat

    init?(window: NSWindow, layout: ScreenLayout) {
        guard let root = window.contentView, let canvas = Self.canvas(in: root), canvas.appliedScale.isFinite, canvas.appliedScale > 0 else { return nil }
        self.window = window
        self.canvas = canvas
        style = DeviceFrameStyle(layout: layout)
        scale = canvas.appliedScale
    }

    var hosting: CanvasHostingView { canvas.hosting }

    /// The device with its frame, in the canvas' document.
    private var frame: CGRect {
        let padding = ZoomableCanvasLayout.padding * scale
        return CGRect(x: padding, y: padding, width: style.outerSize.width * scale, height: style.outerSize.height * scale)
    }

    /// A point of the screens' canvas (`ScreenLayout`), in window coordinates; `nil`: it is not visible.
    func windowPoint(of point: CGPoint) -> CGPoint? {
        let document = CGPoint(x: frame.minX + (style.canvasOrigin.x + point.x) * scale, y: frame.minY + (style.canvasOrigin.y + point.y) * scale)
        guard canvas.documentVisibleRect.contains(document) else { return nil }
        return canvas.hosting.convert(document, to: nil)
    }

    /// The device's part of the window that is visible, in the coordinates of `view`.
    func visibleFrame(in view: NSView) -> CGRect? {
        let visible = frame.intersection(canvas.documentVisibleRect)
        guard !visible.isEmpty else { return nil }
        return canvas.hosting.convert(visible, to: view)
    }

    private static func canvas(in view: NSView) -> CanvasScrollView? {
        if let found = view as? CanvasScrollView { return found }
        for child in view.subviews {
            if let found = canvas(in: child) { return found }
        }
        return nil
    }
}
