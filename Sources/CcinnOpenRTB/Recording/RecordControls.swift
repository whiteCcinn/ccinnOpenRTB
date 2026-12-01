import AppKit
import SwiftUI

extension FocusedValues {
    /// The recorder of the focused main window (menu commands).
    @Entry var adRecorder: AdRecorder?
}

/// The Record button and its menu, in the simulator's header. Owns its window's recorder.
struct RecordControls: View {
    let session: AdSession
    @State private var recorder: AdRecorder?

    var body: some View {
        ZStack {
            if let recorder { RecordButtons(recorder: recorder) }
        }
        .focusedSceneValue(\.adRecorder, recorder)
        .background { WindowReader { recorder?.window = $0 } }
        .onAppear {
            RecordingHousekeeping.start()
            if recorder == nil { recorder = AdRecorder(session: session) }
        }
    }
}

struct RecordButtons: View {
    @Bindable var recorder: AdRecorder

    var body: some View {
        HStack(spacing: 2) {
            RecordButton(recorder: recorder)
                .popover(item: $recorder.reviewed, arrowEdge: .bottom) { recording in
                    RecordingReview(recording: recording, recorder: recorder).id(recording.id)
                }
            // While recording the header's room is the time's; the menu bar has the screenshots.
            if recorder.phase != .recording { RecordMenu(recorder: recorder) }
        }
        .popover(isPresented: showsProblem, arrowEdge: .bottom) { RecordingProblem(recorder: recorder) }
    }

    private var showsProblem: Binding<Bool> {
        Binding(get: { recorder.problem != nil }, set: { if !$0 { recorder.problem = nil } })
    }
}

/// ● to record; the time, red, while recording.
private struct RecordButton: View {
    let recorder: AdRecorder

    var body: some View {
        Button(action: recorder.toggle) {
            HStack(spacing: 5) {
                Image(systemName: isRecording ? "stop.circle.fill" : "record.circle")
                    .font(.system(size: 15, weight: .medium))
                if isRecording { Text(RecordingFormat.clock(recorder.elapsed)).font(.callout.weight(.semibold)).monospacedDigit() }
            }
            .foregroundStyle(isRecording ? Color.white : Color.red)
            .padding(.horizontal, isRecording ? 8 : 4)
            .frame(height: 24)
            .background(isRecording ? Color.red : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(recorder.phase == .starting || recorder.phase == .finishing)
        .opacity(recorder.phase == .starting || recorder.phase == .finishing ? 0.5 : 1)
        .help(isRecording ? "Stop recording (⌥⌘R)" : "Record the device (⌥⌘R)")
        .accessibilityLabel(isRecording ? "Stop recording" : "Record the device")
        .accessibilityValue(isRecording ? RecordingFormat.clock(recorder.elapsed) : "")
    }

    private var isRecording: Bool { recorder.phase == .recording }
}

private struct RecordMenu: View {
    let recorder: AdRecorder

    var body: some View {
        Menu {
            RecordMenuItems(recorder: recorder)
        } label: {
            Image(systemName: "chevron.down").imageScale(.small)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Recording and screenshots")
        .accessibilityLabel("Recording options")
    }
}

/// The header's menu.
private struct RecordMenuItems: View {
    @Bindable var recorder: AdRecorder

    var body: some View {
        RecordActionItems(recorder: recorder)
        Divider()
        RecordOptionItems(recorder: recorder)
        if !recorder.recordings.isEmpty {
            Divider()
            Menu("Unsaved Recordings") {
                ForEach(recorder.recordings) { recording in
                    Button("\(recording.file.deletingPathExtension().lastPathComponent) · \(RecordingFormat.length(recording.duration))") {
                        recorder.reviewed = recording
                    }
                }
            }
        }
    }
}

private struct RecordActionItems: View {
    let recorder: AdRecorder

    var body: some View {
        Button(recorder.phase == .recording ? "Stop Recording" : "Record", action: recorder.toggle)
        Button("Record a Render") { Task { await recorder.start(rendering: true) } }
            .disabled(recorder.isBusy || recorder.session.selectedCandidate == nil)
        Divider()
        Button("Copy Screenshot", action: recorder.copyStill)
        Button("Save Screenshot…", action: recorder.saveStill)
        Button("Save Report…", action: recorder.saveReport)
    }
}

private struct RecordOptionItems: View {
    @Bindable var recorder: AdRecorder

    var body: some View {
        Toggle("Show Touches", isOn: $recorder.options.showsTouches)
        Toggle("Record the Ad's Sound", isOn: $recorder.options.sound)
        Picker("Background", selection: $recorder.options.background) {
            ForEach(RecordingOptions.Background.allCases) { Text($0.title).tag($0) }
        }
        Picker("Picture", selection: $recorder.options.shape) {
            ForEach(RecordingOptions.Shape.allCases) { Text($0.title).tag($0) }
        }
        Picker("Frame Rate", selection: $recorder.options.framesPerSecond) {
            Text("30 per second").tag(30)
            Text("60 per second").tag(60)
        }
        Picker("Stop After", selection: $recorder.options.limit) {
            ForEach(RecordingOptions.limits, id: \.self) { Text(RecordingFormat.length($0)).tag($0) }
        }
    }
}

/// What went wrong, and what still works.
private struct RecordingProblem: View {
    let recorder: AdRecorder

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Recording", systemImage: "exclamationmark.triangle").font(.headline)
            Text(recorder.problem ?? "").font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Copy Screenshot", action: recorder.copyStill)
                Button("Save Screenshot…", action: recorder.saveStill)
            }
        }
        .padding(Theme.Metrics.cardPadding)
        .frame(width: 300, alignment: .leading)
    }
}

