import AppKit
import SwiftUI

/// The finished recording: a looping preview, the cut, and where it can go.
struct RecordingReview: View {
    static let width: CGFloat = 360
    static let privacyNote = "Shows the device: the ad, the mock app, and any store or landing page you opened. "
        + "It stays on this Mac, in a temporary folder until you save it or quit; nothing is uploaded."

    @State private var model: RecordingReviewModel
    @State private var preview: RecordingPreviewModel

    init(recording: Recording, recorder: AdRecorder) {
        _model = State(initialValue: RecordingReviewModel(recording: recording, recorder: recorder))
        _preview = State(initialValue: RecordingPreviewModel(file: recording.file))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RecordingPreview(model: preview)
                .frame(width: Self.width - 2 * Theme.Metrics.cardPadding, height: 300)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius))
            RecordingTrimBar(model: model, position: preview.position)
            RecordingFacts(model: model, preview: preview)
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            RecordingActions(model: model)
            Divider()
            Label(Self.privacyNote, systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Metrics.cardPadding)
        .frame(width: Self.width)
        .onAppear { preview.play(model.range) }
        .onDisappear { preview.stop() }
        .onChange(of: model.range) { _, range in preview.play(range) }
    }
}

/// Length, size, why it ended.
private struct RecordingFacts: View {
    let model: RecordingReviewModel
    let preview: RecordingPreviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(facts).font(.callout).monospacedDigit()
                Spacer(minLength: 4)
                if model.recording.hasSound {
                    Button { preview.isMuted.toggle() } label: { Image(systemName: preview.isMuted ? "speaker.slash" : "speaker.wave.2") }
                        .buttonStyle(.plain)
                        .help(preview.isMuted ? "Play the preview's sound" : "Mute the preview")
                        .accessibilityLabel(preview.isMuted ? "Play the preview's sound" : "Mute the preview")
                }
            }
            if let note = model.recording.note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var facts: String {
        let recording = model.recording
        let length = RecordingFormat.length(model.range.duration)
        let part = model.isWhole ? length : "\(length) of \(RecordingFormat.length(recording.duration))"
        return "\(part) · \(recording.width)×\(recording.height) · \(Format.bytes(recording.bytes))"
    }
}

private struct RecordingActions: View {
    let model: RecordingReviewModel
    @State private var shareAnchor = AnchorBox()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button("Save…", action: model.saveMovie).buttonStyle(.borderedProminent)
                Button("Copy", action: model.copyMovie).help("Copy the movie file")
                Button("Share…") { model.shareMovie(from: shareAnchor.view) }
                    .background { AnchorView(box: shareAnchor) }
                Spacer(minLength: 0)
                Button(action: model.revealMovie) { Image(systemName: "folder") }
                    .help("Show in Finder")
                    .accessibilityLabel("Show in Finder")
                Button(role: .destructive, action: model.delete) { Image(systemName: "trash") }
                    .help("Delete the recording")
                    .accessibilityLabel("Delete the recording")
            }
            GIFActions(model: model)
        }
        .disabled(model.busy != nil)
    }
}

private struct GIFActions: View {
    let model: RecordingReviewModel

    var body: some View {
        HStack(spacing: 6) {
            if let busy = model.busy {
                if let progress = model.progress {
                    ProgressView(value: progress).frame(width: 110)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(busy).font(.caption).foregroundStyle(.secondary)
            } else if let gif = model.gif, gif.range == model.range {
                Text("GIF · \(gif.width)×\(gif.height) · \(Format.bytes(gif.bytes))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Copy GIF", action: model.copyGIF)
                Button("Save GIF…", action: model.saveGIF)
            } else {
                Button("Export GIF") { Task { await model.makeGIF() } }
                    .help("12 pictures a second, at most 480 pixels wide and 20 seconds long")
                if model.range.duration > GIFExporter.longest {
                    Text("its first 20 s").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .controlSize(.small)
        .frame(height: 22)
    }
}

/// The kept part: two handles on a bar, and where the preview is.
private struct RecordingTrimBar: View {
    static let handle: CGFloat = 10

    let model: RecordingReviewModel
    let position: Double

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { space in
                let width = max(1, space.size.width - 2 * Self.handle)
                let start = place(model.range.start, width: width), end = place(model.range.end, width: width)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                    Rectangle().fill(Theme.accent.opacity(0.25)).frame(width: max(0, end - start)).offset(x: Self.handle + start)
                    Rectangle().fill(Color.primary.opacity(0.6)).frame(width: 1.5).offset(x: Self.handle + place(position, width: width))
                    TrimHandle(title: "Start", value: model.range.start, change: { model.setStart($0) })
                        .offset(x: start)
                        .gesture(drag(width: width, offset: Self.handle) { model.setStart($0) })
                    TrimHandle(title: "End", value: model.range.end, change: { model.setEnd($0) })
                        .offset(x: Self.handle + end)
                        .gesture(drag(width: width, offset: Self.handle) { model.setEnd($0) })
                }
                .coordinateSpace(name: "trim")
            }
            .frame(height: 24)
            HStack {
                Text(RecordingFormat.length(model.range.start))
                Spacer()
                Text(RecordingFormat.length(model.range.end))
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .help("Drag the ends to cut the recording")
    }

    private func place(_ time: Double, width: CGFloat) -> CGFloat {
        let total = model.recording.duration
        guard total > 0, time.isFinite else { return 0 }
        return width * CGFloat(min(1, max(0, time / total)))
    }

    private func drag(width: CGFloat, offset: CGFloat, _ change: @escaping (Double) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("trim"))
            .onChanged { change(Double((($0.location.x - offset) / width)) * model.recording.duration) }
    }
}

private struct TrimHandle: View {
    let title: String
    let value: Double
    let change: (Double) -> Void

    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Theme.accent)
            .overlay { Capsule().fill(.white.opacity(0.8)).frame(width: 2, height: 10) }
            .frame(width: RecordingTrimBar.handle)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityValue(RecordingFormat.length(value))
            .accessibilityAdjustableAction { change(value + ($0 == .increment ? 0.5 : -0.5)) }
    }
}

/// Holds an AppKit view for the share menu to come out of.
@MainActor
private final class AnchorBox {
    weak var view: NSView?
}

private struct AnchorView: NSViewRepresentable {
    let box: AnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}
