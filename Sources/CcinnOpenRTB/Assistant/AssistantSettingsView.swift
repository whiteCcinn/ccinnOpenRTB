import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// Settings ▸ Assistant: which command answers, where it is, its model and time limit, and what is kept.
struct AssistantSettingsView: View {
    @Bindable var settings: AssistantSettings
    let engine: AssistantEngine
    let library: AssistantLibrary

    init(settings: AssistantSettings = .shared, engine: AssistantEngine = .shared, library: AssistantLibrary = .shared) {
        self.settings = settings
        self.engine = engine
        self.library = library
    }

    var body: some View {
        Form {
            Section {
                Picker("Ask", selection: $settings.provider) {
                    ForEach(AssistantProvider.allCases) { Text($0.title).tag($0) }
                }
                Picker("Time limit", selection: $settings.timeLimit) {
                    ForEach(timeLimits, id: \.self) { Text("\($0) seconds").tag($0) }
                }
            } footer: {
                Text("Questions go to Anthropic or OpenAI through your own command-line tool and account. The app’s network gate does not cover that tool’s traffic; in Offline it is never started.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(AssistantProvider.allCases) { provider in
                AssistantCommandSection(provider: provider, settings: settings, engine: engine)
            }
            AssistantRetentionSection(settings: settings, library: library)
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
        .task {
            await library.loadIfNeeded()
            for provider in AssistantProvider.allCases { await engine.find(provider) }
        }
    }

    private var timeLimits: [Int] {
        AssistantSettings.timeLimitChoices.contains(settings.timeLimit) ? AssistantSettings.timeLimitChoices : (AssistantSettings.timeLimitChoices + [settings.timeLimit]).sorted()
    }
}

/// One command: the detected path and version, a path of the user's own, its model.
private struct AssistantCommandSection: View {
    let provider: AssistantProvider
    let settings: AssistantSettings
    let engine: AssistantEngine
    @State private var path = ""
    @State private var model = ""
    @State private var isDetecting = false

    var body: some View {
        Section(provider.title) {
            LabeledContent("Detected") {
                HStack(spacing: 8) {
                    AssistantFindingLabel(provider: provider, finding: engine.detected[provider] ?? .unknown)
                    Button(isDetecting ? "Detecting…" : "Detect Again", action: detect).controlSize(.small).disabled(isDetecting)
                }
            }
            LabeledContent("Path") {
                VStack(alignment: .trailing, spacing: 4) {
                    TextField("Path", text: $path, prompt: Text("The detected one"))
                        .labelsHidden()
                        .font(Theme.monospacedSmall)
                        .multilineTextAlignment(.trailing)
                        .onSubmit { use(path) }
                    HStack(spacing: 8) {
                        Button("Choose…", action: choose)
                        Button("Use Detected") { use("") }.disabled(settings.manualPath(provider) == nil && path.isEmpty)
                    }
                    .controlSize(.small)
                    if settings.manualPath(provider) != nil { AssistantFindingLabel(provider: provider, finding: engine.finding(provider)) }
                }
            }
            LabeledContent("Model") {
                TextField("Model", text: $model, prompt: Text("Its own default"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .onChange(of: model) { _, model in settings.setModel(model, for: provider) }
            }
            if !model.isEmpty, AssistantArguments.sanitized(model) == nil {
                Text("This is no model’s name: the command’s own default is used.").font(.caption).foregroundStyle(.orange)
            }
            if let note = provider.remainingToolsNote {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            path = settings.manualPath(provider) ?? ""
            model = settings.modelText(provider)
        }
    }

    private func detect() {
        isDetecting = true
        Task {
            await engine.detectAgain()
            isDetecting = false
        }
    }

    private func use(_ text: String) {
        settings.setManualPath(text, for: provider)
        path = settings.manualPath(provider) ?? ""
        Task { await engine.pathChanged(provider) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        // A command is often a link: the link is kept, so an update behind it is followed.
        panel.resolvesAliases = false
        panel.prompt = "Use"
        panel.message = "Choose the \(provider.command) command."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        use(url.path)
    }
}

/// A command's path and version, or why it cannot be used.
struct AssistantFindingLabel: View {
    let provider: AssistantProvider
    let finding: AssistantEngine.Finding

    var body: some View {
        switch finding {
        case .unknown:
            Text("Not looked for yet").foregroundStyle(.secondary)
        case .searching:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Looking…").foregroundStyle(.secondary)
            }
        case .missing:
            Label("Not found", systemImage: "questionmark.circle").foregroundStyle(.orange)
        case let .found(command):
            VStack(alignment: .trailing, spacing: 2) {
                Text(command.path).font(Theme.monospacedSmall).textSelection(.enabled).lineLimit(1).truncationMode(.middle).help(command.path)
                if let problem = command.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("Version \(command.version ?? "unknown")", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                }
            }
        }
    }
}

private struct AssistantRetentionSection: View {
    @Bindable var settings: AssistantSettings
    let library: AssistantLibrary
    @State private var asksToDelete = false

    var body: some View {
        Section {
            Picker("Keep conversations for", selection: $settings.retention.days) {
                ForEach(Self.choices(AssistantRetention.dayChoices, settings.retention.days), id: \.self) { Text("\($0) days").tag($0) }
            }
            Picker("At most", selection: $settings.retention.count) {
                ForEach(Self.choices(AssistantRetention.countChoices, settings.retention.count), id: \.self) { Text("\($0) conversations").tag($0) }
            }
            Picker("On disk, at most", selection: $settings.retention.bytes) {
                ForEach(Self.choices(AssistantRetention.megabyteChoices.map { $0 << 20 }, settings.retention.bytes), id: \.self) { Text(Format.bytes($0)).tag($0) }
            }
            LabeledContent("Kept now") {
                HStack(spacing: 8) {
                    Text("\(library.conversations.count) · \(Format.bytes(library.bytes))").monospacedDigit()
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: library.store.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                        NSWorkspace.shared.activateFileViewerSelecting([library.store.directory])
                    }
                    .controlSize(.small)
                    Button("Delete All…", role: .destructive) { asksToDelete = true }.controlSize(.small).disabled(library.conversations.isEmpty && library.bytes == 0)
                }
            }
        } header: {
            Text("History")
        } footer: {
            Text("Cleaned up at launch and once a day. A conversation you Keep is never removed by the clean-up. What is stored of a session never has the request’s identifiers; the commands save nothing of their own.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: settings.retention) { Task { await library.clean() } }
        .alert("Delete every conversation?", isPresented: $asksToDelete) {
            Button("Delete All", role: .destructive) { Task { await library.deleteAll() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(library.conversations.count) conversations are removed from this Mac, the ones you keep too.")
        }
    }

    private static func choices(_ choices: [Int], _ current: Int) -> [Int] {
        choices.contains(current) ? choices : (choices + [current]).sorted()
    }
}
