import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// The assistant beside a main window's content: a panel that opens and closes (⇧⌘A), can be made wider, and can be popped
/// out into a window of its own. One modifier, so the window's own layout knows nothing of it.
struct AssistantDock: ViewModifier {
    nonisolated static let minimumWidth: CGFloat = 320
    nonisolated static let maximumWidth: CGFloat = 640

    var network: NetworkPanelSettings = .shared
    @State private var model: AssistantModel
    @State private var window = AssistantWindow()
    @State private var available: CGFloat = 0
    @AppStorage("assistant.panelWidth") private var width = 380.0

    init(session: AdSession) {
        self.init(model: AssistantModel(session: session))
    }

    init(model: AssistantModel) {
        _model = State(initialValue: model)
    }

    func body(content: Content) -> some View {
        let placement = model.isOpen && !model.isDetached
            ? AssistantPlacement(wanted: width, available: available, content: MainPaneWidths.narrowTotal(network)) : nil
        content
            .environment(\.sharesWindowWidth, placement?.isBeside == true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.trailing, placement.map { $0.isBeside ? $0.taken : 0 } ?? 0)
            .overlay(alignment: .trailing) {
                if let placement {
                    HStack(spacing: 0) {
                        AssistantResizeHandle(width: $width, shown: placement.width)
                        AssistantPanel(model: model, detach: { model.isDetached = true })
                            .frame(width: placement.width)
                    }
                    // Over the content, where a window is too narrow for both, it is a sheet of its own.
                    .background { if !placement.isBeside { Rectangle().fill(.background).shadow(color: .black.opacity(0.3), radius: 18) } }
                }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { available = $0 })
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

    nonisolated static func clamped(_ width: Double) -> CGFloat {
        width.isFinite ? min(maximumWidth, max(minimumWidth, width)) : minimumWidth
    }
}

/// Where the panel is: beside a window's content while that keeps its own minimum, else over its trailing part.
struct AssistantPlacement: Equatable, Sendable {
    static let handleWidth: CGFloat = 7
    /// What stays in view of the content under a panel over it.
    static let keptInView: CGFloat = 240

    var width: CGFloat
    var isBeside: Bool
    /// Of the window, with the handle.
    var taken: CGFloat { width + Self.handleWidth }

    init(wanted: Double, available: CGFloat, content: CGFloat) {
        let wanted = AssistantDock.clamped(wanted)
        let room = available - content - Self.handleWidth
        // A window that has not been measured yet has room.
        isBeside = available <= 0 || room >= AssistantDock.minimumWidth
        width = available <= 0 ? wanted
            : isBeside ? min(wanted, room)
            : min(wanted, max(AssistantDock.minimumWidth, available - Self.keptInView))
    }
}

extension EnvironmentValues {
    /// A panel beside the window's content takes a part of its width: the panes may be narrower than usual.
    @Entry var sharesWindowWidth = false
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
                .foregroundStyle(model.isOpen ? Theme.accent : Color.primary.opacity(0.85))
        }
        .buttonStyle(ToolbarIconButtonStyle())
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
    /// The width it has: what it starts a drag from, when the window has not room for the wanted one.
    let shown: CGFloat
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
                        let start = startWidth ?? shown
                        startWidth = start
                        width = AssistantDock.clamped(start - value.translation.width)
                    }
                    .onEnded { _ in startWidth = nil }
            )
            .accessibilityElement()
            .accessibilityLabel("Assistant panel width")
            .accessibilityAdjustableAction { direction in
                width = AssistantDock.clamped(shown + (direction == .increment ? 20 : -20))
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
