import SwiftUI

/// What a search finds in the Inspector's outline (pure): the rows whose title or value holds every word, with where they
/// are.
enum InspectorSearch {
    struct Match: Identifiable, Hashable, Sendable {
        /// Without its children: a result is one row.
        var node: InspectorNode
        /// "Bid 0.0 › ext".
        var parents: String

        var id: String { node.id }
    }

    /// More results than anyone reads.
    static let maximumMatches = 200

    static func matches(_ query: String, in nodes: [InspectorNode]) -> [Match] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var matches: [Match] = []
        collect(words, in: nodes, parents: "", into: &matches)
        return matches
    }

    private static func collect(_ words: [String], in nodes: [InspectorNode], parents: String, into matches: inout [Match]) {
        for node in nodes {
            guard matches.count < maximumMatches else { return }
            let isMatch = words.allSatisfy { word in
                node.title.localizedCaseInsensitiveContains(word) || node.detail?.localizedCaseInsensitiveContains(word) == true
            }
            if isMatch {
                var row = node
                row.children = nil
                matches.append(Match(node: row, parents: parents))
            }
            if let children = node.children {
                collect(words, in: children, parents: parents.isEmpty ? node.title : parents + " › " + node.title, into: &matches)
            }
        }
    }
}

/// The outline, or what the search finds in it.
struct InspectorOutline: View {
    let nodes: [InspectorNode]
    let search: String

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        if query.isEmpty {
            List(nodes, children: \.children) { InspectorRow(node: $0) }
                .listStyle(.inset(alternatesRowBackgrounds: true))
        } else {
            results(of: query)
        }
    }

    private func results(of query: String) -> some View {
        let found = InspectorSearch.matches(query, in: nodes)
        return List(found) { InspectorRow(node: $0.node, parents: $0.parents) }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .overlay { if found.isEmpty { ContentUnavailableView.search(text: query) } }
    }
}

/// The Inspector's search: plain, so it is no window-wide search field.
struct InspectorSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search the outline", text: $text)
                .textFieldStyle(.plain)
                .accessibilityLabel("Search the outline")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear the search")
            }
        }
        .font(.callout)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
        .frame(minWidth: 80, idealWidth: 180, maxWidth: 220)
    }
}
