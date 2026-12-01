import RTBKit
import SwiftUI

extension AdSession {
    /// The selected bid against the pasted request; `nil` without one, or without a bid.
    var bidVerdict: BidVerdict? {
        guard let candidate = selectedCandidate else { return nil }
        let isRendered = prepared?.candidate.id == candidate.id && prepared?.vast != nil
        return BidVerdict(candidate: candidate, issues: issues, parsed: parsed, rendered: slotCandidate, isVASTChecked: isRendered)
    }

    /// The issues list has something to say: an issue, or that the request rules nothing out.
    var showsIssues: Bool {
        !issues.isEmpty || (parsed.request != nil && selectedCandidate != nil)
    }
}

/// "Would an exchange keep this bid?" at the top of the issues list: the answer, the reasons in a line or two (their issues
/// are below it), and the whole to copy.
struct BidVerdictRow: View {
    let verdict: BidVerdict

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 14)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    heading
                    Spacer(minLength: 8)
                    copyButton
                }
                if !verdict.reasons.isEmpty {
                    Text(Self.summary(of: verdict.reasons)).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if !verdict.notes.isEmpty {
                    Text("Worth a look: " + Self.summary(of: verdict.notes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if verdict.awaitsVAST {
                    Text("The VAST’s version, duration and media are checked when the ad is rendered.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .padding(.vertical, 4)
        .help("Compared with the pasted bid request only; an exchange has rules of its own")
        .accessibilityElement(children: .contain)
    }

    /// No green before everything is checked.
    private var symbol: String {
        if !verdict.reasons.isEmpty { return "xmark.octagon.fill" }
        return verdict.awaitsVAST ? "questionmark.circle.fill" : "checkmark.circle.fill"
    }

    private var color: Color {
        if !verdict.reasons.isEmpty { return .red }
        return verdict.awaitsVAST ? .secondary : .green
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(BidVerdict.question).font(.caption).foregroundStyle(.secondary)
            Text(verdict.answer).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var copyButton: some View {
        Button {
            Pasteboard.copy(verdict.text)
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .help("Copy the answer with its reasons")
        .accessibilityLabel("Copy the answer with its reasons")
    }

    /// More than this are in the list below.
    private static let shownReasons = 6

    /// "Blocked category (loss 209) · Below the floor (loss 100)", each title once.
    static func summary(of reasons: [BidVerdict.Reason]) -> String {
        var seen: Set<String> = []
        let distinct = reasons.filter { seen.insert($0.title).inserted }
        let shown = distinct.prefix(shownReasons).map { reason in
            reason.title + (reason.lossReason.map { " (loss \($0))" } ?? "")
        }
        let rest = distinct.count - shown.count
        return shown.joined(separator: " · ") + (rest > 0 ? " · \(rest) more" : "")
    }
}
