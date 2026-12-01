import RTBKit
import SwiftUI

/// What the user may choose about the input, above its issues: read what was found inside it, read a bid's markup as what
/// it plainly is. Nothing here happens by itself, and what was chosen stays shown with the way back.
struct InputNotices: View {
    let session: AdSession
    let workspace: InputWorkspace

    var body: some View {
        VStack(spacing: 0) {
            if let message = workspace.message(in: session) {
                NoticeRow(symbol: message.isProblem ? "exclamationmark.triangle.fill" : "doc.text", tint: message.isProblem ? .orange : .secondary,
                          text: message.text) {
                    Button("Dismiss") { workspace.dismissMessage() }
                }
            }
            if let recovery = session.inputChoices.recovery {
                RecoveredNotice(session: session, workspace: workspace, recovery: recovery)
            } else if !session.parsed.recoveries.isEmpty {
                RecoveryOffers(session: session, workspace: workspace)
            }
            if let candidate = original { MarkupMismatchNotice(session: session, candidate: candidate) }
        }
    }

    /// The selected bid as the response has it.
    private var original: AdCandidate? {
        session.parsed.candidates.first { $0.id == session.selectedCandidateID && $0.apparentMarkup != nil }
    }

    /// Whether there is anything to show.
    static func hasContent(_ session: AdSession, _ workspace: InputWorkspace) -> Bool {
        workspace.message(in: session) != nil || session.inputChoices.recovery != nil || !session.parsed.recoveries.isEmpty
            || session.parsed.candidates.contains { $0.id == session.selectedCandidateID && $0.apparentMarkup != nil }
    }
}

/// A symbol, what it is about, and what can be done.
private struct NoticeRow<Actions: View>: View {
    let symbol: String
    let tint: Color
    let text: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint).frame(width: 14)
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) { actions() }
                .controlSize(.small)
                .padding(.leading, 22)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
        .layoutPriority(1)
        .accessibilityElement(children: .contain)
    }
}

/// "A bid response is in it": the choices, in the order found.
private struct RecoveryOffers: View {
    let session: AdSession
    let workspace: InputWorkspace
    private static let shownCount = 3

    var body: some View {
        let offers = session.parsed.recoveries
        NoticeRow(symbol: "doc.text.magnifyingglass", tint: .accentColor, text: RecoveryWords.lead(offers)) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(offers.prefix(Self.shownCount).enumerated()), id: \.element.id) { index, offer in
                    HStack(spacing: 8) {
                        RecoveryButton(session: session, offer: offer, isProminent: offers.count == 1)
                        if !offer.place.isEmpty {
                            Button("Show") { workspace.show(offer.position, in: session) }
                                .help("Puts the caret where it starts")
                        }
                        if index == Self.shownCount - 1, offers.count > Self.shownCount {
                            RecoveryMenu(title: "\(offers.count - Self.shownCount) More", session: session, offers: Array(offers.dropFirst(Self.shownCount)))
                        }
                    }
                }
            }
        }
    }
}

/// What the offers are introduced with (pure).
enum RecoveryWords {
    static func lead(_ offers: [InputRecovery]) -> String {
        guard let first = offers.first else { return "" }
        if first.place.isEmpty {
            switch first.content {
            case .bidRequest: return "This is a bid request. The Response field takes the response to it."
            case .bid: return "This is a bid on its own, without the response around it."
            case .seatBid: return "This is one member of seatbid, without the response around it."
            case .bidResponse, .vast, .native, .html: break
            }
        }
        let kinds = Set(offers.map(\.content))
        if kinds.count > 1 { return "\(offers.count) things were found in this input. Each can be used on its own; none is chosen for you." }
        return offers.count == 1 ? "This is not a bid response itself, but \(first.phrase) is in it."
            : "\(offers.count) \(first.pluralNoun) were found in this input. Each can be read on its own; none is chosen for you."
    }
}

private struct RecoveryButton: View {
    let session: AdSession
    let offer: InputRecovery
    let isProminent: Bool

    var body: some View {
        if isProminent {
            button.buttonStyle(.borderedProminent)
        } else {
            button
        }
    }

