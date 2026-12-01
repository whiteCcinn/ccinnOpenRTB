import Foundation

/// What the user's login shell exports, read by running it from a clean environment: what the app was started with (a
/// terminal, another AI session) never reaches it.
public struct LoginShellEnvironment: Sendable, Equatable {
    public var path: [String]
    /// Every variable it exports.
    public var variables: [String: String]
    /// What `command -v` said, by command.
    public var commands: [String: String]

    public init(path: [String] = [], variables: [String: String] = [:], commands: [String: String] = [:]) {
        self.path = path
        self.variables = variables
        self.commands = commands
    }
}

/// The environment a command gets (pure): the login shell's PATH, who the user is, and what signs the command in. Nothing
/// of a session this app may have been started from (`CLAUDECODE`, `CLAUDE_CODE_*`, `CODEX_*` …).
public enum CLIEnvironment {
    /// Where programs are when the login shell says nothing.
    static let systemPath = ["/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    /// Who the user is, as any program is told.
    static let basics = ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR", "SHELL"]

    /// The network as the user set it up for programs.
    static let network = ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "all_proxy", "no_proxy", "SSL_CERT_FILE",
                          "SSL_CERT_DIR", "NODE_EXTRA_CA_CERTS"]

    /// What signs each command in, when the user's login shell exports it. Of `CLAUDE_CODE_*` only these four: they say
    /// which account to use, everything else describes a session.
    static func signIn(_ provider: AssistantProvider) -> [String] {
        switch provider {
        case .claude:
            ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "ANTHROPIC_CUSTOM_HEADERS", "ANTHROPIC_MODEL", "CLAUDE_CONFIG_DIR",
             "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
             "ANTHROPIC_VERTEX_PROJECT_ID", "CLOUD_ML_REGION", "GOOGLE_APPLICATION_CREDENTIALS", "AWS_PROFILE", "AWS_REGION", "AWS_DEFAULT_REGION",
             "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN", "AWS_BEARER_TOKEN_BEDROCK"]
        case .codex:
            ["OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_HOME", "OPENAI_BASE_URL", "OPENAI_ORG_ID", "OPENAI_ORGANIZATION", "OPENAI_PROJECT_ID"]
        }
    }

    /// Said to the command by the app: no colours, no updating itself behind the user's back, no telemetry.
    static func own(_ provider: AssistantProvider) -> [String: String] {
        var values = ["TERM": "dumb", "NO_COLOR": "1"]
        if provider == .claude {
            values["DISABLE_AUTOUPDATER"] = "1"
            values["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        }
        return values
    }

    /// - Parameters:
    ///   - shell: what the login shell exports.
    ///   - app: the app's own environment: only who the user is is taken from it.
    ///   - executable: the command's path; its folder is on the PATH (a Node script finds the `node` beside it).
    public static func variables(for provider: AssistantProvider, executable: String, shell: LoginShellEnvironment,
                                 app: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var result = identity(app: app)
        for name in basics + network + signIn(provider) {
            if let value = shell.variables[name], !value.isEmpty { result[name] = value }
        }
        result["PATH"] = path(executable: executable, shell: shell)
        for (name, value) in own(provider) { result[name] = value }
        return result
    }

    /// Who the user is: what a login shell is started with.
    static func identity(app: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for name in basics {
            if let value = app[name], !value.isEmpty { result[name] = value }
        }
        result["HOME"] = result["HOME"] ?? NSHomeDirectory()
        result["USER"] = result["USER"] ?? NSUserName()
        result["LOGNAME"] = result["LOGNAME"] ?? NSUserName()
        result["TMPDIR"] = result["TMPDIR"] ?? NSTemporaryDirectory()
        if result["LANG"] == nil, result["LC_ALL"] == nil { result["LANG"] = "en_US.UTF-8" }
        return result
    }

    private static func path(executable: String, shell: LoginShellEnvironment) -> String {
        let own = (executable as NSString).deletingLastPathComponent
        var seen: Set<String> = []
        let directories = (shell.path.isEmpty ? systemPath : shell.path) + (own.hasPrefix("/") ? [own] : [])
        return directories.filter { $0.hasPrefix("/") && seen.insert($0).inserted }.joined(separator: ":")
    }
}
