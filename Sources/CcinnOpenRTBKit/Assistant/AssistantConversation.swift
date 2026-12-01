import Foundation

/// A conversation with the assistant, as it is kept on disk.
public struct AssistantConversation: Sendable, Hashable, Codable, Identifiable {
    /// The format this app writes. A file of a later one is left alone.
    public static let currentVersion = 1
    public static let maxTurns = 200

    /// The play a conversation is about.
    public struct Subject: Sendable, Hashable, Codable {
        /// The session and play it was: another session's play has another.
        public var playKey: String
        /// `Replay 1 · bid 0.0 · Pixel 8 · Interstitial · Simulated`.
        public var title: String
        public var startedAt: Date?

        public init(playKey: String, title: String, startedAt: Date? = nil) {
            self.playKey = playKey
            self.title = title
            self.startedAt = startedAt
        }
    }

    /// A place in the user's project an answer refers to.
    public struct Reference: Sendable, Hashable, Codable {
        public var file: String
        public var line: Int?
        public var note: String?

        public init(file: String, line: Int? = nil, note: String? = nil) {
            self.file = file
            self.line = line
            self.note = note
        }
    }

    /// A question and what came back.
    public struct Turn: Sendable, Hashable, Codable, Identifiable {
        public var id: UUID
        public var askedAt: Date
        public var question: String
        public var answer: String
        public var answeredAt: Date?
        /// Who answered: `claude`, `codex`, or the name of the user's own coding agent.
        public var provider: String
        /// The answer came from the user's coding agent (over the app's MCP server), not from a command the app ran.
        public var isFromAgent: Bool
        public var model: String?
        public var usage: AssistantUsage?
        /// Why there is no (whole) answer, in plain words.
        public var failure: String?
        /// The request's identifiers were in the question: it is not said again without the user's choice.
        public var includedIdentifiers: Bool
        /// The play it was asked about, when that is another than the turn before's.
        public var subject: Subject?
        public var references: [Reference]

        public init(id: UUID = UUID(), askedAt: Date, question: String, answer: String = "", answeredAt: Date? = nil, provider: String, isFromAgent: Bool = false,
                    model: String? = nil, usage: AssistantUsage? = nil, failure: String? = nil, includedIdentifiers: Bool = false, subject: Subject? = nil,
                    references: [Reference] = []) {
            self.id = id
            self.askedAt = askedAt
            self.question = question
            self.answer = answer
            self.answeredAt = answeredAt
            self.provider = provider
            self.isFromAgent = isFromAgent
            self.model = model
            self.usage = usage
            self.failure = failure
            self.includedIdentifiers = includedIdentifiers
            self.subject = subject
            self.references = references
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            askedAt = try values.decode(Date.self, forKey: .askedAt)
            question = try values.decode(String.self, forKey: .question)
            answer = try values.decodeIfPresent(String.self, forKey: .answer) ?? ""
            answeredAt = try values.decodeIfPresent(Date.self, forKey: .answeredAt)
            provider = try values.decodeIfPresent(String.self, forKey: .provider) ?? ""
            isFromAgent = try values.decodeIfPresent(Bool.self, forKey: .isFromAgent) ?? false
            model = try values.decodeIfPresent(String.self, forKey: .model)
            usage = try values.decodeIfPresent(AssistantUsage.self, forKey: .usage)
            failure = try values.decodeIfPresent(String.self, forKey: .failure)
            includedIdentifiers = try values.decodeIfPresent(Bool.self, forKey: .includedIdentifiers) ?? false
            subject = try values.decodeIfPresent(Subject.self, forKey: .subject)
            references = try values.decodeIfPresent([Reference].self, forKey: .references) ?? []
        }
    }

    public var version: Int
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    /// "Keep": the clean-up never removes it.
    public var isPinned: Bool
    public var subject: Subject?
    /// What the assistant was told of that play last, without the request's identifiers: a follow-up after another play, or
    /// another day, is still about this one.
    public var evidence: String?
    /// The folder the user let the assistant read.
    public var projectFolder: String?
    public var turns: [Turn]

    public init(id: UUID = UUID(), title: String = "", createdAt: Date, updatedAt: Date? = nil, isPinned: Bool = false, subject: Subject? = nil, evidence: String? = nil,
                projectFolder: String? = nil, turns: [Turn] = []) {
        version = Self.currentVersion
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.isPinned = isPinned
        self.subject = subject
        self.evidence = evidence
        self.projectFolder = projectFolder
        self.turns = turns
    }

    /// The first question, as a title.
    public static func title(for question: String) -> String {
        let line = CLIText.plain(question, limit: 80)
        return line.isEmpty ? "New conversation" : line
    }

    /// The text a search looks in.
    public func matches(_ search: String) -> Bool {
        let words = search.split(whereSeparator: \.isWhitespace)
        return words.allSatisfy { word in
            title.localizedStandardContains(word) || (subject?.title.localizedStandardContains(word) ?? false)
                || turns.contains { $0.question.localizedStandardContains(word) || $0.answer.localizedStandardContains(word) }
        }
    }

    /// All of it as Markdown, for the pasteboard.
    public var transcript: String {
        (["# " + title] + (subject.map { ["About: " + $0.title] } ?? []) + turns.map { turn in
            let who = AssistantProvider(rawValue: turn.provider)?.title ?? turn.provider
            let references = turn.references.map { "- " + $0.file + ($0.line.map { ":\($0)" } ?? "") + ($0.note.map { " — " + $0 } ?? "") }
            return (["**You:** " + turn.question, "**\(who):** " + turn.answer, turn.failure.map { "(\($0))" } ?? "", references.joined(separator: "\n")].filter { !$0.isEmpty })
                .joined(separator: "\n\n")
        }).joined(separator: "\n\n") + "\n"
    }

    public mutating func append(_ turn: Turn) {
        turns.append(turn)
        if turns.count > Self.maxTurns { turns.removeFirst(turns.count - Self.maxTurns) }
    }
}
