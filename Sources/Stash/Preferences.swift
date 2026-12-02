import Foundation
import StashCore

/// UserDefaults keys and defaults. Views bind with `@AppStorage(Preferences.Key...)`.
enum Preferences {
    enum Key {
        static let historyLimit = "historyLimit"
        static let autoPaste = "autoPaste"
        static let secretClearSeconds = "secretClearSeconds"
        static let opPath = "opPath"
        static let copyCodeAfterPassword = "copyCodeAfterPassword"
        static let onePasswordRecents = "onePasswordRecentItemIDs"
        static let secretUnlock = "secretUnlock"
    }

    /// When to ask for Touch ID before pasting or revealing a secret from history or pins.
    enum SecretUnlock: String, CaseIterable, Identifiable {
        case everyTime
        case fiveMinutes
        case never

        var id: Self { self }

        var title: String {
            switch self {
            case .everyTime: "Every time"
            case .fiveMinutes: "Once every 5 minutes"
            case .never: "Never"
            }
        }
    }

    static let historyLimitRange = 10...1000
    static let secretClearRange = 5...300

    static func register() {
        UserDefaults.standard.register(defaults: [
            Key.historyLimit: 200,
            Key.autoPaste: true,
            Key.secretClearSeconds: 30,
            Key.opPath: "",
            Key.copyCodeAfterPassword: true,
            Key.secretUnlock: SecretUnlock.fiveMinutes.rawValue,
        ])
    }

    static var historyLimit: Int {
        UserDefaults.standard.integer(forKey: Key.historyLimit).clamped(to: historyLimitRange)
    }

    static var autoPaste: Bool {
        UserDefaults.standard.bool(forKey: Key.autoPaste)
    }

    static var secretClearDelay: Duration {
        .seconds(UserDefaults.standard.integer(forKey: Key.secretClearSeconds).clamped(to: secretClearRange))
    }

    static var secretUnlock: SecretUnlock {
        UserDefaults.standard.string(forKey: Key.secretUnlock).flatMap(SecretUnlock.init(rawValue:)) ?? .fiveMinutes
    }

    static var copyCodeAfterPassword: Bool {
        UserDefaults.standard.bool(forKey: Key.copyCodeAfterPassword)
    }

    /// Recently used 1Password item IDs (IDs only; no titles or secrets).
    static var onePasswordRecents: RecentItems {
        get { RecentItems(ids: UserDefaults.standard.stringArray(forKey: Key.onePasswordRecents) ?? []) }
        set { UserDefaults.standard.set(newValue.ids, forKey: Key.onePasswordRecents) }
    }

    /// A user-specified `op` path, or `nil` to auto-detect.
    static var opPath: String? {
        let path = UserDefaults.standard.string(forKey: Key.opPath)?.trimmingCharacters(in: .whitespaces) ?? ""
        return path.isEmpty ? nil : path
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