/// Recording in the Simulator menu.
struct RecordingCommandSection: View {
    let recorder: AdRecorder?

    var body: some View {
        Button(recorder?.phase == .recording ? "Stop Recording" : "Record") { recorder?.toggle() }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(recorder == nil)
        Button("Record a Render") { if let recorder { Task { await recorder.start(rendering: true) } } }
            .disabled(recorder == nil || recorder?.isBusy == true || recorder?.session.selectedCandidate == nil)
        Button("Copy Screenshot of the Device") { recorder?.copyStill() }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(recorder == nil)
        Button("Save Report…") { recorder?.saveReport() }
            .disabled(recorder == nil)
        Button("Save Screenshot of the Device…") { recorder?.saveStill() }
            .disabled(recorder == nil)
    }
}

extension AdRecorder {
    func toggle() {
        Task {
            if phase == .recording { await stop() } else { await start() }
        }
    }

    func copyStill() {
        Task {
            do {
                let data = try await still()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(data, forType: .png)
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    func saveStill() {
        Task {
            do {
                // Taken now, not when the panel closes.
                let data = try await still()
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.png]
                panel.nameFieldStringValue = RecordingFolder.fileName(session.device.name) + ".png"
                guard await panel.begin() == .OK, let url = panel.url else { return }
                try data.write(to: url, options: .atomic)
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// Tells which window a view is in.
private struct WindowReader: NSViewRepresentable {
    let found: @MainActor (NSWindow?) -> Void

    final class Reader: NSView {
        var found: (@MainActor (NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found?(window)
        }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.found = found
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {
        view.found = found
        // Also once the recorder exists: it is made after the view is in its window.
        if let window = view.window { found(window) }
    }
}

/// The recordings folder: emptied of what others left at launch, removed at quit.
@MainActor
enum RecordingHousekeeping {
    private static var token: (any NSObjectProtocol)?

    static func start() {
        guard token == nil else { return }
        token = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            RecordingFolder.app.cleanAtQuit()
        }
        Task.detached(priority: .utility) { RecordingFolder.app.cleanAtLaunch() }
    }
}
