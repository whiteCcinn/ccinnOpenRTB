import CcinnOpenRTBKit
import SwiftUI

/// An answer, drawn from its Markdown. It loads nothing and runs nothing: text, links (which ask before they open) and code.
struct AssistantMarkdownView: View {
    let text: String

    var body: some View {
        let blocks = AssistantMarkdown.blocks(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                AssistantBlockView(block: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AssistantBlockView: View {
    let block: AssistantMarkdown.Block

    var body: some View {
        switch block {
        case let .heading(level, text):
            Text(AssistantMarkdown.inline(text))
                .font(level <= 2 ? .headline : .callout.weight(.semibold))
                .textSelection(.enabled)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
        case let .paragraph(text):
            paragraph(text)
        case let .item(indent, marker, text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 14, alignment: .trailing)
                paragraph(text)
            }
            .padding(.leading, CGFloat(indent) * 14)
        case let .quote(text):
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(.tertiary).frame(width: 2)
                paragraph(text).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case let .code(language, text):
            AssistantCodeBlock(language: language, text: text)
        case let .table(header, rows):
            AssistantTable(header: header, rows: rows)
        case .rule:
            Divider()
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(AssistantMarkdown.inline(text))
            .font(.callout)
            .lineSpacing(2)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AssistantCodeBlock: View {
    let language: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "Text" : language).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button { Pasteboard.copy(text) } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Copy")
                .accessibilityLabel("Copy the code")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            Divider()
            ScrollView(.horizontal) {
                Text(text).font(Theme.monospacedSmall).textSelection(.enabled).fixedSize().padding(8)
            }
        }
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// A table as wide as it needs, scrolled sideways in a narrow panel.
private struct AssistantTable: View {
    /// Two columns fit the panel as it opens.
    private static let cellWidth: CGFloat = 190

    let header: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 5) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                        self.cell(cell).fontWeight(.semibold)
                    }
                }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in self.cell(cell) }
                    }
                }
            }
            .padding(8)
        }
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func cell(_ text: String) -> some View {
        AtMostWide(width: Self.cellWidth) {
            Text(AssistantMarkdown.inline(text))
                .font(.caption)
                .textSelection(.enabled)
        }
    }
}

/// Its content on one line where that is at most `width` wide, else wrapped in `width`: as tall as it then is, also in a
/// scroll view, which asks for no particular size.
struct AtMostWide: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let wanted = min(content.sizeThatFits(.unspecified).width, width)
        return content.sizeThatFits(ProposedViewSize(width: wanted, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
