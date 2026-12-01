import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// The question field: Return sends, ⇧Return starts a line, Esc stops the answer.
struct AssistantComposer: View {
    @Bindable var model: AssistantModel
    @State private var height: CGFloat = AssistantQuestionField.minimumHeight

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AssistantQuestionField(text: $model.draft, height: $height, isEnabled: !model.isOffline, placeholder: placeholder, focusRequests: model.focusRequests,
                                   send: { model.send() }, cancel: { model.stop() })
                .frame(height: height)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
            HStack(spacing: 8) {
                AssistantProviderMenu(model: model)
                AssistantFolderMenu(model: model)
                Button { model.showsPreview = true } label: {
                    Image(systemName: "eye").frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("What is sent: read the exact text of the next question")
                .accessibilityLabel("What is sent")
                Spacer(minLength: 0)
                sendButton
            }
        }
        .padding(12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var placeholder: String {
        if model.isOffline { return "Offline: the assistant does not run" }
        return model.turns.isEmpty ? "Ask about this session" : "Ask a follow-up"
    }

    @ViewBuilder private var sendButton: some View {
        if model.running != nil {
            Button { model.stop() } label: {
                Image(systemName: "stop.circle.fill").font(.system(size: 22)).foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .help("Stop (Esc)")
            .accessibilityLabel("Stop")
        } else {
            Button { model.send() } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 22))
                    .foregroundStyle(model.canSend ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.plain)
            .disabled(!model.canSend)
            .help("Send to \(model.provider.company) through your \(model.provider.title) command (Return)")
            .accessibilityLabel("Send")
        }
    }
}

/// Claude or Codex, and the model in use.
private struct AssistantProviderMenu: View {
    let model: AssistantModel

    var body: some View {
        Menu {
            Picker("Ask", selection: Binding(get: { model.provider }, set: { model.engine.settings.provider = $0 })) {
                ForEach(AssistantProvider.allCases) { provider in
                    Text("\(provider.title) · \(model.engine.settings.model(provider) ?? "its default model")").tag(provider)
                }
            }
            .pickerStyle(.inline)
            Divider()
            SettingsLink { Text("Assistant Settings…") }
        } label: {
            Text(model.provider.title).font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(model.running != nil)
        .help("Who answers: your own \(model.provider.title) command, with your account")
    }
}

/// The folder of source code the assistant may read: none unless the user picks one.
private struct AssistantFolderMenu: View {
    let model: AssistantModel

    var body: some View {
        Menu {
            if let folder = model.projectFolder {
                Text(folder)
                if !isOffered { Text("\(model.provider.title) is not given the folder") }
                Button("Choose Another Folder…", action: choose)
                Button("Remove Folder") { model.setProjectFolder(nil) }
            } else {
                Text("The assistant reads no files.")
                Button("Let It Read a Project Folder…", action: choose).disabled(!isOffered)
                if !isOffered { Text("Codex could only read it with its shell, which reads this whole Mac: ask Claude.") }
            }
        } label: {
            Image(systemName: model.projectFolder == nil ? "folder" : "folder.fill")
                .foregroundStyle(model.projectFolder != nil && isOffered ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.running != nil)
        .help(model.projectFolder.map { "This conversation may read \($0)" } ?? "Project folder: none")
        .accessibilityLabel(model.projectFolder.map { "Project folder: \($0)" } ?? "Project folder: none")
    }

    private var isOffered: Bool { AssistantProjectFolder.isOffered(by: model.provider) }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Let It Read"
        panel.message = "In this conversation, \(model.provider.title) may read every file in the folder you choose (read only, no commands, nothing outside it) and "
            + "send what it reads to \(model.provider.company). The ad’s markup is untrusted: choose a folder without secrets."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setProjectFolder(url.path)
    }
}

/// A text view that grows with its text. Return reaches it only after an input method is done with it, so choosing a
/// Chinese or Japanese candidate never sends the question.
struct AssistantQuestionField: NSViewRepresentable {
    static let minimumHeight: CGFloat = 34
    static let maximumHeight: CGFloat = 150
    private static let font = NSFont.systemFont(ofSize: 13)

    @Binding var text: String
    @Binding var height: CGFloat
    var isEnabled: Bool
    var placeholder: String
    var focusRequests: Int
    var send: () -> Void
    var cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        let textView = PlaceholderTextView(frame: .zero)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.drawsBackground = false
        textView.allowsUndo = true
        textView.font = Self.font
        textView.textColor = .textColor
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.textContainer?.widthTracksTextView = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.delegate = context.coordinator
        textView.setAccessibilityLabel("Question")
        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.seenFocusRequests = focusRequests
        // Focus the field of a panel that just opened.
        DispatchQueue.main.async { [weak textView] in
            if let textView { textView.window?.makeFirstResponder(textView) }
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let textView = coordinator.textView else { return }
        textView.placeholder = placeholder
        if textView.isEditable != isEnabled { textView.isEditable = isEnabled }
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
            coordinator.measure()
        }
        if coordinator.seenFocusRequests != focusRequests {
            coordinator.seenFocusRequests = focusRequests
            DispatchQueue.main.async { [weak textView] in
                if let textView { textView.window?.makeFirstResponder(textView) }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AssistantQuestionField
        weak var textView: PlaceholderTextView?
        var seenFocusRequests = 0

        init(_ parent: AssistantQuestionField) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            textView.needsDisplay = true
            measure()
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                guard !textView.hasMarkedText() else { return false }
                if NSApp.currentEvent?.type == .keyDown, NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.send()
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.cancel()
                return true
            case #selector(NSResponder.insertTab(_:)):
                textView.window?.selectNextKeyView(nil)
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                textView.window?.selectPreviousKeyView(nil)
                return true
            default:
                return false
            }
        }

        func measure() {
            guard let textView, let container = textView.textContainer, let manager = textView.layoutManager else { return }
            manager.ensureLayout(for: container)
            let height = manager.usedRect(for: container).height + textView.textContainerInset.height * 2
            let fitted = min(AssistantQuestionField.maximumHeight, max(AssistantQuestionField.minimumHeight, height.rounded(.up)))
            guard fitted != parent.height else { return }
            DispatchQueue.main.async { [parent] in parent.height = fitted }
        }
    }

    /// Draws its placeholder while it is empty.
    final class PlaceholderTextView: NSTextView {
        var placeholder = "" { didSet { if oldValue != placeholder { needsDisplay = true } } }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty, !hasMarkedText() else { return }
            let inset = textContainerInset
            let padding = textContainer?.lineFragmentPadding ?? 0
            (placeholder as NSString).draw(in: bounds.insetBy(dx: inset.width + padding, dy: inset.height),
                                           withAttributes: [.font: AssistantQuestionField.font, .foregroundColor: NSColor.placeholderTextColor])
        }
    }
}
