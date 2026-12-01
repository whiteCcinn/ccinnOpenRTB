import AppKit
import CcinnOpenRTBKit
import Observation
import RTBKit
import SwiftUI

/// The app's windows as agents see them: an id each, and which ones the user lets them use.
@MainActor
@Observable
final class AgentSessions {
    static let shared = AgentSessions()

    @MainActor
    final class Entry: Identifiable {
        let id: String
        weak var session: AdSession?
        weak var window: NSWindow?
        /// Opened for an agent.
        let isAgentWindow: Bool
        /// Orders the windows by use.
        fileprivate(set) var lastUsed: Int

        fileprivate init(id: String, session: AdSession, isAgentWindow: Bool, lastUsed: Int) {
            self.id = id
            self.session = session
            self.isAgentWindow = isAgentWindow
            self.lastUsed = lastUsed
        }
    }

    private(set) var entries: [Entry] = []
    /// The windows agents may act in, by the user's mark (an agent's own window has it from the start).
    private var marked: Set<String> = []
    @ObservationIgnored private var lastNumber = 0
    @ObservationIgnored private var uses = 0
    /// Opens a window for the request with this id (`openWindow`, as the last main window had it).
    @ObservationIgnored var openWindow: (@MainActor (UUID) -> Void)?
    /// Windows asked for that have not come up, and who waits for them.
    @ObservationIgnored private var awaited: [(id: UUID, waiter: CheckedContinuation<Entry?, Never>)] = []

    init() {}

    // MARK: Windows

    /// A main window appeared.
    /// - Parameter request: what it was opened for; `nil`: the user opened it, and no agent gets it by waiting for one.
    func register(_ session: AdSession, for request: UUID? = nil) {
        guard entry(of: session) == nil else { return }
        prune()
        let index = request.flatMap { id in awaited.firstIndex { $0.id == id } }
        lastNumber &+= 1
        uses &+= 1
        let entry = Entry(id: "S\(lastNumber)", session: session, isAgentWindow: index != nil, lastUsed: uses)
        entries.append(entry)
        guard let index else { return }
        marked.insert(entry.id)
        awaited.remove(at: index).waiter.resume(returning: entry)
    }

    func unregister(_ session: AdSession) {
        entries.removeAll { $0.session === session || $0.session == nil }
        marked.formIntersection(entries.map(\.id))
    }

    /// The window the session is shown in. A view learns its window before it appears: that registers it too.
    func show(_ session: AdSession, in window: NSWindow?, for request: UUID? = nil) {
        if window != nil { register(session, for: request) }
        entry(of: session)?.window = window
    }

    func used(_ session: AdSession) {
        uses &+= 1
        entry(of: session)?.lastUsed = uses
    }

    func entry(of session: AdSession) -> Entry? { entries.first { $0.session === session } }

    func entry(id: String) -> Entry? { entries.first { $0.id.caseInsensitiveCompare(id) == .orderedSame && $0.session != nil } }

    /// The window the user is looking at, or used last.
    var front: Entry? {
        prune()
        if let key = entries.first(where: { $0.window?.isKeyWindow ?? false }) { return key }
        return entries.max { $0.lastUsed < $1.lastUsed }
    }

    /// Opens a window for an agent; `nil`: none came up in time, or there are enough.
    func openAgentWindow(timeout: Duration = .seconds(10)) async -> Entry? {
        prune()
        guard let openWindow, entries.count(where: \.isAgentWindow) + awaited.count < AgentLimits.agentWindows else { return nil }
        let id = UUID()
        let timer = Task { [weak self] in
            try await Task.sleep(for: timeout)
            self?.giveUp(id)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { waiter in
            awaited.append((id, waiter))
            openWindow(id)
        }
    }

    private func giveUp(_ id: UUID) {
        guard let index = awaited.firstIndex(where: { $0.id == id }) else { return }
        awaited.remove(at: index).waiter.resume(returning: nil)
    }

    private func prune() {
        guard entries.contains(where: { $0.session == nil }) else { return }
        entries.removeAll { $0.session == nil }
        marked.formIntersection(entries.map(\.id))
    }

    // MARK: The user's mark

    func agentsMayUse(_ entry: Entry) -> Bool { marked.contains(entry.id) }

    func agentsMayUse(_ session: AdSession) -> Bool { entry(of: session).map(agentsMayUse) ?? false }

    /// Only the user's own switch calls this.
    func letAgentsUse(_ session: AdSession, _ allows: Bool) {
        guard let entry = entry(of: session) else { return }
        if allows { marked.insert(entry.id) } else { marked.remove(entry.id) }
    }
}

extension View {
    /// Lets coding agents find the window's session (`AgentSessions`).
    func knownToAgents(_ session: AdSession) -> some View { modifier(KnownToAgents(session: session)) }
}

extension EnvironmentValues {
    /// What the window was opened for by an agent (`AgentWindowScene`); `nil`: it is the user's own.
    @Entry var agentWindowRequest: UUID?
}

private struct KnownToAgents: ViewModifier {
    let session: AdSession
    @Environment(\.openWindow) private var openWindow
    @Environment(\.agentWindowRequest) private var request

    func body(content: Content) -> some View {
        content
            .background(WindowReader(session: session, request: request))
            .onAppear {
                let open = openWindow
                AgentSessions.shared.openWindow = { open(id: AgentWindowScene.windowID, value: $0) }
                AgentSessions.shared.register(session, for: request)
                AgentBridge.shared.startIfAllowed()
            }
            .onDisappear { AgentSessions.shared.unregister(session) }
    }
}

/// Tells the registry the window a session is in, and when it is used.
private struct WindowReader: NSViewRepresentable {
    let session: AdSession
    let request: UUID?

    func makeNSView(context: Context) -> ReaderView { ReaderView(session: session, request: request) }
    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        private weak var session: AdSession?
        private let request: UUID?
        private var observer: (any NSObjectProtocol)?

        init(session: AdSession, request: UUID?) {
            self.session = session
            self.request = request
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let session else { return }
            AgentSessions.shared.show(session, in: window, for: request)
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let session = self?.session else { return }
                    AgentSessions.shared.used(session)
                }
            }
        }
    }
}
