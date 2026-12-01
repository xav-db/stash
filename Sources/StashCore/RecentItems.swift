/// Most-recently-used 1Password item IDs, so frequent items surface first.
///
/// Holds IDs only (no titles or secrets), newest first, unique, at most ``capacity`` long.
///
/// ```swift
/// var recents = RecentItems()
/// recents.use("b")
/// recents.use("a")
/// assert(recents.ids == ["a", "b"])
/// ```
public struct RecentItems: Equatable, Sendable {
    public static let capacity = 30

    public private(set) var ids: [String]

    public init(ids: [String] = []) {
        var seen = Set<String>()
        self.ids = Array(ids.filter { seen.insert($0).inserted }.prefix(Self.capacity))
    }

    public mutating func use(_ id: String) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        ids = Array(ids.prefix(Self.capacity))
    }

    /// Drops IDs that no longer exist (deleted or archived items).
    public mutating func retain(_ existing: Set<String>) {
        ids.removeAll { !existing.contains($0) }
    }

    /// Recently used items first (newest first), then everything else in its given order.
    public func ranked<Item: Identifiable>(_ items: [Item]) -> [Item] where Item.ID == String {
        let rank = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        let recent = items.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return recent + items.filter { rank[$0.id] == nil }
    }
}