    private var button: some View {
        Button(title) { session.choose(offer) }
            .lineLimit(1)
            .help(offer.content == .bidRequest ? "Puts it into the Request field" : "Reads it instead of the whole input; the issues say so. Nothing is rendered yet.")
    }

    private var title: String {
        guard offer.content == .bidRequest, !session.requestText.isEmpty else { return offer.actionTitle }
        return offer.actionTitle + " (Replaces It)"
    }
}

private struct RecoveryMenu: View {
    let title: String
    let session: AdSession
    let offers: [InputRecovery]

    var body: some View {
        Menu(title) {
            ForEach(offers) { offer in
                Button(offer.actionTitle) { session.choose(offer) }
            }
        }
        .fixedSize()
    }
}

/// What was chosen, and the ways on: back to the whole input, another find, or only this in the editor.
private struct RecoveredNotice: View {
    let session: AdSession
    let workspace: InputWorkspace
    let recovery: InputRecovery

    var body: some View {
        NoticeRow(symbol: "scope", tint: .accentColor, text: text) {
            Button("Read the Whole Input") { session.use(nil) }
            Button("Keep Only This") { if let found = recovery.text(in: session.responseText) { session.responseText = found } }
                .help("Replaces the editor's text with what is read, to edit or format it (⌘Z brings the rest back)")
            Button("Show") { workspace.show(recovery.position, in: session) }
            let others = session.inputChoices.offers.filter { $0 != recovery }
            if !others.isEmpty { RecoveryMenu(title: "Others", session: session, offers: others) }
        }
    }

    private var text: String {
        recovery.place.isEmpty ? "Reading this \(recovery.noun) as the only one of a response."
            : "Reading the \(recovery.noun) found at \(recovery.place); the rest of the input is ignored."
    }
}

/// The markup is plainly one thing and the bid says another: rendered as the bid says, unless the user has it read as
/// what it is.
private struct MarkupMismatchNotice: View {
    let session: AdSession
    /// The bid as the response has it.
    let candidate: AdCandidate

    var body: some View {
        if let apparent = candidate.apparentMarkup {
            if let reading = session.inputChoices.readings[candidate.id] {
                NoticeRow(symbol: "arrow.triangle.branch", tint: .orange,
                          text: "Overridden: this bid is read as \(reading.title), although \(MarkupMismatch.says(candidate, kind: session.parsed.kind)).") {
                    Button("Render as the Bid Says") { session.render(as: nil) }
                }
            } else {
                NoticeRow(symbol: "exclamationmark.triangle.fill", tint: .orange,
                          text: "\(MarkupMismatch.sentence(candidate, kind: session.parsed.kind)), but the markup is plainly \(apparent.title). It is rendered as the bid says, which is what a device does.") {
                    Button("Render as \(apparent.title)") { session.render(as: apparent) }
                    .help("For this bid and this input only; the response stays wrong. Renders now: in Real mode its trackers are sent.")
                }
            }
        }
    }
}

/// The words for what a bid says it is (pure).
enum MarkupMismatch {
    /// "mtype 1 says it is a banner".
    static func says(_ candidate: AdCandidate, kind: InputKind) -> String {
        let format = switch candidate.format {
        case .banner: "a banner"
        case .video: "a video"
        case .audio: "an audio ad"
        case .native: "a native ad"
        }
        if let type = candidate.markupType { return "mtype \(type) says it is \(format)" }
        if case .bidResponse(.v3) = kind { return "its AdCOM media says it is \(format)" }
        return "its impression says it is \(format)"
    }

    /// The same to begin a sentence with; a member's name keeps its case.
    static func sentence(_ candidate: AdCandidate, kind: InputKind) -> String {
        let words = says(candidate, kind: kind)
        return candidate.markupType == nil ? words.prefix(1).uppercased() + words.dropFirst() : words
    }
}

extension AdSession {
    /// An offer was chosen: read it, or put the request where it belongs.
    func choose(_ offer: InputRecovery) {
        if offer.content == .bidRequest { moveToRequest(offer) } else { use(offer) }
    }
}
