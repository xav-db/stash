import Foundation

/// A transient clipboard history entry. Lives in memory only and is never written to disk.
public struct HistoryItem: Hashable, Identifiable, Sendable {
    public let id: UUID
    public let text: String
    public var copiedAt: Date
    /// Set when the text looks like a secret, came from a pin that was secret, or was marked by
    /// hand, so it is masked, needs authentication to paste, and expires from history early.
    public internal(set) var secretKind: SecretKind?

    /// Classifies `text` with ``SecretDetector``.
    public init(id: UUID = UUID(), text: String, copiedAt: Date) {
        self.init(id: id, text: text, copiedAt: copiedAt, secretKind: SecretDetector.kind(of: text))
    }

    public init(id: UUID = UUID(), text: String, copiedAt: Date, secretKind: SecretKind?) {
        self.id = id
        self.text = text
        self.copiedAt = copiedAt
        self.secretKind = secretKind
    }
}

/// A pinned entry. Pins survive restarts and are never evicted by the history limit.
public struct Pin: Codable, Hashable, Identifiable, Sendable {
    /// Whether a pin is treated as a secret.
    public enum Protection: String, Codable, Sendable {
        /// Secret if its text looks like one or its name says so (see ``SecretDetector``).
        case automatic
        /// Always secret (marked by hand).
        case secret
        /// Never secret (unmarked by hand, e.g. a false positive).
        case plain
    }

    public let id: UUID
    public let text: String
    /// Optional human label shown instead of the raw text (e.g. "Standup Zoom").
    public var label: String?
    public let createdAt: Date
    public var protection: Protection
    /// What ``SecretDetector`` finds in `text`; computed once, never persisted.
    public let detectedKind: SecretKind?

    public init(
        id: UUID = UUID(), text: String, label: String? = nil, createdAt: Date, protection: Protection = .automatic
    ) {
        self.id = id
        self.text = text
        self.label = label
        self.createdAt = createdAt
        self.protection = protection
        detectedKind = SecretDetector.kind(of: text)
    }

    /// The label if one is set, otherwise the text.
    public var title: String { label ?? text }

    /// The kind of secret this pin is treated as, or `nil` if it is shown in the clear.
    public var secretKind: SecretKind? {
        switch protection {
        case .plain: nil
        case .secret: detectedKind ?? .markedSecret
        case .automatic: detectedKind ?? (label.map(SecretDetector.nameSuggestsSecret) == true ? .namedSecret : nil)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, label, createdAt, protection
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            text: try container.decode(String.self, forKey: .text),
            label: try container.decodeIfPresent(String.self, forKey: .label),
            createdAt: try container.decode(Date.self, forKey: .createdAt),
            // Pins saved before protection existed (v1.0.0) default to automatic detection.
            protection: try container.decodeIfPresent(Protection.self, forKey: .protection) ?? .automatic)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(text, forKey: .text)
        try container.encodeIfPresent(label, forKey: .label)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(protection, forKey: .protection)
    }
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

    /// Non-nil when the entry is masked and needs authentication to paste or reveal.
    public var secretKind: SecretKind? {
        switch self {
        case .pin(let pin): pin.secretKind
        case .history(let item): item.secretKind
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
/// - Nothing secret is ever revealed implicitly: pinning (by any route), unpinning and renaming
///   keep a secret secret. Only ``setProtection(pin:to:)`` or ``setProtection(history:to:)`` with
///   `.plain` reveals one, and the caller is responsible for authenticating the user first.
/// - Known limit: copying a value that equals an existing secret promotes that entry instead of
///   adding a visible row, so someone at an unlocked Mac could confirm a guess one copy at a
///   time. Out of scope: they could equally guess at the site the secret is for.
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
        // Pinning keeps the history item's state: secret only because of a former pin's name or
        // a manual mark stays secret; unmarked by hand (⌘L) stays visible.
        let item = history.first { $0.text == text }
        history.removeAll { $0.text == text }
        var pin = Pin(text: text, label: label, createdAt: date)
        if let item, item.secretKind != nil, pin.secretKind == nil { pin.protection = .secret }
        if let item, item.secretKind == nil, pin.secretKind != nil { pin.protection = .plain }
        pins.append(pin)
        return pin
    }

    /// Moves a history item into pins. Returns the new pin, or `nil` if `id` is not in history.
    @discardableResult
    public mutating func pin(historyID id: UUID, label: String? = nil, at date: Date) -> Pin? {
        guard let item = history.first(where: { $0.id == id }) else { return nil }
        return pin(text: item.text, label: label, at: date)
    }

    /// Moves a pin back to the top of history. Returns `false` if `id` is not a pin.
    @discardableResult
    public mutating func unpin(_ id: UUID, at date: Date) -> Bool {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return false }
        let pin = pins.remove(at: index)
        // Keep the pin's secrecy (it may come from its name or a manual mark, not the text).
        history.insert(HistoryItem(text: pin.text, copiedAt: date, secretKind: pin.secretKind), at: 0)
        history = Array(history.prefix(historyLimit))
        return true
    }

