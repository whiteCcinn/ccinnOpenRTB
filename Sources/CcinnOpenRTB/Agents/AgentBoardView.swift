import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// The toolbar's agents button: how many are connected, and the board behind it.
struct AgentToolbarButton: View {
    let session: AdSession
    var bridge: AgentBridge = .shared
    @State private var showsBoard = false

    private var waiting: Int { bridge.board.inquiries.count { $0.answer == nil } }

    var body: some View {
        Button {
            showsBoard.toggle()
        } label: {
            Label("Agents", systemImage: bridge.clients.isEmpty ? "terminal" : "terminal.fill")
                .overlay(alignment: .topTrailing) { if !bridge.clients.isEmpty || waiting > 0 { badge } }
        }
        .buttonStyle(ToolbarIconButtonStyle())
        .help(help)
        .accessibilityLabel("Coding agents")
        .accessibilityValue(help)
        .popover(isPresented: $showsBoard, arrowEdge: .bottom) {
            AgentBoardView(session: session, bridge: bridge)
                .frame(width: AgentBoardView.size.width, height: AgentBoardView.size.height)
        }
    }

    private var badge: some View {
        Circle()
            .fill(waiting > 0 ? Color.orange : Color.green)
            .frame(width: 7, height: 7)
            .offset(x: 3, y: -2)
    }

    private var help: String {
        if waiting > 0 { return "A coding agent asks you something" }
        guard !bridge.clients.isEmpty else { return "Ask your coding agent about this render" }
        return "Connected: " + bridge.clients.map(\.label.name).joined(separator: ", ") + (bridge.sessions.agentsMayUse(session) ? " · agents may use this window" : "")
    }
}

/// Questions between the user and their coding agents, about what is in the window.
struct AgentBoardView: View {
    static let size = CGSize(width: 480, height: 600)

    let session: AdSession
    let bridge: AgentBridge

    private var board: AgentBoard { bridge.board }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AgentBoardHeader(session: session, bridge: bridge)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(board.inquiries.filter { $0.answer == nil }) { inquiry in
                        AgentInquiryCard(inquiry: inquiry, board: board)
                    }
                    AgentComposer(session: session, bridge: bridge)
                    if !board.questions.isEmpty { Divider() }
                    ForEach(board.questions.reversed()) { question in
                        AgentQuestionCard(question: question) { board.remove(question.id) }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { board.load() }
    }
}

private struct AgentBoardHeader: View {
    let session: AdSession
    let bridge: AgentBridge
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var settingsTab = AgentSettings.settingsTab

    private var mayUse: Binding<Bool> {
        Binding(get: { bridge.sessions.agentsMayUse(session) }, set: { bridge.sessions.letAgentsUse(session, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Coding agents").font(.headline)
                Spacer()
                Button("Settings…") {
                    settingsTab = AgentSettings.settingsTab
                    openSettings()
                }
                .controlSize(.small)
            }
            HStack(spacing: 6) {
                Circle().fill(bridge.clients.isEmpty ? Color.secondary.opacity(0.5) : .green).frame(width: 7, height: 7)
                Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Toggle("Agents may use this window", isOn: mayUse)
                .toggleStyle(.checkbox)
                .disabled(bridge.access < .render)
                .help("They render in it and use its ad, in Simulated or Offline mode only. Without it they use a window of their own.")
        }
        .padding(16)
    }

    private var status: String {
        if let problem = bridge.problem { return problem }
        if bridge.access == .off { return "Agents may not connect: turn it on in Settings ▸ Coding agents." }
        guard !bridge.clients.isEmpty else { return "No agent is connected. Settings ▸ Coding agents has the command to add this app to yours." }
        return bridge.clients.map { $0.label.name + ($0.lastTool.map { " (\($0))" } ?? "") }.joined(separator: ", ")
    }
}

/// Asking: the question, what goes with it, and the way without a connection.
private struct AgentComposer: View {
    let session: AdSession
    let bridge: AgentBridge
    @State private var evidence = ""
    @State private var showsEvidence = false
    @State private var isCopied = false

    private var key: String { bridge.sessions.entry(of: session)?.id ?? "" }

    private var draft: Binding<String> {
        Binding(get: { bridge.board.drafts[key] ?? "" }, set: { bridge.board.drafts[key] = String($0.prefix(AgentLimits.questionCharacters)) })
    }

    private var isEmpty: Bool { draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ask about this render").font(.subheadline.weight(.semibold))
            TextField("Can the tracking of this delivery report? Does what my code embeds break the render?", text: draft, axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
            DisclosureGroup("What is shared with it", isExpanded: $showsEvidence) { AgentEvidence(text: evidence, includesIdentifiers: bridge.includesIdentifiers) }
                .font(.callout)
            HStack {
                Button("Ask My Coding Agent") { ask() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isEmpty || bridge.access == .off)
                Button(isCopied ? "Copied" : "Copy Question with Evidence") { copy() }
                    .disabled(isEmpty)
            }
            Text(bridge.clients.isEmpty ? "No agent is connected: the question waits here for a day, or copy it and paste it into your agent."
                : "Connected agents are told of it. Most look only when you say so: “Answer my questions in CcinnOpenRTB.”")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: "\(session.generation) \(bridge.includesIdentifiers)") { evidence = await bridge.evidence(of: session) ?? "" }
    }

    private func ask() {
        Task {
            // As it is now, which the preview shows too.
            evidence = await bridge.evidence(of: session) ?? ""
            guard bridge.board.ask(draft.wrappedValue, evidence: evidence, session: key.isEmpty ? nil : key) != nil else { return }
            draft.wrappedValue = ""
        }
    }

    private func copy() {
        Task {
            evidence = await bridge.evidence(of: session) ?? ""
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(AgentBoard.plainText(draft.wrappedValue, evidence: evidence), forType: .string)
            isCopied = true
        }
    }
}

private struct AgentEvidence: View {
    let text: String
    let includesIdentifiers: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(includesIdentifiers ? "The request’s identifiers are included (Settings ▸ Coding agents)." : "The request’s identifiers are replaced by [redacted:name].")
                .font(.caption)
                .foregroundStyle(includesIdentifiers ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.secondary))
            ScrollView {
                Text(text.isEmpty ? "Nothing was rendered yet." : text)
                    .font(Theme.monospaced)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: 160)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(.top, 4)
    }
}

