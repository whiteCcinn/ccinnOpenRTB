import RTBKit
import SwiftUI

/// The Response tab: the pasted text, and below it what was found, what is wrong and what can be chosen — or, while it is
/// empty, how to begin.
struct ResponsePane: View {
    @Bindable var session: AdSession
    let workspace: InputWorkspace
    @State private var formatNote: FormatNote?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            // One split view for both: the editor keeps its caret when the first character is typed.
            VSplitView {
                editor.frame(minHeight: isEmpty ? 60 : 140, idealHeight: isEmpty ? 100 : nil, maxHeight: isEmpty ? 110 : .infinity)
                if isEmpty {
                    beginning
                } else if showsFindings {
                    findings.frame(minHeight: 64, idealHeight: 190, maxHeight: session.issues.isEmpty ? 120 : 340, alignment: .top)
                }
            }
        }
    }

    private var toolbar: some View {
        // Icons alone before any label is cut short (beside the Network log the panel can be narrow).
        ViewThatFits(in: .horizontal) {
            tools.labelStyle(.titleAndIcon)
            tools.labelStyle(.iconOnly)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var tools: some View {
        HStack(spacing: 8) {
            SampleMenu(session: session)
            Button {
                workspace.openFile(into: session)
            } label: {
                Label("Open…", systemImage: "folder")
            }
            .help("Open a JSON, XML, HTML or text file (⌘O), or drop one on the editor")
            FormatButton(text: $session.responseText, note: $formatNote)
            Button {
                session.responseText = ""
            } label: {
                Label("Clear", systemImage: "xmark.circle")
            }
            .help("Empty the editor")
            .disabled(session.responseText.isEmpty)
            Spacer(minLength: 0)
            FormatNoteLabel(note: formatNote, text: session.responseText)
        }
    }

    private var editor: some View {
        EditorWithPlaceholder(text: $session.responseText, placeholder: Self.placeholder, label: "Bid response",
                              jump: workspace.jump(for: .response), onFiles: { workspace.open($0, into: .response, of: session) })
    }

    private var beginning: some View {
        VStack(spacing: 0) {
            if showsFindings { findings.frame(maxHeight: 160) }
            EmptyInputView(session: session, workspace: workspace)
        }
        .frame(minHeight: 200, maxHeight: .infinity)
    }

    private var findings: some View {
        VStack(spacing: 0) {
            InputNotices(session: session, workspace: workspace)
            if !session.issues.isEmpty { IssuesList(session: session, workspace: workspace) }
        }
    }

    private var isEmpty: Bool { session.responseText.isEmpty }

    private var showsFindings: Bool {
        !session.issues.isEmpty || InputNotices.hasContent(session, workspace)
    }

    private static let placeholder = """
    Paste an OpenRTB 2.x / 3.0 bid response, Native JSON, VAST XML, a VAST tag URL or HTML markup — or pick a sample.
    """
}

/// The Request tab: the optional bid request.
struct RequestPane: View {
    @Bindable var session: AdSession
    let workspace: InputWorkspace
    @State private var formatNote: FormatNote?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                Text("Optional. Resolves Native asset types, impression sizes and media types, and the auction macros.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                FormatNoteLabel(note: formatNote, text: session.requestText)
                FormatButton(text: $session.requestText, note: $formatNote)
                    .labelStyle(.titleAndIcon)
                    .controlSize(.small)
                Button("Clear") { session.requestText = "" }
                    .controlSize(.small)
                    .disabled(session.requestText.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            EditorWithPlaceholder(text: $session.requestText, placeholder: "Paste the OpenRTB bid request (optional), or drop a file.", label: "Bid request",
                                  jump: workspace.jump(for: .request), onFiles: { workspace.open($0, into: .request, of: session) })
            if let message = workspace.message(in: session), message.isProblem {
                Divider()
                Label(message.text, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct EditorWithPlaceholder: View {
    @Binding var text: String
    let placeholder: String
    let label: String
    var jump: EditorJump?
    var onFiles: (([URL]) -> Void)?

    var body: some View {
        CodeEditor(text: $text, accessibilityLabel: label, jump: jump, onFiles: onFiles)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Built-in samples, grouped (SampleLibrary).
struct SampleMenu: View {
    let session: AdSession

    var body: some View {
        let samples = session.services.samples()
        let groups = Dictionary(grouping: samples, by: \.group)
        let order = samples.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        Menu {
            if samples.isEmpty {
                Text("No samples available")
            }
            ForEach(order, id: \.self) { group in
                Section(group) {
                    ForEach(groups[group] ?? []) { sample in
                        Button(sample.title) { Task { await session.load(sample) } }
                    }
                }
            }
        } label: {
            Label("Samples", systemImage: "tray.full")
        }
        .fixedSize()
        .help("Load a built-in sample and render it")
    }
}
