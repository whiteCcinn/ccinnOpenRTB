import RTBKit
import SwiftUI

/// The issues of the input and the last render: a click shows the place in the editor, and with several bids they can be
/// narrowed to the selected one's.
struct IssuesList: View {
    let session: AdSession
    @Bindable var workspace: InputWorkspace

    var body: some View {
        let all = session.issues
        let shown = visible(all)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Issues").font(.caption.weight(.semibold))
                Text(shown.count == all.count ? "\(all.count)" : "\(shown.count) of \(all.count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if hasSeveralBids { scopePicker }
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(.bar)
            Divider()
            let verdict = session.bidVerdict
            List {
                if let verdict { BidVerdictRow(verdict: verdict) }
                ForEach(Array(shown.enumerated()), id: \.offset) { _, issue in
                    IssueRow(issue: issue) { workspace.show(issue, in: session) }
                }
            }
            .listStyle(.plain)
            .overlay {
                if shown.isEmpty, verdict == nil { Text("No issues about this bid").font(.callout).foregroundStyle(.secondary) }
            }
        }
    }

    private var hasSeveralBids: Bool { session.parsed.candidates.count > 1 }

    /// Never hides what may concern the selected bid: its own issues and the whole input's (`IssueScope`).
    private func visible(_ issues: [ValidationIssue]) -> [ValidationIssue] {
        guard hasSeveralBids, workspace.issueScope == .thisBid else { return issues }
        return IssueScope.issues(issues, about: session.selectedCandidateID, rendered: session.slotCandidate)
    }

    private var scopePicker: some View {
        Picker("Issues of", selection: $workspace.issueScope) {
            ForEach(InputWorkspace.IssueScopeChoice.allCases) { choice in
                Text(choice.rawValue).tag(choice)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help("The selected bid's issues and the whole response's, or every bid's")
    }
}

struct IssueRow: View {
    let issue: ValidationIssue
    /// Shows the place in the editor.
    let show: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: show) { content }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help("Show in the editor")
            .contextMenu {
                Button("Show in Editor", action: show)
                Divider()
                Button("Copy Path") { Pasteboard.copy(issue.path) }
                Button("Copy Code") { Pasteboard.copy(issue.code) }
                Button("Copy Message") { Pasteboard.copy(issue.message) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(issue.severity.rawValue): \(issue.message), \(place)")
            .accessibilityHint("Shows the place in the editor")
            .accessibilityAddTraits(.isButton)
    }

    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: Self.symbol(for: issue.severity))
                .foregroundStyle(Self.color(for: issue.severity))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(issue.code).font(Theme.monospacedSmall).foregroundStyle(.secondary)
                    Text(place).font(Theme.monospacedSmall).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.right.to.line")
                .font(.caption)
                .foregroundStyle(.secondary)
                .opacity(isHovered ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    /// "line 3, column 12 · /seatbid/0/bid/0".
    private var place: String {
        [issue.position?.description, issue.path.isEmpty ? nil : issue.path].compactMap { $0 }.joined(separator: " · ")
    }

    static func symbol(for severity: ValidationIssue.Severity) -> String {
        switch severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }

    static func color(for severity: ValidationIssue.Severity) -> Color {
        switch severity {
        case .error: .red
        case .warning: .orange
        case .info: .blue
        }
    }
}
