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

    enum Outcome: Equatable {
        case allowed
        /// Cancelled or failed by the user.
        case denied
        /// Authentication couldn't run (e.g. no login password set); the message says why.
        case unavailable(String)
    }

    private var unlockedUntil: ContinuousClock.Instant?
    /// The prompt in flight, so ``cancel()`` can take it down.
    private var context: LAContext?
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

    /// Dismisses a prompt that is still up; its ``authorize(_:always:)`` returns `.denied`.
    func cancel() {
        context?.invalidate()
        context = nil
    }

    /// - Parameters:
    ///   - reason: Completes "“Stash” is trying to …" in the system prompt, e.g. "paste a GitHub token".
    ///   - always: Prompt even if the preference or grace period would allow it (for weakening
    ///     the preference itself).
    func authorize(_ reason: String, always: Bool = false) async -> Outcome {
        let setting = Preferences.secretUnlock
        if !always {
            switch setting {
            case .never:
                return .allowed
            case .fiveMinutes:
                if let unlockedUntil, ContinuousClock.now < unlockedUntil { return .allowed }
            case .everyTime:
                break
            }
        }
        cancel()
        let context = LAContext()
        self.context = context
        defer { if self.context === context { self.context = nil } }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else {
                return .denied
            }
        } catch let error as LAError
            where [.userCancel, .appCancel, .systemCancel, .authenticationFailed, .userFallback].contains(error.code)
        {
            return .denied
        } catch {
            // Never fall through to the secret.
            return .unavailable("Can't ask for Touch ID or your password: \(error.localizedDescription)")
        }
        if setting == .fiveMinutes { unlockedUntil = ContinuousClock.now + Self.gracePeriod }
        return .allowed
    }
}
