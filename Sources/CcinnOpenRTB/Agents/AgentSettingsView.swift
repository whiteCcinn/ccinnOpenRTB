import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// Settings ▸ Coding agents: whether local coding agents may connect, what they may do, who is connected, how to add the app
/// to one.
struct AgentSettingsView: View {
    @AppStorage(AgentSettings.connectsKey) private var connects = false
    @AppStorage(AgentSettings.rendersKey) private var renders = false
    @Bindable var bridge: AgentBridge = .shared
    var setup = AgentSetup()

    var body: some View {
        Form {
            AgentConsentSection(connects: $connects, renders: $renders)
            if connects {
                AgentClientsSection(bridge: bridge)
                AgentIdentifiersSection(bridge: bridge)
            }
            AgentSetupSection(setup: setup)
            AgentLimitsSection()
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
        .frame(idealHeight: 640, maxHeight: 900)
        .onChange(of: connects) { bridge.settingsChanged() }
        .onChange(of: renders) { bridge.settingsChanged() }
    }
}

private struct AgentConsentSection: View {
    @Binding var connects: Bool
    @Binding var renders: Bool

    var body: some View {
        Section {
            Toggle(isOn: $connects) {
                AgentSettingLabel(title: "Let local coding agents connect",
                                  text: "Claude Code, Codex and other agents on this Mac read this app’s sessions over MCP: the timeline, the trackers, the markup. Only programs of your own account can connect, through a socket only you can open. What an agent reads goes where that agent sends it, usually to its model’s provider.")
            }
            Toggle(isOn: $renders) {
                AgentSettingLabel(title: "Also render what they send",
                                  text: "In windows of their own, or ones you allow with the agents button in the toolbar; in Simulated or Offline mode only. In Simulated mode the ad’s content loads from its URLs.")
            }
            .disabled(!connects)
        }
    }
}

private struct AgentSettingLabel: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct AgentClientsSection: View {
    let bridge: AgentBridge

    var body: some View {
        Section("Connected agents") {
            if let problem = bridge.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if bridge.clients.isEmpty {
                Text("None. Add the app to your agent as below, and start it.").foregroundStyle(.secondary)
            }
            ForEach(bridge.clients) { client in
                AgentClientRow(client: client) { bridge.disconnect(client) }
            }
        }
    }
}

struct AgentClientRow: View {
    let client: AgentBridge.Client
    let onDisconnect: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text([client.label.name, client.label.version].filter { !$0.isEmpty }.joined(separator: " ")).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Disconnect", action: onDisconnect)
        }
        .help("The name is the agent’s own word." + (client.processID.map { " Its process: \($0)." } ?? ""))
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        var parts = ["since " + client.since.formatted(date: .omitted, time: .shortened)]
        if let tool = client.lastTool { parts.append("last: \(tool)" + (client.lastUsed.map { " at " + $0.formatted(date: .omitted, time: .standard) } ?? "")) }
        return parts.joined(separator: " · ")
    }
}

private struct AgentIdentifiersSection: View {
    @Bindable var bridge: AgentBridge

    var body: some View {
        Section {
            Toggle(isOn: $bridge.includesIdentifiers) {
                AgentSettingLabel(title: "Include the request’s identifiers until I quit",
                                  text: "Off: the pasted request’s device and user ids, address, location and consent strings are replaced by [redacted:name] in everything agents read.")
            }
        }
    }
}

private struct AgentSetupSection: View {
    let setup: AgentSetup

    var body: some View {
        Section("Add this app to your agent") {
            if setup.isTemporary {
                Label("The app runs from a temporary place. Move it to Applications and open it there first: this path will not last.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AgentSnippet(title: "Claude Code, in the project’s folder", text: setup.claudeCommand)
            AgentSnippet(title: "Codex", text: setup.codexCommand)
            AgentSnippet(title: "Or a project’s .mcp.json", text: setup.projectFile)
        }
    }
}

/// Text to copy: shown as it is, never run.
struct AgentSnippet: View {
    let title: String
    let text: String
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(isCopied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    isCopied = true
                }
                .controlSize(.small)
            }
            Text(text)
                .font(Theme.monospaced)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

private struct AgentLimitsSection: View {
    var body: some View {
        Section("What no agent can do") {
            Text("Enter, confirm or keep Real mode; send a notice or any tracker; follow a click’s redirects; leave Offline; read a file. They act in no window that is in Real mode. Everything they do is a row of the window’s Log.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
