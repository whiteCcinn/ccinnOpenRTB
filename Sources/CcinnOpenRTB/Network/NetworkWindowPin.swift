import AppKit
import SwiftUI

/// Keeps a window above the app's other windows, in every Space and over full-screen windows, and lets it go again as it
/// was.
///
/// While another window shows a sheet (the Real-mode confirmation, an alert) the window steps down behind that window: a
/// sheet has its parent's level, so a floating window would hide it. Panels run modally (Save, Open) are above floating
/// windows by themselves.
@MainActor
final class WindowPin {
    private weak var window: NSWindow?
    private var original: (level: NSWindow.Level, behavior: NSWindow.CollectionBehavior)?
    private var observers: [any NSObjectProtocol] = []
    private(set) var isPinned = false
    /// Asked to pin while the window was full screen itself: done once it leaves.
    private(set) var isDeferred = false

    var onClose: (() -> Void)?
    /// The app's windows (tests give their own).
    private let windows: () -> [NSWindow]

    init(windows: @escaping () -> [NSWindow] = { NSApp?.windows ?? [] }) {
        self.windows = windows
    }

    /// Pinned windows join every Space (`canJoinAllSpaces`), full-screen ones included (`fullScreenAuxiliary`). They
    /// cannot be full screen themselves meanwhile.
    static func pinnedBehavior(_ behavior: NSWindow.CollectionBehavior) -> NSWindow.CollectionBehavior {
        behavior.subtracting([.fullScreenPrimary, .fullScreenNone, .moveToActiveSpace]).union([.canJoinAllSpaces, .fullScreenAuxiliary])
    }

    func attach(to window: NSWindow?) {
        guard window !== self.window else { return }
        let pinned = isPinned
        detach()
        self.window = window
        guard let window else { return }
        observe(window)
        if pinned { setPinned(true) }
    }

    func detach() {
        setPinned(false)
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        window = nil
    }

    func setPinned(_ pinned: Bool) {
        guard pinned != isPinned else { return }
        isPinned = pinned
        apply()
    }

    // MARK: Level

    private func apply() {
        guard let window else { return }
        guard !window.styleMask.contains(.fullScreen) else {
            // AppKit owns a full-screen window's level and behaviour.
            isDeferred = isPinned
            return
        }
        isDeferred = false
        if isPinned {
            if original == nil { original = (window.level, window.collectionBehavior) }
            let behavior = Self.pinnedBehavior(window.collectionBehavior)
            if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
            settleLevel(behind: otherWindowWithASheet())
        } else if let original {
            window.level = original.level
            window.collectionBehavior = original.behavior
            self.original = nil
        }
    }

    /// Floating, unless `parent` shows a sheet the window could hide.
    private func settleLevel(behind parent: NSWindow?) {
        guard isPinned, !isDeferred, let window else { return }
        guard let parent else {
            if window.level != .floating { window.level = .floating }
            return
        }
        if window.level != .normal { window.level = .normal }
        if window.isVisible, parent.isVisible { window.order(.below, relativeTo: parent.windowNumber) }
    }

    private func otherWindowWithASheet(except closing: NSWindow? = nil) -> NSWindow? {
        windows().first { $0 !== window && $0 !== closing && $0.attachedSheet != nil && !$0.isSheet }
    }

    // MARK: Notifications

    private func observe(_ window: NSWindow) {
        on(NSWindow.willBeginSheetNotification) { [weak self] parent in
            guard let self, let parent, parent !== self.window else { return }
            self.settleLevel(behind: parent.sheetParent ?? parent)
        }
        on(NSWindow.didEndSheetNotification) { [weak self] parent in
            guard let self, parent !== self.window else { return }
            // Another sheet may be queued on it, or shown by another window.
            self.settleLevel(behind: self.otherWindowWithASheet())
        }
        on(NSWindow.didExitFullScreenNotification) { [weak self] exited in
            guard let self, exited === self.window, self.isDeferred else { return }
            self.apply()
        }
        on(NSWindow.willCloseNotification) { [weak self] closing in
            guard let self else { return }
            if closing === self.window {
                self.onClose?()
            } else {
                self.settleLevel(behind: self.otherWindowWithASheet(except: closing))
            }
        }
    }

    private func on(_ name: Notification.Name, _ handle: @escaping @MainActor (NSWindow?) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { notification in
            // AppKit posts these on the main thread.
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated { handle(window) }
        })
    }
}

/// Pins the window it is in while `isPinned`, and reports the window and its closing.
struct WindowPinView: NSViewRepresentable {
    let isPinned: Bool
    var onWindow: (NSWindow) -> Void = { _ in }
    let onClose: () -> Void

    func makeNSView(context: Context) -> PinnedWindowView {
        let view = PinnedWindowView()
        update(view)
        return view
    }

    func updateNSView(_ view: PinnedWindowView, context: Context) {
        update(view)
    }

    static func dismantleNSView(_ view: PinnedWindowView, coordinator: ()) {
        view.pin.detach()
    }

    private func update(_ view: PinnedWindowView) {
        view.onWindow = onWindow
        view.pin.onClose = onClose
        view.pin.setPinned(isPinned)
    }
}

final class PinnedWindowView: NSView {
    let pin = WindowPin()
    var onWindow: (NSWindow) -> Void = { _ in }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        pin.attach(to: window)
        onWindow(window)
    }
}
