import SwiftUI

/// Settings ▸ Modes: what each mode loads and sends.
struct ModeSettingsView: View {
    var body: some View {
        Form {
            Section {
                Label {
                    Text("A new window starts in **Simulated**. A window remembers **Offline**. **Real** is never remembered: it asks every time, listing the tracker hosts of the selected bid, and lasts until you leave it or close the window.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "shield.lefthalf.filled").foregroundStyle(Theme.accent)
                }
                .font(.callout)
            }
            Section {
                ModeFactsTable()
            } header: {
                Text("What each mode loads and sends")
            } footer: {
                Text("The Network log shows each tracker and content request, sent or recorded. A pasted bid request’s device identifiers, location and consent strings stay on the Mac until Real mode: in Simulated, a VAST tag is asked with -1 in their place. A request you send from the Client goes as you typed it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}

struct ModeFactsTable: View {
    private static let columnWidth: CGFloat = 76

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 9) {
            GridRow {
                Color.clear.frame(height: 1).gridCellUnsizedAxes([.horizontal, .vertical])
                ForEach(SessionMode.allCases) { mode in
                    Text(mode.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(mode == .real ? Color.red : Color.secondary)
                        .frame(width: Self.columnWidth, alignment: .leading)
                }
            }
            ForEach(ModeFact.all) { fact in
                Divider().gridCellUnsizedAxes(.horizontal)
                ModeFactRow(fact: fact, columnWidth: Self.columnWidth)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ModeFactRow: View {
    let fact: ModeFact
    let columnWidth: CGFloat

    var body: some View {
        GridRow {
            VStack(alignment: .leading, spacing: 1) {
                Text(fact.title).font(.callout)
                Text(fact.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(SessionMode.allCases) { mode in
                ModeFactCell(outcome: fact.outcome(in: mode), mode: mode)
                    .frame(width: columnWidth, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fact.title + ". " + SessionMode.allCases.map { "\($0.title): \(fact.outcome(in: $0).rawValue)" }.joined(separator: ". "))
    }
}

private struct ModeFactCell: View {
    let outcome: ModeFact.Outcome
    let mode: SessionMode

    var body: some View {
        Text(outcome.rawValue)
            .font(.caption.weight(outcome.leavesTheMac ? .semibold : .regular))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
    }

    private var color: Color {
        guard outcome.leavesTheMac else { return .secondary }
        return mode == .real ? .red : Theme.accent
    }
}
