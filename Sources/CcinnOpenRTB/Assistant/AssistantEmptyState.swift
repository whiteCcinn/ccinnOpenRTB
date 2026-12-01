import CcinnOpenRTBKit
import SwiftUI

/// Before the first question: what it is, what it needs, and questions to begin with.
struct AssistantEmptyState: View {
    let model: AssistantModel

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 20)
            switch model.obstacle {
            case .offline?: EmptyView()
            case .notInstalled?, .notRunnable?: AssistantSetupHelp(model: model)
            default: suggestions
            }
            AssistantPrivacyNote(model: model)
        }
        .frame(maxWidth: 440)
    }

    private var symbol: String {
        switch model.obstacle {
        case .offline?: "wifi.slash"
        case .notInstalled?, .notRunnable?: "terminal"
        default: "sparkles"
        }
    }

    private var title: String {
        switch model.obstacle {
        case .offline?: "Offline"
        case .notInstalled?: "\(model.provider.title) was not found"
        case .notRunnable?: "\(model.provider.title) does not run"
        default: "Ask about this session"
        }
    }

    private var message: String {
        if let obstacle = model.obstacle { return obstacle.explanation(model.provider) }
        if case .searching = model.finding { return "Looking for your \(model.provider.command) command…" }
        return "Your own \(model.provider.title) command reads what this session recorded and explains it."
    }

    private var suggestions: some View {
        VStack(spacing: 8) {
            ForEach(AssistantModel.suggestions, id: \.self) { question in
                Button { model.suggest(question) } label: {
                    HStack(spacing: 8) {
                        Text(question).font(.callout).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.down.left").font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(model.running != nil)
                .help("Put this question into the field")
            }
        }
    }
}

/// The command is missing, or does not run: what to do.
private struct AssistantSetupHelp: View {
    let model: AssistantModel
    @State private var isDetecting = false

    var body: some View {
        VStack(spacing: 10) {
            if case let .found(command) = model.finding {
                Text(command.path).font(Theme.monospacedSmall).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3).truncationMode(.middle)
            }
            HStack(spacing: 8) {
                Button(isDetecting ? "Detecting…" : "Detect Again") {
                    isDetecting = true
                    Task {
                        await model.engine.detectAgain()
                        isDetecting = false
                    }
                }
                .disabled(isDetecting)
                SettingsLink { Text("Choose a Path…") }
            }
            VStack(spacing: 2) {
                Text("How to install it:").font(.caption).foregroundStyle(.secondary)
                Text(model.provider.installPage).font(.caption).textSelection(.enabled).multilineTextAlignment(.center)
            }
        }
    }
}

/// What leaves the Mac, to whom, before anything does.
private struct AssistantPrivacyNote: View {
    let model: AssistantModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Nothing is sent until you press Send. A question and what the session recorded then go to \(model.provider.company) through your own \(model.provider.title) command and account.",
                  systemImage: "lock")
            Label("The request’s identifiers are redacted. The ad’s markup is untrusted, so the command runs without tools, in an empty folder.", systemImage: "shield.lefthalf.filled")
            if let note = model.provider.remainingToolsNote { Label(note, systemImage: "exclamationmark.triangle") }
            Button("Read what is sent…") { model.showsPreview = true }
                .buttonStyle(.link)
                .foregroundStyle(Theme.accent)
                .disabled(model.isOffline)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
