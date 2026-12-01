import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// The assistant beside a main window's content: a panel that opens and closes (⇧⌘A), can be made wider, and can be popped
/// out into a window of its own. One modifier, so the window's own layout knows nothing of it.
struct AssistantDock: ViewModifier {
    static let minimumWidth: CGFloat = 320
    static let maximumWidth: CGFloat = 640

    @State private var model: AssistantModel
    @State private var window = AssistantWindow()
    @AppStorage("assistant.panelWidth") private var width = 380.0

    init(session: AdSession) {
        self.init(model: AssistantModel(session: session))
    }

    init(model: AssistantModel) {
        _model = State(initialValue: model)
    }

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content
            if model.isOpen, !model.isDetached {
                AssistantResizeHandle(width: $width)
                AssistantPanel(model: model, detach: { model.isDetached = true })
                    .frame(width: Self.clamped(width))
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) { AssistantToolbarButton(model: model) }
        }
        .focusedSceneValue(\.assistant, model)
        .onChange(of: model.session.sessionMode) { model.modeChanged() }
        .onChange(of: model.library.deletions) { model.everythingWasDeleted() }
        .onChange(of: model.isDetached) { _, isDetached in
            if isDetached { window.show(model) } else { window.close() }
        }
        .onAppear {
            AssistantRegistry.shared.add(model)
            AgentAssistantBridge.connect()
            model.library.startCleaning()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            CLIRunningCommands.shared.endAll()
        }
        .onDisappear {
            AssistantRegistry.shared.remove(model)
            window.close()
            model.close()
        }
    }

    static func clamped(_ width: Double) -> CGFloat {
        width.isFinite ? min(maximumWidth, max(minimumWidth, width)) : minimumWidth
    }
}

extension FocusedValues {
    /// The assistant of the focused main window (menu commands).
    @Entry var assistant: AssistantModel?
}

struct AssistantToolbarButton: View {
    let model: AssistantModel

    var body: some View {
        Button {
            AssistantCommands.toggle(model)
        } label: {
            Label("Assistant", systemImage: "sparkles")
        }
        .help("Ask your Claude or Codex command about this session (⇧⌘A)")
    }
}

/// The Assistant menu.
struct AssistantCommands: Commands {
    @FocusedValue(\.assistant) private var model

    var body: some Commands {
        CommandMenu("Assistant") {
            Button(model?.isOpen == true ? "Hide Assistant" : "Show Assistant") { model.map(Self.toggle) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button("New Conversation") {
                model?.isOpen = true
                model?.newChat()
            }
            .keyboardShortcut("a", modifiers: [.command, .control])
            .disabled(model == nil)
            Button("Conversations") {
                model?.isOpen = true
                model?.showsHistory.toggle()
            }
            .keyboardShortcut("a", modifiers: [.command, .option])
            .disabled(model == nil)
            Divider()
            Button("What Is Sent…") {
                model?.isOpen = true
                model?.showsPreview = true
            }
            .disabled(model == nil)
            Button("Stop Answering") { model?.stop() }
                .disabled(model?.running == nil)
        }
    }

    @MainActor
    static func toggle(_ model: AssistantModel) {
        if model.isDetached {
            model.focusRequests &+= 1
            return
        }
        model.isOpen.toggle()
    }
}

/// The panel's left edge: drag to make it wider.
private struct AssistantResizeHandle: View {
    @Binding var width: Double
    @State private var startWidth: Double?

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = startWidth ?? AssistantDock.clamped(width)
                        startWidth = start
                        width = AssistantDock.clamped(start - value.translation.width)
                    }
                    .onEnded { _ in startWidth = nil }
            )
            .accessibilityElement()
            .accessibilityLabel("Assistant panel width")
            .accessibilityAdjustableAction { direction in
                width = AssistantDock.clamped(width + (direction == .increment ? 20 : -20))
            }
    }
}

/// The popped-out panel's window. It belongs to its main window: it closes with it, and closing it brings the panel back.
@MainActor
final class AssistantWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var model: AssistantModel?

    func show(_ model: AssistantModel) {
        self.model = model
        let window = window ?? makeWindow(model)
        self.window = window
        window.makeKeyAndOrderFront(nil)
        model.focusRequests &+= 1
    }

    func close() {
        guard let window else { return }
        self.window = nil
        window.delegate = nil
        window.close()
    }

    private func makeWindow(_ model: AssistantModel) -> NSWindow {
        let content = AssistantPanel(model: model, detach: nil)
            .frame(minWidth: AssistantDock.minimumWidth, maxWidth: .infinity, minHeight: 380, maxHeight: .infinity)
            .appAppearance()
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 720), styleMask: [.titled, .closable, .resizable, .utilityWindow],
                             backing: .buffered, defer: true)
        window.title = "Assistant"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isFloatingPanel = false
        window.contentViewController = NSHostingController(rootView: content)
        window.setContentSize(NSSize(width: 460, height: 720))
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window = nil
        model?.isDetached = false
    }
}
