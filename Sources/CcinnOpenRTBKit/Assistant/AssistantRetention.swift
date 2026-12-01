import Foundation

/// How long conversations are kept (pure). A kept ("pinned") one is never removed, and counts towards the limits.
public struct AssistantRetention: Sendable, Equatable {
    public static let standard = AssistantRetention()
    public static let dayChoices = [7, 14, 30, 90, 365]
    public static let countChoices = [20, 50, 100, 300]
    public static let megabyteChoices = [5, 20, 50, 100]

    public var days: Int
    public var count: Int
    public var bytes: Int

    public init(days: Int = 30, count: Int = 100, bytes: Int = 20 << 20) {
        // Nothing a damaged setting says deletes everything, or keeps everything.
        self.days = min(3_650, max(1, days))
        self.count = min(10_000, max(1, count))
        self.bytes = min(1 << 30, max(1 << 20, bytes))
    }

    /// A conversation's file.
    public struct Item: Sendable, Hashable {
        public var id: UUID
        public var updatedAt: Date
        public var bytes: Int
        public var isPinned: Bool

        public init(id: UUID, updatedAt: Date, bytes: Int, isPinned: Bool = false) {
            self.id = id
            self.updatedAt = updatedAt
            self.bytes = bytes
            self.isPinned = isPinned
        }
    }

    /// What goes: what is too old, then the oldest beyond the count, then the oldest until the rest fits.
    /// - Parameter inUse: conversations that are open.
    public func obsolete(_ items: [Item], now: Date, inUse: Set<UUID> = []) -> Set<UUID> {
        let limit = now.addingTimeInterval(-Double(days) * 86_400)
        var gone: Set<UUID> = []
        func mayGo(_ item: Item) -> Bool { !item.isPinned && !inUse.contains(item.id) && !gone.contains(item.id) }
        for item in items where mayGo(item) && item.updatedAt < limit { gone.insert(item.id) }
        let oldestFirst = items.sorted { $0.updatedAt != $1.updatedAt ? $0.updatedAt < $1.updatedAt : $0.id.uuidString < $1.id.uuidString }
        var left = items.count - gone.count
        var size = items.reduce(0) { gone.contains($1.id) ? $0 : $0 + max(0, $1.bytes) }
        for item in oldestFirst where (left > count || size > bytes) && mayGo(item) {
            gone.insert(item.id)
            left -= 1
            size -= max(0, item.bytes)
        }
        return gone
    }
}
