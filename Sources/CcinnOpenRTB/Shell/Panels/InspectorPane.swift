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
            Group {
                if search.trimmingCharacters(in: .whitespaces).isEmpty {
                    InspectorOutlineView(nodes: nodes, firings: session.inspectorFirings(of: candidate))
                } else {
                    InspectorSearchResults(nodes: nodes, search: search)
                }
            }
            .frame(minHeight: 160, maxHeight: .infinity)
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
                .frame(minHeight: 64, idealHeight: 180, maxHeight: session.issues.isEmpty ? 120 : 360, alignment: .top)
            }
        }
    }
}
