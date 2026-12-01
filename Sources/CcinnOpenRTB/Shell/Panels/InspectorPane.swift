import RTBKit
import SwiftUI

/// The Inspector: the selected bid as an outline (bid → markup → Native assets / VAST chain → creatives → trackers) with
/// its issues, or its markup formatted.
struct InspectorPane: View {
    enum Mode: String {
        case outline, markup
    }

    let session: AdSession
    let workspace: InputWorkspace
    @SceneStorage("inspector.mode") private var mode: Mode = .outline
    @State private var search = ""

    var body: some View {
        if let candidate = session.selectedCandidate {
            inspector(candidate, rendered: prepared(for: candidate))
        } else {
            noBid
        }
    }

    /// The last render, when it was of this bid.
    private func prepared(for candidate: AdCandidate) -> PreparedAd? {
        guard let prepared = session.prepared, prepared.candidate.id == candidate.id else { return nil }
        return prepared
    }

    private var noBid: some View {
        ContentUnavailableView {
            Label("No Bid Selected", systemImage: "doc.text.magnifyingglass")
        } description: {
            Text("Paste a response or pick a sample. The Inspector shows the selected bid's markup, Native assets, VAST chain and trackers.")
        }
    }

    private func inspector(_ candidate: AdCandidate, rendered: PreparedAd?) -> some View {
        VStack(spacing: 0) {
            modePicker
            Divider()
            switch mode {
            case .outline:
                outline(candidate: candidate, rendered: rendered)
            case .markup:
                InspectorMarkupView(candidate: candidate, rendered: rendered?.candidate.markup, deviceMarkup: rendered?.deviceMarkup)
            }
        }
    }

    private var modePicker: some View {
        HStack {
            Picker("Inspector", selection: $mode) {
                Text("Outline").tag(Mode.outline)
                Text("Markup").tag(Mode.markup)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("The bid as an outline, or its markup (VAST, Native JSON, HTML) formatted")
            Spacer(minLength: 8)
            if mode == .outline { InspectorSearchField(text: $search) }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func outline(candidate: AdCandidate, rendered: PreparedAd?) -> some View {
        let nodes = InspectorTree.build(candidate: rendered?.candidate ?? candidate, native: rendered?.native ?? session.inspectedNative,
                                        vastDocument: session.inspectedVAST, resolved: rendered?.vast, request: session.parsed.request)
        return VSplitView {
            rows(nodes).frame(minHeight: 160, maxHeight: .infinity)
            let contentHosts = session.contactedContentHosts
            if !contentHosts.isEmpty {
                ScrollView {
                    ContentHostsSection(hosts: contentHosts).padding(10)
                }
                .frame(minHeight: 60, idealHeight: 110, maxHeight: 220)
            }
            if session.showsIssues || InputNotices.hasContent(session, workspace) {
                VStack(spacing: 0) {
                    InputNotices(session: session, workspace: workspace)
                    if session.showsIssues { IssuesList(session: session, workspace: workspace) }
                }
                .frame(minHeight: 64, idealHeight: 180, maxHeight: session.showsIssues ? 360 : 120, alignment: .top)
            }
        }
    }
}

extension InspectorPane {
    /// The outline, or what the search finds in it.
    @ViewBuilder
    private func rows(_ nodes: [InspectorNode]) -> some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        if query.isEmpty {
            List(nodes, children: \.children) { InspectorRow(node: $0) }
                .listStyle(.inset(alternatesRowBackgrounds: true))
        } else {
            let found = InspectorSearch.matches(query, in: nodes)
            List(found) { InspectorRow(node: $0.node, parents: $0.parents) }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .overlay { if found.isEmpty { ContentUnavailableView.search(text: query) } }
        }
    }
}

private struct InspectorRow: View {
    let node: InspectorNode
    /// "Bid 0.0 › ext", of a search result.
    var parents = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: node.symbol)
                .font(.caption)
                .foregroundStyle(Theme.accent)
                .frame(width: 16)
            if !parents.isEmpty { Text(parents).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head) }
            Text(node.title).fontWeight(node.children == nil ? .regular : .medium).lineLimit(1)
            if let detail = node.detail, !detail.isEmpty {
                Text(detail)
                    .font(Theme.monospacedSmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .help(node.detail ?? node.title)
        .contextMenu {
            if let detail = node.detail { Button("Copy Value") { Pasteboard.copy(detail) } }
            Button("Copy Title") { Pasteboard.copy(node.title) }
        }
    }
}
