import CcinnOpenRTBKit
import Foundation

/// What the user lets coding agents on this Mac do.
enum AgentAccess: Int, Comparable, CaseIterable, Sendable {
    /// No agent connects.
    case off
    /// They read what the sessions show.
    case read
    /// They also render what they send and use it, in windows they may use, in Simulated or Offline.
    case render

    static func < (lhs: AgentAccess, rhs: AgentAccess) -> Bool { lhs.rawValue < rhs.rawValue }

    func allows(_ kind: MCPToolKind) -> Bool { self >= (kind == .acting ? .render : .read) }
}

/// The preferences of the "Coding agents" settings. Off unless the user turned it on.
enum AgentSettings {
    static let connectsKey = "agents.mayConnect"
    static let rendersKey = "agents.mayRender"
    /// Shared with the in-app assistant: how long conversations, and the questions of the board, are kept.
    static let retentionKey = "assistant.retentionDays"
    static let defaultRetentionDays = 30
    /// The tag of the settings' tab.
    static let settingsTab = "agents"

    static func access(in defaults: UserDefaults = .standard) -> AgentAccess {
        guard defaults.bool(forKey: connectsKey) else { return .off }
        return defaults.bool(forKey: rendersKey) ? .render : .read
    }

    static func retentionDays(in defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: retentionKey) != nil else { return defaultRetentionDays }
        return max(0, defaults.integer(forKey: retentionKey))
    }
}

/// How to add the app to a coding agent: shown and copied, never run by the app.
struct AgentSetup {
    static let serverName = "ccinnopenrtb"

    /// The running app's own program.
    let binary: String

    init(binary: String = Bundle.main.executablePath ?? CommandLine.arguments.first ?? AppInfo.productName) {
        self.binary = binary
    }

    /// Translocated by Gatekeeper, or on a disk image: the path is gone after a restart.
    var isTemporary: Bool { binary.contains("/AppTranslocation/") || binary.hasPrefix("/Volumes/") }

    var claudeCommand: String { "claude mcp add \(Self.serverName) -- \(Self.shellQuoted(binary)) \(MCPProxy.flag)" }
    var codexCommand: String { "codex mcp add \(Self.serverName) -- \(Self.shellQuoted(binary)) \(MCPProxy.flag)" }

    /// A project's `.mcp.json`.
    var projectFile: String {
        """
        {
          "mcpServers": {
            "\(Self.serverName)": {
              "command": \(Self.jsonQuoted(binary)),
              "args": ["\(MCPProxy.flag)"]
            }
          }
        }
        """
    }

    /// As a POSIX shell reads it: one word.
    static func shellQuoted(_ text: String) -> String {
        let plain = text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "/._-+:@%".unicodeScalars.contains($0)) }
        return plain && !text.isEmpty ? text : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func jsonQuoted(_ text: String) -> String {
        let data = (try? JSONEncoder().encode([text])) ?? Data()
        let array = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        return String(array.dropFirst().dropLast())
    }
}
