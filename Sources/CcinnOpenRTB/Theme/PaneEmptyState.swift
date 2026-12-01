import SwiftUI

/// Something to know about a pane before there is anything in it.
struct PaneFact: Identifiable, Equatable, Sendable {
    var symbol: String
    var title: String
    var text: String

    var id: String { title }
}

/// A pane with nothing in it yet, pinned to its top: what appears here, what decides it, and what to do next.
struct PaneEmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let text: String
    var facts: [PaneFact] = []
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if !facts.isEmpty { factList }
                actions()
            }
            .padding(16)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var factList: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(facts) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: fact.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    (Text(fact.title).fontWeight(.semibold) + Text("  ") + Text(fact.text).foregroundStyle(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.caption)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous))
    }
}

extension PaneEmptyState where Actions == EmptyView {
    init(symbol: String, title: String, text: String, facts: [PaneFact] = []) {
        self.init(symbol: symbol, title: title, text: text, facts: facts, actions: { EmptyView() })
    }
}
