import CcinnOpenRTBKit
import SwiftUI

/// "What is sent": the exact text of the next question, before it is sent.
struct AssistantPreviewSheet: View {
    @Bindable var model: AssistantModel
    @State private var prepared: AssistantModel.Prepared?
    @State private var shown = Part.prompt
    @Environment(\.dismiss) private var dismiss

    enum Part: String, CaseIterable, Identifiable {
        case prompt = "Question and session"
        case system = "Instructions"
        var id: String { rawValue }
    }

    private static let placeholderQuestion = "(your question)"

    private var question: String {
        let draft = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return draft.isEmpty ? Self.placeholderQuestion : draft
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What is sent").font(.title3.weight(.semibold))
                Text("To \(model.provider.company), through your own \(model.provider.title) command, when you press Send. The command reads it from its standard input; the app’s own network gate does not see the command’s traffic.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(isOn: $model.includesIdentifiers) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Include the request’s identifiers in the next question")
                    Text("User and device ids, IFA, addresses, location and consent strings. Off by default, for one question, never remembered.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let folder = model.projectFolder, AssistantProjectFolder.isOffered(by: model.provider) {
                Label("The command may also read files in \(folder) and send what it reads.", systemImage: "folder").font(.caption).foregroundStyle(.orange)
            }
            Picker("Part", selection: $shown) { ForEach(Part.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            AssistantPreviewText(text: text)
            HStack(spacing: 8) {
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(prepared?.cuts.joined(separator: "\n") ?? "")
                Spacer(minLength: 8)
                Button("Copy") { Pasteboard.copy(text) }.disabled(prepared == nil)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(minWidth: 420, idealWidth: 680, maxWidth: 900, minHeight: 420, idealHeight: 620, maxHeight: 900)
        .task(id: "\(model.includesIdentifiers) \(question) \(model.usesNewState)") {
            let next = await model.prepare(question)
            if !Task.isCancelled { prepared = next }
        }
    }

    private var text: String {
        guard let prepared else { return "" }
        return shown == .prompt ? prepared.prompt.text : prepared.prompt.system
    }

    private var summary: String {
        guard let prepared else { return "Reading the session…" }
        let size = Format.bytes(prepared.prompt.text.utf8.count + prepared.prompt.system.utf8.count)
        let redaction = prepared.includesIdentifiers ? "identifiers INCLUDED" : "identifiers redacted"
        return prepared.cuts.isEmpty ? "\(size), \(redaction)" : "\(size), \(redaction). Left out for space: \(prepared.cuts.joined(separator: "; "))"
    }
}

/// Text too long for one label, read only.
private struct AssistantPreviewText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .lineBorder
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.isEditable = false
        textView.isRichText = false
        textView.usesFindBar = true
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.setAccessibilityLabel("What is sent")
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
    }
}
