import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// The assistant: its conversation (or the list of them), and the question field.
struct AssistantPanel: View {
    @Bindable var model: AssistantModel
    /// Pops it out into a window of its own; `nil`: it is one.
    let detach: (() -> Void)?
    @State private var link: AssistantLink?

    var body: some View {
        VStack(spacing: 0) {
            AssistantHeader(model: model, detach: detach)
            Divider()
            if model.showsHistory {
                AssistantHistoryList(model: model, library: model.library)
            } else {
                AssistantConversationView(model: model)
                AssistantBanners(model: model)
                AssistantComposer(model: model)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.openURL, OpenURLAction { url in
            // Nothing in an answer opens by itself: it is asked about first.
            link = AssistantMarkdown.webLink(url).map(AssistantLink.init)
            return .handled
        })
        .modifier(AssistantLinkAlert(link: $link, isOffline: model.isOffline))
        .sheet(isPresented: $model.showsPreview) { AssistantPreviewSheet(model: model) }
        .task(id: "\(model.provider.rawValue) \(model.isOffline)") { await model.prepareToAsk() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Assistant")
    }
}

// MARK: - Links

struct AssistantLink: Identifiable, Equatable {
    let url: URL
    var id: URL { url }
}

/// Asks before a link of an answer is opened, showing where it goes.
private struct AssistantLinkAlert: ViewModifier {
    @Binding var link: AssistantLink?
    let isOffline: Bool

    func body(content: Content) -> some View {
        content.alert("Open this link?", isPresented: Binding(get: { link != nil }, set: { if !$0 { link = nil } }), presenting: link) { link in
            Button("Copy Link") { Pasteboard.copy(link.url.absoluteString) }
            if !isOffline { Button("Open in Browser") { WorkspaceBrowser().open(link.url) } }
            Button("Cancel", role: .cancel) {}
        } message: { link in
            Text("\(String(link.url.absoluteString.prefix(400)))\n\nOpening it contacts \(link.url.host() ?? "its server") from your browser. If it is one of the ad’s trackers or click links, it counts as a real one.")
        }
    }
}

// MARK: - Header

private struct AssistantHeader: View {
    @Bindable var model: AssistantModel
    let detach: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").foregroundStyle(Theme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline).lineLimit(1)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            .help(subtitle ?? title)
            Spacer(minLength: 4)
            button("clock.arrow.circlepath", model.showsHistory ? "Back to the conversation" : "Conversations (⌥⌘A)", isOn: model.showsHistory) { model.showsHistory.toggle() }
            button("square.and.pencil", "New conversation (⌃⌘A)") {
                model.newChat()
                model.showsHistory = false
            }
            if let detach { button("macwindow.on.rectangle", "Open in a window of its own", action: detach) }
            if detach != nil { button("xmark", "Close (⇧⌘A)") { model.isOpen = false } }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var title: String {
        if model.showsHistory { return "Conversations" }
        return model.conversation?.title ?? "Assistant"
    }

    private var subtitle: String? {
        if model.showsHistory { return nil }
        return model.conversation?.subject?.title ?? model.subject.title
    }

    private func button(_ symbol: String, _ help: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(isOn ? Theme.accent : Color.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Conversation

private struct AssistantConversationView: View {
    let model: AssistantModel

    var body: some View {
        if model.turns.isEmpty, model.running == nil {
            ScrollView { AssistantEmptyState(model: model).frame(maxWidth: .infinity).padding(16) }
                .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(model.turns) { turn in
                        AssistantTurnView(turn: turn, model: model, isLast: turn.id == model.turns.last?.id)
                    }
                    if let running = model.running, !model.turns.contains(where: { $0.id == running.turnID }) {
                        AssistantProgress(status: running.status)
                    }
                }
                .padding(14)
            }
            .modifier(AssistantScrollAnchor())
            .frame(maxHeight: .infinity)
        }
    }
}

/// A growing answer stays in view while the end is; a short conversation begins at the top.
private struct AssistantScrollAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.bottom, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}

/// A question and its answer.
struct AssistantTurnView: View {
    let turn: AssistantConversation.Turn
    let model: AssistantModel
    let isLast: Bool

    private var isRunning: Bool { model.running?.turnID == turn.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let subject = turn.subject { AssistantSubjectMark(title: subject.title) }
            question
            answer
        }
    }

    private var question: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 36)
            Text(turn.question)
                .font(.callout)
                .textSelection(.enabled)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("You asked: \(turn.question)")
        }
    }

    @ViewBuilder private var answer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if turn.isFromAgent {
                Badge(text: "From your coding agent: \(turn.provider)", color: .purple, systemImage: "terminal")
            }
            let text = isRunning ? model.liveText : turn.answer
            if !text.isEmpty { AssistantMarkdownView(text: text) }
            if isRunning { AssistantProgress(status: model.running?.status ?? "") }
            if let failure = turn.failure, !isRunning { AssistantFailureNote(text: failure) }
            if !turn.references.isEmpty { AssistantReferences(references: turn.references) }
            if !isRunning { AssistantTurnFooter(turn: turn, model: model, isLast: isLast) }
        }
    }
}

