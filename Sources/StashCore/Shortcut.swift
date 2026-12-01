/// A global keyboard shortcut.
///
/// Invalid shortcuts are rejected by the initialiser and decoder, so they can't exist:
/// - It must include ⌘ or ⌃. Plain, ⇧-only and ⌥-only combos type characters (é, ø, …), and
///   macOS refuses ⌥-only global hotkeys.
/// - It can't be bare ⌘X/⌘C/⌘V/⌘A/⌘Z, which every app needs. Stash pastes by sending ⌘V,
///   so binding it would re-trigger Stash instead of pasting.
///
/// ```swift
/// let shortcut = Shortcut(keyCode: 9, modifiers: [.command, .option], key: "V")!
/// assert(shortcut.displayString == "⌥⌘V")
/// assert(Shortcut(keyCode: 9, modifiers: [.option], key: "V") == nil)
/// assert(Shortcut(keyCode: 9, modifiers: [.command], key: "V") == nil)
/// ```
public struct Shortcut: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    /// Layout-independent virtual key code (`kVK_*`).
    public let keyCode: UInt32
    public let modifiers: Modifiers
    /// Human-readable key name captured when recorded, e.g. "V", "F5", "Space".
    public let key: String

    /// kVK_ANSI_A, Z, X, C, V: the standard editing keys by physical position…
    static let reservedCommandKeys: Set<UInt32> = [0, 6, 7, 8, 9]
    /// …and by the letter they type on the user's layout (Dvorak, AZERTY, …).
    static let reservedCommandLetters: Set<String> = ["A", "C", "V", "X", "Z"]

    public init?(keyCode: UInt32, modifiers: Modifiers, key: String) {
        let isReservedEditingKey =
            modifiers == [.command]
            && (Self.reservedCommandKeys.contains(keyCode) || Self.reservedCommandLetters.contains(key.uppercased()))
        guard !modifiers.isDisjoint(with: [.command, .control]), !key.isEmpty, !isReservedEditingKey else {
            return nil
        }
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keyCode = try container.decode(UInt32.self, forKey: .keyCode)
        let modifiers = try container.decode(Modifiers.self, forKey: .modifiers)
        let key = try container.decode(String.self, forKey: .key)
        guard let shortcut = Shortcut(keyCode: keyCode, modifiers: modifiers, key: key) else {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "Shortcut needs ⌘ or ⌃, a key, and can't be a standard editing shortcut"))
        }
        self = shortcut
    }

    /// Two shortcuts are the same when they are the same physical combination; `key` is only
    /// a display name and can differ for the same key (e.g. after a layout switch).
    public static func == (lhs: Shortcut, rhs: Shortcut) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers)
    }

    /// Standard macOS ordering: ⌃⌥⇧⌘ then the key.
    public var displayString: String {
        let symbols: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }

    /// Carbon `EventModifiers` bits for `RegisterEventHotKey`
    /// (cmdKey = 256, shiftKey = 512, optionKey = 2048, controlKey = 4096).
    public var carbonModifiers: UInt32 {
        let bits: [(Modifiers, UInt32)] = [(.command, 256), (.shift, 512), (.option, 2048), (.control, 4096)]
        return bits.filter { modifiers.contains($0.0) }.reduce(0) { $0 | $1.1 }
    }
}

/// Everything Stash binds to a global shortcut.
public enum HotkeyAction: String, CaseIterable, Sendable {
    case showClipboard
    case showOnePassword
    case pinClipboard

    public var title: String {
        switch self {
        case .showClipboard: "Clipboard history"
        case .showOnePassword: "1Password"
        case .pinClipboard: "Pin current clipboard"
        }
    }

    /// ⌥⌘V, ⌥⌘P and ⌥⇧⌘S.
    public var defaultShortcut: Shortcut {
        switch self {
        case .showClipboard: Shortcut(keyCode: 9, modifiers: [.command, .option], key: "V")!
        case .showOnePassword: Shortcut(keyCode: 35, modifiers: [.command, .option], key: "P")!
        case .pinClipboard: Shortcut(keyCode: 1, modifiers: [.command, .option, .shift], key: "S")!
        }
    }
}
