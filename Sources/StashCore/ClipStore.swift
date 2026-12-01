import Foundation

/// A transient clipboard history entry. Lives in memory only and is never written to disk.
public struct HistoryItem: Hashable, Identifiable, Sendable {
    public let id: UUID
    public let text: String
    public var copiedAt: Date

    public init(id: UUID = UUID(), text: String, copiedAt: Date) {
        self.id = id
        self.text = text
        self.copiedAt = copiedAt
    }
}

/// A pinned entry. Pins survive restarts and are never evicted by the history limit.
public struct Pin: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let text: String
    /// Optional human label shown instead of the raw text (e.g. "Standup Zoom").
    public var label: String?
    public let createdAt: Date

    public init(id: UUID = UUID(), text: String, label: String? = nil, createdAt: Date) {
        self.id = id
        self.text = text
        self.label = label
        self.createdAt = createdAt
    }

    /// The label if one is set, otherwise the text.
    public var title: String { label ?? text }
}

/// One row in the clipboard picker. Pinned-ness is encoded by the case, so an item can
/// never be both pinned and in history at the same time.
public enum Entry: Hashable, Identifiable, Sendable {
    case pin(Pin)
    case history(HistoryItem)

    public var id: UUID {
        switch self {
        case .pin(let pin): pin.id
        case .history(let item): item.id
        }
    }

    public var text: String {
        switch self {
        case .pin(let pin): pin.text
        case .history(let item): item.text
        }
    }
}

/// The outcome of offering a new clipboard value to the store.
public enum RecordOutcome: Equatable, Sendable {
    /// A new history item was inserted at the top.
    case inserted
    /// The text already existed in history and was moved to the top.
    case promoted
    /// Nothing changed. See ``SkipReason``.
    case skipped(SkipReason)

    public enum SkipReason: Equatable, Sendable {
        case blank
        case tooLarge
        case alreadyPinned
    }
}

/// Pure, value-typed clipboard state: an ordered history (newest first) plus ordered pins.
///
/// Contract:
/// - Every `text` appears at most once across `pins` and `history` combined.
/// - `history.count <= historyLimit` at all times.
/// - Pins are only removed by an explicit ``unpin(_:)`` or ``remove(_:)``.
///
/// ```swift
/// var store = ClipStore(historyLimit: 2)
/// store.record("a", at: .now)
/// store.record("b", at: .now)
/// store.record("c", at: .now)
/// assert(store.history.map(\.text) == ["c", "b"])
/// ```
public struct ClipStore: Sendable {
    /// Texts larger than this are ignored to keep memory bounded.
    public static let maxTextBytes = 512 * 1024

    public private(set) var history: [HistoryItem] = []
    public private(set) var pins: [Pin]
    public var historyLimit: Int {
        didSet {
            precondition(historyLimit > 0, "historyLimit must be positive")
            history = Array(history.prefix(historyLimit))
        }
    }

    public init(historyLimit: Int, pins: [Pin] = []) {
        precondition(historyLimit > 0, "historyLimit must be positive")
        self.historyLimit = historyLimit
        // Drop duplicate pin texts defensively (e.g. a hand-edited pins file).
        var seen = Set<String>()
        self.pins = pins.filter { seen.insert($0.text).inserted }
    }

    /// Offers a value copied to the system clipboard.
    @discardableResult
    public mutating func record(_ text: String, at date: Date) -> RecordOutcome {
        guard !text.allSatisfy(\.isWhitespace) else { return .skipped(.blank) }
        guard text.utf8.count <= Self.maxTextBytes else { return .skipped(.tooLarge) }
        guard !pins.contains(where: { $0.text == text }) else { return .skipped(.alreadyPinned) }

        guard let index = history.firstIndex(where: { $0.text == text }) else {
            history.insert(HistoryItem(text: text, copiedAt: date), at: 0)
            history = Array(history.prefix(historyLimit))
            return .inserted
        }
        var item = history.remove(at: index)
        item.copiedAt = date
        history.insert(item, at: 0)
        return .promoted
    }

    /// Pins arbitrary text, removing it from history if present. Returns the existing pin
    /// when the text is already pinned (its label is updated if a new one is given).
    @discardableResult
    public mutating func pin(text: String, label: String? = nil, at date: Date) -> Pin? {
        guard !text.allSatisfy(\.isWhitespace), text.utf8.count <= Self.maxTextBytes else { return nil }
        let label = label.flatMap(Self.normalized(label:))
        if let index = pins.firstIndex(where: { $0.text == text }) {
            if let label { pins[index].label = label }
            return pins[index]
        }
        history.removeAll { $0.text == text }
        let pin = Pin(text: text, label: label, createdAt: date)
        pins.append(pin)
        return pin
    }

    /// Moves a history item into pins. Returns the new pin, or `nil` if `id` is not in history.
    @discardableResult
    public mutating func pin(historyID id: UUID, at date: Date) -> Pin? {
        guard let item = history.first(where: { $0.id == id }) else { return nil }
        return pin(text: item.text, at: date)
    }

    /// Moves a pin back to the top of history. Returns `false` if `id` is not a pin.
    @discardableResult
    public mutating func unpin(_ id: UUID, at date: Date) -> Bool {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return false }
        let pin = pins.remove(at: index)
        history.insert(HistoryItem(text: pin.text, copiedAt: date), at: 0)
        history = Array(history.prefix(historyLimit))
        return true
    }

    /// Sets or clears a pin's label. Blank labels clear it. Returns `false` if `id` is not a pin.
    @discardableResult
    public mutating func rename(pin id: UUID, to label: String?) -> Bool {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return false }
        pins[index].label = label.flatMap(Self.normalized(label:))
        return true
    }

    /// Moves a pin to a new position in the pin list (clamped to bounds).
    @discardableResult
    public mutating func movePin(_ id: UUID, by offset: Int) -> Bool {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return false }
        let target = min(max(index + offset, 0), pins.count - 1)
        guard target != index else { return false }
        pins.insert(pins.remove(at: index), at: target)
        return true
    }

    /// Removes a pin or history item. Returns `false` if nothing matched.
    @discardableResult
    public mutating func remove(_ id: UUID) -> Bool {
        let before = pins.count + history.count
        pins.removeAll { $0.id == id }
        history.removeAll { $0.id == id }
        return pins.count + history.count != before
    }

    public mutating func clearHistory() {
        history.removeAll()
    }

    /// Pins first (in pin order), then history (newest first), filtered with ``SearchQuery``
    /// against the text and, for pins, the label.
    public func entries(matching query: String) -> [Entry] {
        let query = SearchQuery(query)
        let pinned = pins.filter { query.matches($0.text, $0.label ?? "") }.map(Entry.pin)
        let recent = history.filter { query.matches($0.text) }.map(Entry.history)
        return pinned + recent
    }

    private static func normalized(label: String) -> String? {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