private struct AssistantSubjectMark: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.quaternary).frame(height: 1)
            Text("Now about: \(title)").font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center).layoutPriority(1)
            Rectangle().fill(.quaternary).frame(height: 1)
        }
    }
}

private struct AssistantProgress: View {
    let status: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(status).font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AssistantFailureNote: View {
    let text: String

    var body: some View {
        Label {
            Text(text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct AssistantReferences: View {
    let references: [AssistantConversation.Reference]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(references.enumerated()), id: \.offset) { _, reference in
                let place = reference.file + (reference.line.map { ":\($0)" } ?? "")
                VStack(alignment: .leading, spacing: 0) {
                    Text(place).font(Theme.monospacedSmall).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    if let note = reference.note, !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Who answered, what it cost, and what can be done with the answer.
private struct AssistantTurnFooter: View {
    let turn: AssistantConversation.Turn
    let model: AssistantModel
    let isLast: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(Self.details(turn)).font(.caption).foregroundStyle(.tertiary).lineLimit(2).help(Self.details(turn))
            Spacer(minLength: 0)
            if !turn.answer.isEmpty { action("doc.on.doc", "Copy the answer as Markdown") { Pasteboard.copy(turn.answer) } }
            if isLast, !turn.isFromAgent {
                action("arrow.clockwise", turn.failure == nil ? "Ask again, about the session as it is now" : "Try again") {
                    if model.sessionChanged { model.usesNewState = true }
                    model.askAgain()
                }
                .disabled(model.running != nil || model.obstacle != nil)
            }
        }
    }

    private func action(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    static func details(_ turn: AssistantConversation.Turn) -> String {
        var parts = [turn.isFromAgent ? turn.provider : AssistantProvider(rawValue: turn.provider)?.title ?? turn.provider]
        if let model = turn.model { parts.append(model) }
        if let usage = turn.usage {
            if let input = usage.inputTokens, let output = usage.outputTokens { parts.append("\(input.formatted()) + \(output.formatted()) tokens") }
            if let cost = usage.costUSD, cost > 0 { parts.append(cost.formatted(.currency(code: "USD").precision(.fractionLength(2...4)))) }
        }
        if let seconds = turn.answeredAt?.timeIntervalSince(turn.askedAt), !turn.isFromAgent, seconds >= 0 { parts.append(Format.duration(seconds: seconds)) }
        if turn.includedIdentifiers { parts.append("identifiers included") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Banners

/// What the next question must be told: that it is Offline, that another play is on the device.
private struct AssistantBanners: View {
    @Bindable var model: AssistantModel

    var body: some View {
        VStack(spacing: 0) {
            if model.isOffline, !model.turns.isEmpty {
                banner("wifi.slash", AssistantFailure.offline.explanation(model.provider), tint: .gray) { EmptyView() }
            }
            if model.sessionChanged, model.running == nil {
                banner("arrow.triangle.2.circlepath", "The session changed since. Now: \(model.subject.title)", tint: Theme.accent) {
                    Toggle("Include the new state", isOn: $model.usesNewState)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("Off: the next question is still about “\(model.conversation?.subject?.title ?? "")”. On: it is about what is on the device now.")
                }
            }
            if model.includesIdentifiers {
                banner("person.crop.circle.badge.exclamationmark", "The next question includes the request’s identifiers (user, device, address, consent).", tint: .orange) {
                    Button("Redact them") { model.includesIdentifiers = false }.controlSize(.small)
                }
            }
            if let problem = model.folderProblem { banner("folder.badge.questionmark", problem, tint: .orange) { EmptyView() } }
            if let error = model.library.lastError { banner("externaldrive.badge.exclamationmark", error, tint: .orange) { EmptyView() } }
        }
    }

    private func banner(_ symbol: String, _ text: String, tint: Color, @ViewBuilder accessory: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                accessory()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(tint.opacity(0.08))
        .overlay(alignment: .top) { Divider() }
    }
}
