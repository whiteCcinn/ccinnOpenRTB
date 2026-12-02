import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// The Settings window: General (appearance, updates, about), Modes (what each one loads and sends) and Network.
struct SettingsScene: Scene {
    var body: some Scene {
        Settings {
            SettingsTabs()
                .frame(width: 560)
                .appAppearance()
        }
    }
}

private struct SettingsTabs: View {
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag("general")
            ModeSettingsView()
                .tabItem { Label("Modes", systemImage: "shield.lefthalf.filled") }
                .tag("modes")
            NetworkSettingsView()
                .tabItem { Label("Network", systemImage: "antenna.radiowaves.left.and.right") }
                .tag("network")
            AgentSettingsView()
                .tabItem { Label("Coding agents", systemImage: "terminal") }
                .tag(AgentSettings.settingsTab)
            AssistantSettingsView()
                .tabItem { Label("Assistant", systemImage: "sparkles") }
                .tag("assistant")
        }
    }
}

struct GeneralSettingsView: View {
    @AppStorage(AppearancePreference.key) private var appearance = AppearancePreference.system.rawValue

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppearancePreference.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            UpdateSettingsSections()
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}

struct NetworkSettingsView: View {
    @AppStorage(NetworkPreferences.requestTimeoutKey) private var timeout = NetworkPreferences.defaultRequestTimeout
    @AppStorage(NetworkPreferences.openClickThroughsKey) private var openClickThroughs = false
    @AppStorage(NetworkPreferences.clientRedirectsKey) private var clientRedirects = NetworkPreferences.defaultClientRedirects.rawValue

    var body: some View {
        Form {
            Section("Requests") {
                Picker("Request timeout", selection: $timeout) {
                    ForEach(NetworkPreferences.requestTimeoutChoices, id: \.self) { seconds in
                        Text("\(Int(seconds)) seconds").tag(seconds)
                    }
                }
                Toggle(isOn: $openClickThroughs) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open click-throughs in browser in Real mode")
                        Text("Off: the device requests the web page a click opens, follows its redirects and shows the page they end on. On: your default web browser opens it (or the store’s web page) instead, and the simulator does not request it. Deep links never open on the Mac, and CTV devices never navigate. Click-throughs are recorded either way.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Section("Client") {
                Picker("Redirects of new requests", selection: $clientRedirects) {
                    ForEach(RedirectPolicy.allCases) { Text(ClientPresentation.title(for: $0)).tag($0.rawValue) }
                }
                Text("Each request keeps its own setting (Redirects, next to Body and Headers). Following redirects to other origins sends your other headers and, on 307/308, the body there too; Authorization, Proxy-Authorization and Cookie stay behind.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Content") {
                LabeledContent {
                    Button("Show in Finder") {
                        let directory = SampleMedia.defaultDirectory
                        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([directory])
                    }
                } label: {
                    Text("Sample media cache")
                    Text("The built-in samples’ images and media, generated on this Mac on first use")
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}
