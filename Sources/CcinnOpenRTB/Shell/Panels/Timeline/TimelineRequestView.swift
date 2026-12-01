import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// The requests of an open row.
struct TimelineRequests: View {
    let requests: [NetworkEntry]
    /// How many the row produced; the log keeps `LifecycleLogEntry.requestLimit`.
    let count: Int
    let show: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(requests) { TimelineRequestView(entry: $0, show: show) }
            if count > requests.count {
                Text("\(count - requests.count) more are in the Network log").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// One request: its template, what its macros became, and how it went.
struct TimelineRequestView: View {
    let entry: NetworkEntry
    let show: (UUID) -> Void

    var body: some View {
        let outcome = RequestOutcome(entry)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                CategoryBadge(category: entry.category)
                Spacer(minLength: 2)
                action("doc.on.doc", "Copy URL") { Pasteboard.copy(entry.url) }
                action("arrow.up.forward.square", "Show in Network Log") { show(entry.id) }
            }
            Label(outcome.text, systemImage: TimelineStyle.symbol(for: outcome.kind))
                .labelStyle(TightLabelStyle())
                .font(.caption)
                .foregroundStyle(TimelineStyle.color(for: outcome.kind))
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .help(outcome.text)
            if entry.template != entry.url { line("Template", MacroHighlighter.template(entry)) }
            line(entry.template == entry.url ? "URL" : "Value", MacroHighlighter.expanded(entry))
            if !entry.unknownMacros.isEmpty {
                Label("Left as is: " + entry.unknownMacros.joined(separator: " "), systemImage: "questionmark.circle")
                    .labelStyle(TightLabelStyle())
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: .macroUnknown))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(entry.source)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(entry.source)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.Metrics.smallCornerRadius).strokeBorder(Color.secondary.opacity(0.15)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(Theme.label(for: entry.category)), \(outcome.text)")
    }

    private func line(_ title: String, _ text: AttributedString) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.tertiary)
            Text(text)
                .font(Theme.monospacedSmall)
                .textSelection(.enabled)
                .lineLimit(8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func action(_ symbol: String, _ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).frame(width: 20, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .help(title)
        .accessibilityLabel(title)
    }
}
