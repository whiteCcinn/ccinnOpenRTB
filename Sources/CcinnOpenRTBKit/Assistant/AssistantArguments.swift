import Foundation

/// What an installed command supports, as its own help says.
public struct CLICapabilities: Sendable, Equatable {
    /// Every `--flag` its help names.
    public var flags: Set<String>
    /// Codex: the features it can turn off.
    public var features: Set<String>

    public init(flags: Set<String> = [], features: Set<String> = []) {
        self.flags = flags
        self.features = features
    }

    /// - Parameters:
    ///   - help: `claude --help`, `codex exec --help`.
    ///   - featureList: `codex features list`: a name, its stage, whether it is on, per line.
    public init(help: String, featureList: String = "") {
        flags = Set(help.matches(of: /--[a-z][a-z0-9-]*/).map { String($0.output) })
        features = Set(featureList.split(whereSeparator: \.isNewline).compactMap { line in
            let name = line.prefix { !$0.isWhitespace }
            return name.wholeMatch(of: /[a-z0-9_.]+/) == nil || line.contains("removed") ? nil : String(name)
        })
    }
}

/// The exact arguments of one question (pure). The prompt is never among them: it is written to the command's standard
/// input, where `ps` does not show it.
///
/// Every command runs without tools, without the user's and the project's settings, memories, hooks, plugins, skills and
/// MCP servers, and saves nothing. A command too old for that is not run at all (`missing`).
public enum AssistantArguments {
    /// Flags without which a question with a project folder is not asked.
    static let requiredForFolder = ["--restricted", "--add-dir"]

    /// Flags without which a question is not asked.
    static func required(_ provider: AssistantProvider) -> [String] {
        switch provider {
        case .claude:
            ["--print", "--output-format", "--include-partial-messages", "--verbose", "--tools", "--strict-mcp-config", "--setting-sources",
             "--disable-slash-commands", "--no-session-persistence", "--safe-mode", "--system-prompt", "--model"]
        case .codex:
            ["--json", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules", "--sandbox", "--color", "--cd", "--config",
             "--disable", "--model"]
        }
    }

    /// Codex features without which a question is not asked: they must be there to be turned off.
    static let requiredCodexFeatures = ["shell_tool", "unified_exec"]

    /// Codex features that let the model act or load something of the user's, turned off when the installed version has them.
    static let codexFeaturesOff = [
        "apps", "auth_elicitation", "browser_use", "browser_use_external", "browser_use_full_cdp_access", "code_mode", "code_mode_host",
        "computer_use", "daemon_auto_start", "default_mode_request_user_input", "goals", "hooks", "image_generation", "in_app_browser",
        "in_app_local_automation", "memories", "multi_agent", "multi_agent_v2", "plugin_sharing", "plugins", "remote_plugin",
        "request_permissions_tool", "shell_snapshot", "shell_tool", "skill_mcp_dependency_install", "skill_search", "sleep_tool",
        "standalone_web_search", "tool_call_mcp_elicitation", "tool_suggest", "unified_exec", "unified_exec_tty", "view_image",
        "web_search_cached", "web_search_request", "workspace_dependencies", "write_stdin_approval",
    ]

    /// The configuration Codex is given (keys an older version does not know are ignored by it).
    static let codexConfiguration = [
        #"approval_policy="never""#, #"web_search="disabled""#, "tools.web_search=false", "mcp_servers={}", "notify=[]", "agents.enabled=false",
        "agents.max_depth=0", "project_doc_max_bytes=0", "skills.include_instructions=false", "skills.bundled.enabled=false",
        "include_permissions_instructions=false", "include_environment_context=false", "include_apps_instructions=false",
        "include_collaboration_mode_instructions=false", #"history.persistence="none""#, #"shell_environment_policy.inherit="none""#,
        "allow_login_shell=false", "analytics.enabled=false", "feedback.enabled=false", "check_for_update_on_startup=false",
    ]

    /// What the installed command cannot do that a safe question needs.
    public static func missing(_ provider: AssistantProvider, in capabilities: CLICapabilities, projectFolder: String? = nil) -> [String] {
        let flags = required(provider) + (projectFolder == nil ? [] : requiredForFolder)
        var missing = flags.filter { !capabilities.flags.contains($0) }
        if provider == .codex { missing += requiredCodexFeatures.filter { !capabilities.features.contains($0) }.map { "the feature " + $0 } }
        return missing
    }

    /// - Parameters:
    ///   - systemPrompt: Claude gets it as an argument: it is the same for every question and holds nothing of the session.
    ///   - instructionsFile: Codex gets it as a file.
    ///   - projectFolder: Claude may read it, and it alone (`AssistantProjectFolder`); `nil`: no tools at all.
    public static func arguments(_ provider: AssistantProvider, capabilities: CLICapabilities, model: String?, systemPrompt: String,
                                 instructionsFile: String, workingDirectory: String, projectFolder: String? = nil) -> [String] {
        switch provider {
        case .claude: claude(capabilities, model: model, systemPrompt: systemPrompt, projectFolder: projectFolder)
        case .codex: codex(capabilities, model: model, instructionsFile: instructionsFile, workingDirectory: workingDirectory)
        }
    }

    private static func claude(_ capabilities: CLICapabilities, model: String?, systemPrompt: String, projectFolder: String?) -> [String] {
        var arguments = ["--print", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
                         "--tools", projectFolder == nil ? "" : AssistantProjectFolder.tools.joined(separator: ","),
                         "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence", "--safe-mode"]
        // The file tools see the folder and nothing else.
        if let projectFolder { arguments += ["--restricted", "--add-dir", projectFolder] }
        if capabilities.flags.contains("--no-chrome") { arguments.append("--no-chrome") }
        // Anything that would ask for permission is refused.
        if capabilities.flags.contains("--permission-mode") { arguments += ["--permission-mode", "dontAsk"] }
        arguments += ["--system-prompt", systemPrompt]
        if let model = sanitized(model) { arguments += ["--model", model] }
        return arguments
    }

    private static func codex(_ capabilities: CLICapabilities, model: String?, instructionsFile: String, workingDirectory: String) -> [String] {
        var arguments = ["exec", "--json", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules", "--sandbox", "read-only",
                         "--color", "never", "--cd", workingDirectory]
        for setting in codexConfiguration + ["model_instructions_file=" + tomlString(instructionsFile)] { arguments += ["--config", setting] }
        for feature in codexFeaturesOff where capabilities.features.contains(feature) { arguments += ["--disable", feature] }
        if let model = sanitized(model) { arguments += ["--model", model] }
        // Read the prompt from standard input.
        arguments.append("-")
        return arguments
    }

    /// A model's name, never a flag.
    public static func sanitized(_ model: String?) -> String? {
        guard let model = model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty, model.count <= 100, !model.hasPrefix("-"),
              model.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-:/[]@".contains($0)) }) else { return nil }
        return model
    }

    /// A TOML basic string.
    static func tomlString(_ text: String) -> String {
        var escaped = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    escaped += String(format: "\\u%04X", scalar.value)
                } else {
                    escaped.unicodeScalars.append(scalar)
                }
            }
        }
        return "\"" + escaped + "\""
    }
}