/// A question and its answer, as text: nothing in it is loaded or run.
private struct AgentQuestionCard: View {
    let question: AgentQuestion
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(question.label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(stateText).font(.caption).foregroundStyle(question.answer == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.success))
                Spacer()
                Button("Remove", systemImage: "trash", action: onRemove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Remove the question and its answer")
            }
            Text(verbatim: question.text).fontWeight(.medium).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let answer = question.answer {
                Text(verbatim: answer.markdown).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(answer.references.enumerated()), id: \.offset) { _, reference in AgentReferenceRow(reference: reference) }
                Text(verbatim: [answer.agentName, answer.confidence.map { "confidence: \($0)" }, answer.answeredAt.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var stateText: String {
        switch question.state() {
        case .asked: "asked, waiting for an agent"
        case .claimed: "\(question.claimedBy ?? "an agent") is working on it"
        case .answered: "answered"
        case .expired: "expired: no agent took it within a day"
        }
    }
}

/// `file:line`, opened in the user's editor when they click it.
private struct AgentReferenceRow: View {
    let reference: AgentReference
    @State private var problem: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button {
                problem = AgentReferenceOpener.open(reference)
            } label: {
                Text(verbatim: reference.label).font(Theme.monospaced).underline()
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .help("Open in your editor")
            if let note = problem ?? reference.note { Text(verbatim: note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Opens a file an answer names, only when the user clicks it: an existing plain text file, with the app that opens it — never
/// a program, a link or a folder.
enum AgentReferenceOpener {
    /// Source and text files; anything else is shown in Finder instead of being opened.
    static let textExtensions: Set<String> = [
        "go", "rs", "swift", "java", "kt", "kts", "scala", "c", "h", "cc", "cpp", "hpp", "cs", "m", "mm", "py", "rb", "php", "js", "jsx", "ts", "tsx", "mjs", "lua", "ex", "exs", "erl",
        "hs", "clj", "dart", "proto", "thrift", "sql", "json", "yaml", "yml", "toml", "xml", "html", "css", "scss", "md", "txt", "mod", "sum", "tmpl", "tpl", "vue", "graphql", "ini", "cfg", "conf",
    ]

    enum Target: Equatable {
        case file(URL)
        case missing(String)
    }

    static func target(of reference: AgentReference) -> Target {
        let path = (reference.file as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { return .missing("A path inside your project: open it there.") }
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return .missing("The file is not there.") }
        guard textExtensions.contains(url.pathExtension.lowercased()), !FileManager.default.isExecutableFile(atPath: url.path) else { return .missing("Not a source file: it is not opened.") }
        return .file(url)
    }

    /// - Returns: why it was not opened.
    @MainActor
    static func open(_ reference: AgentReference) -> String? {
        switch target(of: reference) {
        case let .missing(reason): return reason
        case let .file(url): return NSWorkspace.shared.open(url) ? nil : "No app opens it."
        }
    }
}

/// A question of an agent's, for the user.
private struct AgentInquiryCard: View {
    let inquiry: AgentInquiry
    let board: AgentBoard
    @State private var answer = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(verbatim: "\(inquiry.agentName) asks you") } icon: { Image(systemName: "questionmark.bubble") }
                .font(.subheadline.weight(.semibold))
            Text(verbatim: inquiry.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            TextField("Your answer", text: $answer, axis: .vertical).lineLimit(1...6).textFieldStyle(.roundedBorder)
            HStack {
                Button("Answer") { board.answer(inquiry.id, answer) }
                    .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Dismiss") { board.dismiss(inquiry.id) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
