/// Keyboard selection over a list whose length changes as the user types.
///
/// Invariant: `index` is `nil` exactly when `count == 0`, otherwise `0..<count` contains it.
///
/// ```swift
/// var cursor = ListCursor(count: 3)
/// cursor.move(by: -1)
/// assert(cursor.index == 0)
/// cursor.move(by: 10)
/// assert(cursor.index == 2)
/// cursor.reset(count: 0)
/// assert(cursor.index == nil)
/// ```
public struct ListCursor: Equatable, Sendable {
    public private(set) var count: Int
    public private(set) var index: Int?

    public init(count: Int) {
        precondition(count >= 0)
        self.count = count
        self.index = count > 0 ? 0 : nil
    }

    /// Moves the selection, clamping at both ends.
    public mutating func move(by offset: Int) {
        guard let index else { return }
        self.index = min(max(index + offset, 0), count - 1)
    }

    /// Selects a specific row if it exists. Returns whether it did.
    @discardableResult
    public mutating func select(_ row: Int) -> Bool {
        guard (0..<count).contains(row) else { return false }
        index = row
        return true
    }

    /// Re-targets to a new list length, selecting the first row (typing refines the
    /// results, so the best match is the right default).
    public mutating func reset(count: Int) {
        self = ListCursor(count: count)
    }

    /// Keeps the selection on the same row where possible after a removal or reload.
    public mutating func resize(count: Int) {
        precondition(count >= 0)
        self.count = count
        guard count > 0 else {
            index = nil
            return
        }
        index = min(index ?? 0, count - 1)
    }
}
