import RTBKit
import SwiftUI

/// What the ad on the device is, in one screenful: title, how one can tell, what happens, when money changes hands, words.
struct AdExplanationView: View {
    static let width: CGFloat = 430
    static let maxHeight: CGFloat = 580

    let explanation: AdExplanation
    @Binding var isPinned: Bool
    var onClose: () -> Void = {}

    @State private var contentHeight: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                sections
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(width: Self.width, alignment: .leading)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ContentHeight.self, value: proxy.size.height)
                    })
            }
            .frame(height: min(contentHeight, Self.maxHeight))
        }
        .frame(width: Self.width)
        .onPreferenceChange(ContentHeight.self) { height in
            Task { @MainActor in contentHeight = height }
        }
    }

    private struct ContentHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: explanation.kind.symbol)
                .font(.title2)
                .foregroundStyle(explanation.kind.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(explanation.title).font(.headline)
                ProseText(explanation.summary).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle(isOn: $isPinned) { Image(systemName: isPinned ? "pin.fill" : "pin") }
                .toggleStyle(.button)
                .buttonStyle(.borderless)
                .help(isPinned ? "Unpin: a click elsewhere closes it" : "Keep it open (drag it off to move it)")
                .accessibilityLabel("Keep open")
            if isPinned {
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Close")
                    .accessibilityLabel("Close")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(explanation.missing.enumerated()), id: \.offset) { _, text in
                Label { ProseText(text) } icon: { Image(systemName: "arrow.right.circle").foregroundStyle(Theme.accent) }
            }
            if !explanation.evidence.isEmpty || !explanation.assumptions.isEmpty {
                ExplanationSection(.evidence) { EvidenceList(explanation: explanation) }
            }
            if !explanation.steps.isEmpty {
                ExplanationSection(.steps, title: "What happens on the \(explanation.deviceNoun)") { StepList(steps: explanation.steps) }
            }
            if !explanation.money.isEmpty {
                ExplanationSection(.money) { MoneyList(explanation: explanation) }
            }
            if !explanation.terms.isEmpty {
                ExplanationSection(.terms) { TermList(terms: explanation.terms) }
            }
        }
    }
}

/// The sections, and whether one is open until the user says otherwise (remembered).
enum AdExplanationSection: String, CaseIterable {
    case evidence, steps, money, terms

    var title: String {
        switch self {
        case .evidence: "How you can tell"
        case .steps: "What happens on the phone"
        case .money: "When money changes hands"
        case .terms: "Words to know"
        }
    }

    var storageKey: String { "adExplanation.section." + rawValue }

    /// The last two wait below: the first two make the screenful.
    var startsOpen: Bool { self == .evidence || self == .steps }
}

private struct ExplanationSection<Content: View>: View {
    private let title: String
    private let content: Content
    @AppStorage private var isOpen: Bool

    init(_ section: AdExplanationSection, title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title ?? section.title
        self.content = content()
        _isOpen = AppStorage(wrappedValue: section.startsOpen, section.storageKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 12)
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            if isOpen { content.padding(.leading, 18) }
        }
    }
}

// MARK: - Sections

private struct EvidenceList: View {
    let explanation: AdExplanation

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(explanation.evidence.enumerated()), id: \.offset) { _, evidence in
                EvidenceRow(evidence: evidence)
            }
            if !explanation.assumptions.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Assumed, so it can be wrong").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    ForEach(Array(explanation.assumptions.enumerated()), id: \.offset) { _, text in
                        Label { ProseText(text) } icon: { Image(systemName: "questionmark.circle").foregroundStyle(.orange) }
                    }
                }
            }
        }
    }
}

private struct EvidenceRow: View {
    let evidence: AdEvidence

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(evidence.code)
                    .font(Theme.monospacedSmall)
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                Text(evidence.origin.rawValue).font(.caption2).foregroundStyle(.secondary).fixedSize()
            }
            ProseText(evidence.meaning)
        }
        .contextMenu {
            Button("Copy") { Pasteboard.copy(evidence.code) }
        }
    }
}

private struct StepList: View {
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1)").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.accent).frame(width: 12)
                    ProseText(step)
                }
            }
        }
    }
}

private struct MoneyList: View {
    let explanation: AdExplanation

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(explanation.money.enumerated()), id: \.offset) { _, moment in
                VStack(alignment: .leading, spacing: 1) {
                    Text(moment.moment).font(.callout.weight(.medium))
                    ProseText(moment.effect).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(explanation.warnings.enumerated()), id: \.offset) { _, text in
                Label { ProseText(text) } icon: { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
            }
        }
    }
}

private struct TermList: View {
    let terms: [AdTerm]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(terms, id: \.self) { term in
                VStack(alignment: .leading, spacing: 1) {
                    ProseText(term.name).fontWeight(.medium)
                    ProseText(term.text).foregroundStyle(.secondary)
                    if let reference = term.reference { ProseText(reference, font: .caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

/// Prose whose `` `code` `` is set in the code font; as tall as it needs.
struct ProseText: View {
    private let text: String
    private let font: Font

    init(_ text: String, font: Font = .callout) {
        self.text = text
        self.font = font
    }

    var body: some View {
        Text(Self.attributed(text))
            .font(font)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Every second part between back quotes is code.
    nonisolated static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString()
        for (index, part) in text.split(separator: "`", omittingEmptySubsequences: false).enumerated() {
            var run = AttributedString(String(part))
            if !index.isMultiple(of: 2) { run.inlinePresentationIntent = .code }
            result.append(run)
        }
        return result
    }
}

extension AdExplanation.Kind {
    var symbol: String {
        switch self {
        case .nothing: "questionmark.square.dashed"
        case .preparing: "hourglass"
        case .banner: "rectangle.bottomhalf.inset.filled"
        case .richMedia: "wand.and.stars"
        case .image: "photo"
        case .native: "rectangle.grid.1x2"
        case .video: "play.rectangle"
        case .pod: "rectangle.stack"
        case .audio: "waveform"
        case .interstitial: "rectangle.inset.filled"
        case .rewarded: "gift"
        case .tv: "play.tv"
        case .noBid: "nosign"
        case .lost: "flag.slash"
        case .waitsForWinNotice: "lock.shield"
        case .notShown: "exclamationmark.triangle"
        }
    }

    var tint: Color {
        switch self {
        case .nothing, .preparing, .noBid: .secondary
        case .lost, .waitsForWinNotice: .orange
        case .notShown: .red
        case .banner, .richMedia, .image, .native, .video, .pod, .audio, .interstitial, .rewarded, .tv: Theme.accent
        }
    }
}
