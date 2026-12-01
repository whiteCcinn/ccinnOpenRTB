import RTBKit
import SwiftUI

/// Which bid of the response the simulator renders: one line for the selected bid, and the list of all of them when there
/// are several.
struct BidListBar: View {
    @Bindable var session: AdSession
    @SceneStorage("bidList.collapsed") private var isCollapsed = false

    var body: some View {
        let model = BidListModel(session.parsed, issues: session.issues, rendered: session.slotCandidate, choices: session.inputChoices)
        VStack(spacing: 0) {
            BidListHeader(session: session, model: model, isCollapsed: $isCollapsed)
            if model.count > 1, !isCollapsed {
                Divider()
                BidList(model: model, selection: $session.selectedCandidateID)
                    .frame(height: model.listHeight)
            }
        }
    }
}

private struct BidListHeader: View {
    let session: AdSession
    let model: BidListModel
    @Binding var isCollapsed: Bool

    var body: some View {
        HStack(spacing: 8) {
            if model.count > 1 { disclosure } else { Image(systemName: "list.number").foregroundStyle(.secondary) }
            if model.count == 0 {
                Text(session.parsed.noBidReason.map { "No bid · nbr \($0) · \(NoBidReason.title(for: $0))" } ?? "No bids in the input")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else if model.count > 1, !isCollapsed {
                Text("\(model.count) bids · \(model.groups.count) impression\(model.groups.count == 1 ? "" : "s")").foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else if let row = model.row(session.selectedCandidateID) {
                BidRowView(row: row)
            }
            if model.count > 0, session.renderIsStale {
                Button("Render") { session.render() }
                    .help("The device shows another bid, or this one read differently: render this one")
                    .fixedSize()
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var disclosure: some View {
        Button {
            isCollapsed.toggle()
        } label: {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show all \(model.count) bids" : "Show only the selected bid")
        .accessibilityLabel(isCollapsed ? "Show all bids" : "Show only the selected bid")
    }
}

/// The bids under their impressions, in response order.
struct BidList: View {
    let model: BidListModel
    @Binding var selection: String?

    var body: some View {
        List(selection: kept) {
            ForEach(model.groups) { group in
                Section {
                    ForEach(group.rows) { row in
                        BidRowView(row: row)
                            .font(.callout)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 8))
                            .listRowSeparator(.hidden)
                            .tag(row.id)
                    }
                } header: {
                    Text(group.title)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(group.title)
                }
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, BidListModel.rowHeight)
        .accessibilityLabel("Bids")
    }

    /// A click beside the rows selects nothing else: there is always a bid to render.
    private var kept: Binding<String?> {
        Binding(get: { selection }, set: { if let chosen = $0 { selection = chosen } })
    }
}

/// One bid on one line: what tells bids apart first, what may be long last and truncated.
struct BidRowView: View {
    let row: BidListModel.Row

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(row.severity.map(IssueRow.color(for:)) ?? Color.secondary.opacity(0.25))
                .frame(width: 7, height: 7)
                .help(row.severity.map { "This bid has \($0.rawValue) issues" } ?? "No issues of its own")
            Text(row.price ?? "No price")
                .monospacedDigit()
                .foregroundStyle(row.price == nil ? .secondary : .primary)
                .fixedSize()
                .layoutPriority(3)
            Text(row.format)
                .fixedSize()
                .layoutPriority(2)
            if let reading = row.reading { ReadingBadge(reading: reading) }
            if let seat = row.seat {
                Text(seat)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                    .help("Seat \(seat)")
            }
            Text(rest)
                .font(Theme.monospacedSmall)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(rest)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }

    private var rest: String {
        row.bidID + (row.dealID.map { " · deal \($0)" } ?? "")
    }
}

/// Marks a bid that the user has read as something else than it says.
struct ReadingBadge: View {
    let reading: ApparentMarkup

    var body: some View {
        Text("as \(reading.title)")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(.orange)
            .background(.orange.opacity(0.15), in: Capsule())
            .fixedSize()
            .help("Overridden: its markup is read as \(reading.title), not as the bid says")
    }
}
