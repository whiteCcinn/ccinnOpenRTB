import Foundation

/// Conversations on disk: one `<id>.json` each in `directory`, off the main actor.
///
/// - The folder is the user's alone (0700), every file too (0600): conversations quote ads, and may quote a request.
/// - Writes are atomic: a whole file, or the one before.
/// - A file that is no conversation, is damaged, too large or of a later format is skipped, never fatal, and never written
///   over. The clean-up removes unreadable files of its own naming when they are too old.
public actor AssistantHistoryStore {
    public struct Snapshot: Sendable, Equatable {
        /// Newest first.
        public var conversations: [AssistantConversation]
        /// Files that could not be read.
        public var unreadable: [String]
        /// All of it on disk.
        public var bytes: Int
    }

    /// `~/Library/Application Support/CcinnOpenRTB/Assistant`.
    public static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent("CcinnOpenRTB", isDirectory: true).appendingPathComponent("Assistant", isDirectory: true)
    }

    public static let maxFileBytes = 8 << 20

    public nonisolated let directory: URL

    public init(directory: URL = AssistantHistoryStore.defaultDirectory) {
        self.directory = directory
    }

    public func load() -> Snapshot {
        var conversations: [UUID: AssistantConversation] = [:]
        var unreadable: [String] = []
        var bytes = 0
        for file in files() {
            bytes += file.bytes
            guard let conversation = read(file) else {
                unreadable.append(file.url.lastPathComponent)
                continue
            }
            if let other = conversations[conversation.id], other.updatedAt >= conversation.updatedAt { continue }
            conversations[conversation.id] = conversation
        }
        return Snapshot(conversations: conversations.values.sorted { $0.updatedAt > $1.updatedAt }, unreadable: unreadable.sorted(), bytes: bytes)
    }

    /// What the conversations take on disk.
    public func size() -> Int { files().reduce(0) { $0 + $1.bytes } }

    public func write(_ conversation: AssistantConversation) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let data = try Self.encoder().encode(conversation)
        guard data.count <= Self.maxFileBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        // Made unreadable to others before anything is in it, then put in place whole.
        let staged = directory.appendingPathComponent(".\(conversation.id.uuidString)-\(UUID().uuidString).part")
        guard FileManager.default.createFile(atPath: staged.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let handle = try FileHandle(forWritingTo: staged)
            try handle.write(contentsOf: data)
            try handle.close()
            guard rename(staged.path, url(of: conversation.id).path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    public func delete(_ id: UUID) throws {
        do { try FileManager.default.removeItem(at: url(of: id)) } catch CocoaError.fileNoSuchFile {}
    }

    /// Every conversation, kept ones too, and what else of the store's is in the folder.
    public func deleteAll() throws {
        for file in files() { try FileManager.default.removeItem(at: file.url) }
        removeStaged(olderThan: .distantFuture)
    }

    /// Removes what `retention` says; returns the ids that went.
    @discardableResult
    public func clean(_ retention: AssistantRetention, now: Date, inUse: Set<UUID> = []) -> Set<UUID> {
        var items: [AssistantRetention.Item] = []
        let limit = now.addingTimeInterval(-Double(retention.days) * 86_400)
        for file in files() {
            if let conversation = read(file) {
                items.append(AssistantRetention.Item(id: conversation.id, updatedAt: conversation.updatedAt, bytes: file.bytes, isPinned: conversation.isPinned))
            } else if file.modifiedAt < limit {
                // Damaged long ago: nobody will read it again.
                try? FileManager.default.removeItem(at: file.url)
            }
        }
        let gone = retention.obsolete(items, now: now, inUse: inUse)
        for id in gone { try? delete(id) }
        // A write that was cut off.
        removeStaged(olderThan: now.addingTimeInterval(-3_600))
        return gone
    }

    // MARK: Files

    private struct File {
        var url: URL
        var bytes: Int
        var modifiedAt: Date
    }

    private func url(of id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }

    /// The store's own files: named by an id.
    private func files() -> [File] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .contentModificationDateKey]
        let found = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        return found.compactMap { url in
            guard url.pathExtension == "json", UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            return File(url: url, bytes: values.fileSize ?? 0, modifiedAt: values.contentModificationDate ?? .distantPast)
        }
    }

    private func read(_ file: File) -> AssistantConversation? {
        guard file.bytes <= Self.maxFileBytes, let data = try? Data(contentsOf: file.url),
              let conversation = try? Self.decoder().decode(AssistantConversation.self, from: data),
              conversation.version <= AssistantConversation.currentVersion,
              // A copy under another name is not the conversation.
              conversation.id.uuidString == file.url.deletingPathExtension().lastPathComponent else { return nil }
        return conversation
    }

    private func removeStaged(olderThan limit: Date) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix(".") && name.hasSuffix(".part") {
            let url = directory.appendingPathComponent(name)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < limit { try? FileManager.default.removeItem(at: url) }
        }
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
