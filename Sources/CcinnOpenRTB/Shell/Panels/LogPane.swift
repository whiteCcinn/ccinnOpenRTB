import RTBKit
import SwiftUI

/// The Log tab: the session's timeline (what each play did, why, what it sent and what it has not sent yet) and the
/// renderer console.
struct LogPane: View {
    enum Source: String, CaseIterable, Identifiable {
        case timeline = "Timeline"
        case console = "Console"
        var id: String { rawValue }
    }

    let session: AdSession
    @State private var source: Source = .timeline
    @State private var model: TimelineViewModel

    init(session: AdSession, model: TimelineViewModel = TimelineViewModel()) {
        self.session = session
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            LogBar(session: session, source: $source, model: model)
            Divider()
            switch source {
            case .timeline: TimelineList(session: session, model: model)
            case .console: ConsoleList(lines: session.console)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Bar

/// What is shown, filtered and copied. Two lines, so it fits a narrow panel.
private struct LogBar: View {
    let session: AdSession
    @Binding var source: LogPane.Source
    @Bindable var model: TimelineViewModel

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Picker("Log", selection: $source) {
                    ForEach(LogPane.Source.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 4)
                if source == .timeline { copyButton }
                Button("Clear", action: clear)
                    .controlSize(.small)
                    .help(source == .timeline ? "Empty the timeline" : "Empty the console")
            }
            if source == .timeline { filterLine }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var copyButton: some View {
        Button {
            Pasteboard.copy(TimelineText.timeline(session.timelineSections(model.filter), droppedRows: session.timeline.droppedRows, current: session.current))
        } label: {
            Label("Copy", systemImage: "doc.on.doc").labelStyle(.iconOnly)
        }
        .controlSize(.small)
        .disabled(session.timeline.plays.isEmpty && session.timeline.entries.isEmpty)
        .help(model.filter.isActive ? "Copy the rows shown as text" : "Copy the whole timeline as text")
    }

    private var filterLine: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                kindPicker.pickerStyle(.segmented).frame(width: 190)
                kindPicker.pickerStyle(.menu).fixedSize()
            }
            SearchField(text: $model.filter.search)
        }
    }

    private var kindPicker: some View {
        Picker("Show", selection: $model.filter.kind) {
            ForEach(TimelineFilter.Kind.allCases) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
        .controlSize(.small)
        .help("All rows, the ones that produced trackers, or the ones with a problem")
    }

    private func clear() {
        switch source {
        case .timeline: session.clearLifecycleLog()
        case .console: session.clearConsole()
        }
    }
}

private struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).imageScale(.small)
            TextField("Event, URL, source", text: $text)
                .textFieldStyle(.plain)
                .font(.callout)
                .accessibilityLabel("Search the timeline")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(minWidth: 96, maxWidth: .infinity)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius))
    }
}

// MARK: - Console

private struct ConsoleList: View {
    let lines: [ConsoleLine]

    var body: some View {
        if lines.isEmpty {
            ContentUnavailableView("Console Is Empty", systemImage: "terminal",
                                   description: Text("MRAID bridge calls, player and Native renderer messages appear here."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol(for: line.entry.level)).foregroundStyle(color(for: line.entry.level)).font(.caption)
                    Text(line.entry.origin).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                    Text(line.entry.message).font(Theme.monospacedSmall).textSelection(.enabled)
                }
            }
            .listStyle(.plain)
        }
    }

    private func symbol(for level: RendererLogEntry.Level) -> String {
        switch level {
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "xmark.octagon"
        }
    }

    private func color(for level: RendererLogEntry.Level) -> Color {
        switch level {
        case .info: .secondary
        case .warning: .orange
        case .error: .red
        }
    }
}
