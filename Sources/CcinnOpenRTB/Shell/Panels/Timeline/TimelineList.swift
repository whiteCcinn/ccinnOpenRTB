import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// The session's timeline: one section per play, oldest first, with what happened and what has not.
struct TimelineList: View {
    let session: AdSession
    let model: TimelineViewModel
    /// The end of the list is on screen: new rows are followed.
    @State private var showsEnd = true

    private static let end = "end"

    var body: some View {
        let newest = session.timeline.plays.last?.id
        let sections = session.timelineSections(model.filter) { model.isOpen(play: $0.id, isNewest: $0.id == newest) }
        if session.timeline.entries.isEmpty, !sections.contains(where: { !$0.expected.isEmpty }) {
            placeholder("No Events Yet", "Render a bid: what the ad does, why, what it sends and what it has not sent yet appear here.")
        } else if sections.isEmpty {
            placeholder("Nothing Found", "No row of the timeline matches the filter.")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if session.timeline.droppedRows > 0 { TimelineDroppedNotice(count: session.timeline.droppedRows) }
                        ForEach(sections) { section in
                            TimelineSectionView(section: section, isNewest: section.id == newest, session: session, model: model)
                        }
                        Color.clear.frame(height: 1).id(Self.end)
                            .onAppear { showsEnd = true }
                            .onDisappear { showsEnd = false }
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: session.timeline.entries.last?.id) { _, last in
                    guard last != nil, showsEnd, model.openRows.isEmpty else { return }
                    proxy.scrollTo(Self.end, anchor: .bottom)
                }
            }
        }
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: "list.bullet.rectangle", description: Text(text))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The log's cap dropped rows.
struct TimelineDroppedNotice: View {
    let count: Int
    var inPlay = false

    var body: some View {
        Label(inPlay ? TimelineText.droppedInPlay(count) : TimelineText.dropped(count), systemImage: "tray.full")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, TimelineStyle.gutter)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TimelineSectionView: View {
    let section: TimelineSection
    let isNewest: Bool
    let session: AdSession
    let model: TimelineViewModel

    var body: some View {
        let isOpen = section.play == nil || model.isOpen(play: section.id, isNewest: isNewest)
        Section {
            if isOpen {
                Color.clear.frame(height: 8)
                if let dropped = section.play?.droppedRows, dropped > 0 { TimelineDroppedNotice(count: dropped, inPlay: true) }
                ForEach(section.rows) { entry in
                    TimelineRowView(entry: entry, podSize: section.podSize, session: session, isOpen: model.isOpen(row: entry.id)) {
                        model.toggle(row: entry.id)
                    }
                }
                if !section.expected.isEmpty { TimelineExpectedView(playID: section.id, list: section.expected, model: model) }
            }
        } header: {
            if let play = section.play {
                TimelinePlayHeader(play: play, summary: section.summary, tally: RequestTally(session.current(section.requests)),
                                   isFirst: section.id == session.timeline.plays.first?.id, isOpen: isOpen,
                                   toggle: { model.toggle(play: play.id, isNewest: isNewest) }, copy: copy)
            }
        }
    }

    private func copy() {
        Pasteboard.copy(TimelineText.section(section, current: session.current) + "\n")
    }
}

/// Which play, on what, in which mode, and how far it got.
struct TimelinePlayHeader: View {
    let play: TimelinePlay
    let summary: ExpectedEvents.Summary
    /// How its requests went.
    let tally: RequestTally
    var isFirst = false
    let isOpen: Bool
    let toggle: () -> Void
    let copy: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    DisclosureMark(isOpen: isOpen)
                    Text(play.title).font(.callout.weight(.semibold)).foregroundStyle(.primary)
                    TimelinePlayMark(play: play)
                    Spacer(minLength: 4)
                    Text(play.startedAt, format: .dateTime.hour().minute().second())
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                subtitle
                if summary.expected > 0 { TimelineProgressView(summary: summary, hasEnded: play.endedAfter != nil) }
            }
            .padding(.horizontal, TimelineStyle.gutter)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.bar)
        .overlay(alignment: .top) { if !isFirst { Divider() } }
        .overlay(alignment: .bottom) { Divider() }
        .help(play.startedAt.formatted(date: .abbreviated, time: .standard))
        .contextMenu { Button("Copy This Play", action: copy) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint(isOpen ? "Closes the play" : "Opens the play")
        .accessibilityAddTraits([.isButton, .isHeader])
        .accessibilityAction(.default, toggle)
    }

    private var spoken: String {
        [play.title, play.subtitle, summary.expected > 0 ? TimelineText.summary(summary, hasEnded: play.endedAfter != nil) : nil,
         tally.total > 0 ? "requests: " + tally.text : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private var subtitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(play.subtitle).lineLimit(2).multilineTextAlignment(.leading)
            if tally.total > 0 {
                Label("Requests: " + tally.text, systemImage: TimelineStyle.symbol(for: tally.worst ?? .recorded))
                    .labelStyle(TightLabelStyle())
                    .foregroundStyle(TimelineStyle.color(for: tally.worst ?? .recorded))
                    .lineLimit(1)
            }
        }
        .font(.caption)
        .foregroundStyle(play.mode == .real ? AnyShapeStyle(TimelineStyle.failure) : AnyShapeStyle(.secondary))
        .padding(.leading, 16)
    }
}

/// Where the play is, or how long it lasted.
private struct TimelinePlayMark: View {
    let play: TimelinePlay

    var body: some View {
        if let (text, color) = mark {
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(color.opacity(0.12), in: Capsule())
        }
    }

    private var mark: (String, Color)? {
        if case .notRendered = play.progress.stage { return ("Not rendered", TimelineStyle.failure) }
        if let ended = play.endedAfter { return ("Ended after " + ExpectedEventText.seconds((ended * 10).rounded() / 10), .secondary) }
        switch play.progress.stage {
        case .preparing: return ("Preparing", .secondary)
        case .onDevice: return ("On the device", Theme.accent)
        case .waiting: return ("Waiting", TimelineStyle.warning)
        case .notRendered, .lost: return nil
        }
    }
}

/// Fired, expected, not yet: a bar and its numbers.
struct TimelineProgressView: View {
    let summary: ExpectedEvents.Summary
    /// What is left will not come.
    let hasEnded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressTrack(fraction: summary.expected > 0 ? Double(summary.fired) / Double(summary.expected) : 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { numbers }
                VStack(alignment: .leading, spacing: 2) { numbers }
            }
            .font(.caption)
            .monospacedDigit()
        }
        .padding(.leading, 16)
    }

    @ViewBuilder private var numbers: some View {
        number("checkmark.circle.fill", "\(summary.fired) fired", TimelineStyle.success)
        number("list.bullet", "\(summary.expected) expected", .secondary)
        if summary.notYet > 0 { number("circle", "\(summary.notYet) not yet", .secondary) }
        if summary.blocked > 0 { number("pause.circle", "\(summary.blocked) " + (hasEnded ? "not reached" : "held back"), hasEnded ? .secondary : TimelineStyle.warning) }
    }

    private func number(_ symbol: String, _ text: String, _ color: Color) -> some View {
        Label(text, systemImage: symbol).labelStyle(TightLabelStyle()).foregroundStyle(color).lineLimit(1).fixedSize()
    }
}

private struct ProgressTrack: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                Capsule().fill(TimelineStyle.success).frame(width: proxy.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}
