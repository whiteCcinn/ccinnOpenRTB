import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// One row: when, what, why and what it produced; it opens to each request.
struct TimelineRowView: View {
    let entry: LifecycleLogEntry
    let podSize: Int
    let session: AdSession
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let requests = session.current(entry.requests)
        if entry.isSeparator {
            TimelineSeparator(entry: entry)
        } else {
            HStack(alignment: .top, spacing: TimelineStyle.spacing) {
                TimelineTime(entry: entry)
                TimelineRail(symbol: TimelineStyle.symbol(for: entry), color: TimelineStyle.color(for: entry), isQuiet: entry.outcome == .note)
                VStack(alignment: .leading, spacing: 6) {
                    heading(requests)
                    if isOpen { TimelineRequests(requests: requests, count: requestCount, show: show) }
                }
                .padding(.bottom, 8)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, TimelineStyle.gutter)
            .contextMenu { menu(requests) }
        }
    }

    private var requestCount: Int {
        if case let .fired(count) = entry.outcome { return max(count, entry.requests.count) }
        return entry.requests.count
    }

    private func show(_ id: UUID) {
        NetworkEntryLink.show(id, in: session.monitor, openWindow: openWindow)
    }

    @ViewBuilder private func heading(_ requests: [NetworkEntry]) -> some View {
        let heading = TimelineRowHeading(entry: entry, podSize: podSize, requests: requests, isOpen: isOpen)
        if requests.isEmpty {
            heading.accessibilityElement(children: .combine)
        } else {
            Button(action: toggle) { heading.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(TimelineRowHeading.spoken(entry, podSize: podSize, requests: requests))
                .accessibilityHint(isOpen ? "Closes its requests" : "Opens its requests")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, toggle)
        }
    }

    @ViewBuilder private func menu(_ requests: [NetworkEntry]) -> some View {
        Button("Copy Row") { Pasteboard.copy(TimelineText.row(entry, podSize: podSize, requests: requests)) }
        if !requests.isEmpty {
            Button(requests.count == 1 ? "Copy URL" : "Copy \(requests.count) URLs") { Pasteboard.copy(requests.map(\.url).joined(separator: "\n")) }
            if let first = requests.first {
                Divider()
                Button("Show in Network Log") { show(first.id) }
            }
        }
    }
}

/// The row's offset from its play's render; the time of day is its tooltip.
struct TimelineTime: View {
    let entry: LifecycleLogEntry

    var body: some View {
        Text(entry.offset.map(TimelineFormat.offset) ?? "")
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: TimelineStyle.timeWidth, alignment: .trailing)
            .padding(.top, 2)
            .help(TimelineFormat.timeOfDay(entry.time))
            .accessibilityHidden(true)
    }
}

struct TimelineRowHeading: View {
    let entry: LifecycleLogEntry
    let podSize: Int
    let requests: [NetworkEntry]
    let isOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(entry.outcome == .note ? .callout : .callout.weight(.medium))
                    .foregroundStyle(entry.outcome == .note ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(entry.outcome == .note ? 3 : 2)
                Spacer(minLength: 4)
                if !requests.isEmpty { DisclosureMark(isOpen: isOpen) }
            }
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
            }
            if !requests.isEmpty { RequestTallyView(tally: RequestTally(requests), produced: produced) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(Self.tooltip(entry, podSize: podSize, requests: requests))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(entry, podSize: podSize, requests: requests))
    }

    private var title: String { entry.event?.title(podSize: podSize) ?? entry.label }

    /// Why it happened; or why it fired nothing.
    private var detail: String? {
        if let reason = entry.reason { return reason }
        guard let why = entry.why else { return nil }
        return entry.event != nil && entry.outcome == .fired(requests: 0) ? why + " · sends nothing" : why
    }

    private var produced: String {
        guard case let .fired(count) = entry.outcome else { return TimelineFormat.produced(requests, count: requests.count) }
        return TimelineFormat.produced(requests, count: count)
    }

    static func tooltip(_ entry: LifecycleLogEntry, podSize: Int, requests: [NetworkEntry]) -> String {
        TimelineFormat.timeOfDay(entry.time) + " · " + entry.origin + "\n" + TimelineText.row(entry, podSize: podSize, requests: [])
            .trimmingCharacters(in: .whitespaces)
    }

    /// The row as one sentence for VoiceOver.
    static func spoken(_ entry: LifecycleLogEntry, podSize: Int, requests: [NetworkEntry]) -> String {
        let title = entry.event?.title(podSize: podSize) ?? entry.label
        let time = entry.offset.map { ExpectedEventText.seconds($0).replacingOccurrences(of: " s", with: " seconds") + " in" }
        return [time, title, entry.why, TimelineText.outcome(entry, requests: requests)].compactMap { $0 }.joined(separator: ", ")
    }
}

/// What a row produced and how it went: `billing · 1 recorded`.
struct RequestTallyView: View {
    let tally: RequestTally
    let produced: String

    var body: some View {
        let kind = tally.worst ?? .recorded
        HStack(spacing: 5) {
            Label(tally.text, systemImage: TimelineStyle.symbol(for: kind))
                .labelStyle(TightLabelStyle())
                .foregroundStyle(TimelineStyle.color(for: kind))
            Text(produced)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            if tally.unknownMacros > 0 {
                Image(systemName: "questionmark.circle")
                    .foregroundStyle(Color(nsColor: .macroUnknown))
                    .help("\(tally.unknownMacros) of them kept a macro")
            }
        }
        .font(.caption)
        .lineLimit(1)
    }
}

/// Symbol and text with the gap of a line of text.
struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// A change of the session around the ad: its mode, its device.
struct TimelineSeparator: View {
    let entry: LifecycleLogEntry

    var body: some View {
        HStack(spacing: 8) {
            line
            Label(entry.label, systemImage: symbol)
                .labelStyle(TightLabelStyle())
                .font(.caption.weight(isReal ? .semibold : .regular))
                .foregroundStyle(isReal ? TimelineStyle.failure : .secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            line
        }
        .padding(.horizontal, TimelineStyle.gutter)
        .padding(.vertical, 6)
        .help(TimelineFormat.timeOfDay(entry.time))
        .contextMenu { Button("Copy Row") { Pasteboard.copy(TimelineText.row(entry, podSize: 0, requests: [])) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.label)
    }

    private var isReal: Bool { entry.mode == .real }

    /// The mode it changed to, else the device or a setting.
    private var symbol: String { entry.label.hasPrefix(entry.mode.title) ? entry.mode.systemImage : "slider.horizontal.3" }

    private var line: some View {
        Rectangle()
            .fill(isReal ? TimelineStyle.failure.opacity(0.4) : Color.secondary.opacity(0.25))
            .frame(minWidth: 8, maxHeight: 1)
            .frame(height: 1)
    }
}
