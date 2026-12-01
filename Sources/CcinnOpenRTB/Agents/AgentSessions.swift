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
    /// Opens another main window (`openWindow`, as the last main window had it).
    @ObservationIgnored var openWindow: (@MainActor () -> Void)?
    /// Windows asked for that have not come up, and who waits for them.
    @ObservationIgnored private var awaited: [(id: UUID, waiter: CheckedContinuation<Entry?, Never>)] = []

    init() {}

    // MARK: Windows

    /// A main window appeared.
    func register(_ session: AdSession) {
        guard entry(of: session) == nil else { return }
        prune()
        // A window nothing was put into yet is the one that was asked for.
        let isAwaited = !awaited.isEmpty && session.responseText.isEmpty && session.requestText.isEmpty
        lastNumber &+= 1
        uses &+= 1
        let entry = Entry(id: "S\(lastNumber)", session: session, isAgentWindow: isAwaited, lastUsed: uses)
        entries.append(entry)
        guard isAwaited else { return }
        marked.insert(entry.id)
        awaited.removeFirst().waiter.resume(returning: entry)
    }

    func unregister(_ session: AdSession) {
        entries.removeAll { $0.session === session || $0.session == nil }
        marked.formIntersection(entries.map(\.id))
    }

    /// The window the session is shown in. A view learns its window before it appears: that registers it too.
    func show(_ session: AdSession, in window: NSWindow?) {
        if window != nil { register(session) }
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
            openWindow()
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

private struct KnownToAgents: ViewModifier {
    let session: AdSession
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .background(WindowReader(session: session))
            .onAppear {
                let open = openWindow
                AgentSessions.shared.openWindow = { open(id: "main") }
                AgentSessions.shared.register(session)
                AgentBridge.shared.startIfAllowed()
            }
            .onDisappear { AgentSessions.shared.unregister(session) }
    }
}

/// Tells the registry the window a session is in, and when it is used.
private struct WindowReader: NSViewRepresentable {
    let session: AdSession

    func makeNSView(context: Context) -> ReaderView { ReaderView(session: session) }
    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        private weak var session: AdSession?
        private var observer: (any NSObjectProtocol)?

        init(session: AdSession) {
            self.session = session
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
            AgentSessions.shared.show(session, in: window)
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