    /// Sets or clears a pin's label. Blank labels clear it. Returns `false` if `id` is not a pin.
    /// A pin that was secret stays secret even if the new name no longer says so.
    @discardableResult
    public mutating func rename(pin id: UUID, to label: String?) -> Bool {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return false }
        let wasSecret = pins[index].secretKind != nil
        pins[index].label = label.flatMap(Self.normalized(label:))
        if wasSecret && pins[index].secretKind == nil { pins[index].protection = .secret }
        return true
    }

    /// Sets whether a pin is secret. Returns `false` if `id` is not a pin or nothing changed.
    @discardableResult
    public mutating func setProtection(pin id: UUID, to protection: Pin.Protection) -> Bool {
        guard let index = pins.firstIndex(where: { $0.id == id }), pins[index].protection != protection
        else { return false }
        pins[index].protection = protection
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

    /// Whether a pin or history item with this id still exists.
    public func contains(_ id: UUID) -> Bool {
        pins.contains { $0.id == id } || history.contains { $0.id == id }
    }

    public mutating func clearHistory() {
        history.removeAll()
    }

    /// Marks a history item secret (`.secret`), visible (`.plain`) or back to detection
    /// (`.automatic`), in memory only. Returns `false` if `id` is not in history. Marking an item
    /// secret starts its ``secretLifetime`` at `now`, so an old item isn't dropped on the spot.
    @discardableResult
    public mutating func setProtection(history id: UUID, to protection: Pin.Protection, at now: Date) -> Bool {
        guard let index = history.firstIndex(where: { $0.id == id }) else { return false }
        if protection == .secret { history[index].copiedAt = now }
        let detected = SecretDetector.kind(of: history[index].text)
        history[index].secretKind =
            switch protection {
            case .automatic: detected
            case .secret: detected ?? .markedSecret
            case .plain: nil
            }
        return true
    }

    /// How long a secret stays in history before it is dropped (pins are kept).
    public static let secretLifetime: TimeInterval = 10 * 60

    /// Whether ``expireSecrets(now:)`` would remove anything. Cheap and non-mutating, so a
    /// poller can check without triggering observers.
    public func hasExpiredSecrets(now: Date) -> Bool {
        history.contains { Self.isExpiredSecret($0, now: now) }
    }

    /// Drops secrets copied more than ``secretLifetime`` ago from history.
    public mutating func expireSecrets(now: Date) {
        history.removeAll { Self.isExpiredSecret($0, now: now) }
    }

    private static func isExpiredSecret(_ item: HistoryItem, now: Date) -> Bool {
        item.secretKind != nil && now.timeIntervalSince(item.copiedAt) >= secretLifetime
    }

    /// Pins first (in pin order), then history (newest first), filtered with ``SearchQuery``
    /// against the text and, for pins, the label. Secrets match on their label and kind only,
    /// never their text, so typing in the search box can't probe a hidden value.
    public func entries(matching query: String) -> [Entry] {
        let query = SearchQuery(query)
        let pinned = pins.filter { pin in
            pin.secretKind.map { query.matches(pin.label ?? "", $0.displayName) }
                ?? query.matches(pin.text, pin.label ?? "")
        }
        let recent = history.filter { item in
            item.secretKind.map { query.matches($0.displayName) } ?? query.matches(item.text)
        }
        return pinned.map(Entry.pin) + recent.map(Entry.history)
    }

    private static func normalized(label: String) -> String? {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
