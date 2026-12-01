import Foundation

/// A command-line AI the user has installed and signed in to: the assistant asks through it, with the user's own account.
public enum AssistantProvider: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case claude, codex

    public var id: String { rawValue }

    /// The command as the shell knows it.
    public var command: String { rawValue }

    public var title: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }

    /// Whose service the command talks to.
    public var company: String {
        switch self {
        case .claude: "Anthropic"
        case .codex: "OpenAI"
        }
    }

    /// What the user types in a terminal to sign in.
    public var signInCommand: String {
        switch self {
        case .claude: "claude auth login"
        case .codex: "codex login"
        }
    }

    /// Where the command is documented, for the "not installed" state.
    public var installPage: String {
        switch self {
        case .claude: "https://docs.claude.com/en/docs/claude-code/setup"
        case .codex: "https://developers.openai.com/codex/cli"
        }
    }

    /// What the app cannot turn off in this command, in plain words; `nil`: nothing.
    public var remainingToolsNote: String? {
        switch self {
        case .claude: nil
        case .codex:
            "Codex has no switch for “no tools at all”. The app turns off its shell, web search, MCP servers, apps, plugins, hooks, memories and "
                + "sub-agents, runs it read-only in an empty folder, and stops it when it tries a tool anyway. Codex still reads your own "
                + "~/.codex/AGENTS.md, and it writes its answer in one piece."
        }
    }
}
