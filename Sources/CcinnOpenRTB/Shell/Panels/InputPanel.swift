import RTBKit
import SwiftUI

/// The right half of the main window: the Client (send a bid request), Sync (cookie mapping), Prebid (a Prebid.js
/// auction), the response and request editors, the Inspector, the Macros and the event log, with the bid picker and the
/// status line.
struct InputPanel: View {
    enum Tab: String, CaseIterable, Identifiable {
        case client = "Client"
        case sync = "Sync"
        case prebid = "Prebid"
        case response = "Response"
        case request = "Request"
        case inspector = "Inspector"
        case macros = "Macros"
        case log = "Log"

        var id: String { rawValue }
    }

    @Bindable var session: AdSession
    let client: ClientModel
    let sync: SyncModel
    let prebid: PrebidModel
    @SceneStorage("inputPanel.tab") private var storedTab: Tab = .response
    /// The tab shown (the stored one is written to: outside a scene it keeps nothing).
    @State private var tab: Tab = .response
    @State private var workspace: InputWorkspace

    init(session: AdSession, client: ClientModel, sync: SyncModel, prebid: PrebidModel, workspace: InputWorkspace = InputWorkspace()) {
        self.session = session
        self.client = client
        self.sync = sync
        self.prebid = prebid
        _workspace = State(initialValue: workspace)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // Segments while they fit; a menu in a narrow panel.
                ViewThatFits(in: .horizontal) {
                    tabPicker.pickerStyle(.segmented).fixedSize()
                    tabPicker.pickerStyle(.menu).fixedSize()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
            BidListBar(session: session)
            Divider()
            Group {
                switch tab {
                case .client: ClientPane(client: client, session: session)
                case .sync: SyncPane(sync: sync)
                case .prebid: PrebidPane(prebid: prebid, openSyncTab: { tab = .sync })
                case .response: ResponsePane(session: session, workspace: workspace)
                case .request: RequestPane(session: session, workspace: workspace)
                case .inspector: InspectorPane(session: session, workspace: workspace)
                case .macros: MacrosPane(session: session)
                case .log: LogPane(session: session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            StatusLine(session: session)
        }
        .focusedSceneValue(\.inputWorkspace, workspace)
        // A file opened before the panel appeared counts for more than the tab shown last time.
        .onAppear { if workspace.reveal == nil { tab = storedTab } }
        .onChange(of: tab) { _, tab in storedTab = tab }
        .onChange(of: workspace.reveal, initial: true) { _, reveal in
            if let reveal { tab = reveal.side == .request ? .request : .response }
        }
    }

    private var tabPicker: some View {
        Picker("Panel", selection: $tab) {
            ForEach(Tab.allCases) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .labelsHidden()
    }
}

// MARK: - Status line

private struct StatusLine: View {
    let session: AdSession

    var body: some View {
        let issues = session.issues
        let severity = InputSummary.worstSeverity(issues)
        HStack(spacing: 6) {
            Circle()
                .fill(color(for: severity))
                .frame(width: 7, height: 7)
            Text(InputSummary.status(of: session.parsed, issues: issues, isParsing: session.isParsing))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(InspectorTree.byteCount(session.responseText))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }

    private func color(for severity: ValidationIssue.Severity?) -> Color {
        switch severity {
        case .error?: .red
        case .warning?: .orange
        case .info?: .blue
        case nil: session.parsed.candidates.isEmpty ? .secondary : .green
        }
    }
}
