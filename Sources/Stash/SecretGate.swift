import AppKit
import LocalAuthentication

/// Asks for Touch ID (or the login password) before a secret is pasted, copied or revealed.
///
/// Contract:
/// - ``authorize(_:)`` returns `true` only after a successful system authentication, or within
///   the grace period of the last one when ``Preferences/secretUnlock`` allows it, or when the
///   user has turned the check off.
/// - The grace period ends early when the screen locks, the display sleeps, the Mac sleeps or
///   the user switches accounts, so walking away always re-arms it.
/// - Uses `.deviceOwnerAuthentication`: Touch ID where available (including a paired Apple
///   Watch), otherwise the login password, so Macs without Touch ID and closed-lid setups work.
@MainActor
final class SecretGate {
    static let gracePeriod: Duration = .seconds(5 * 60)

    private var unlockedUntil: ContinuousClock.Instant?
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let events: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (distributed, Notification.Name("com.apple.screenIsLocked")),
        ]
        observers = events.map { center, name in
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            }
            return (center, token)
        }
    }

    isolated deinit {
        for (center, token) in observers { center.removeObserver(token) }
    }

    /// Forgets the last authentication.
    func lock() {
        unlockedUntil = nil
    }

    /// - Parameter reason: Completes "“Stash” is trying to …" in the system prompt,
    ///   e.g. "paste a GitHub token".
    func authorize(_ reason: String) async -> Bool {
        switch Preferences.secretUnlock {
        case .never:
            return true
        case .fiveMinutes:
            if let unlockedUntil, ContinuousClock.now < unlockedUntil { return true }
        case .everyTime:
            break
        }
        let context = LAContext()
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else {
                return false
            }
        } catch {
            // Cancelled, failed, or no way to authenticate: never fall through to the secret.
            return false
        }
        unlockedUntil = ContinuousClock.now + Self.gracePeriod
        return true
    }
}
