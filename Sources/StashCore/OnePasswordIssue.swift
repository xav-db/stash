/// Why 1Password can't be used right now, phrased as something the user can fix.
///
/// Built from what Stash can observe: whether the 1Password app and `op` CLI are installed,
/// and the error `op` reported. Pure, so every mapping is unit-tested.
///
/// ```swift
/// let issue = OnePasswordIssue(error: .cliNotFound, appInstalled: true)
/// assert(issue == .cliNotInstalled)
/// ```
public enum OnePasswordIssue: Equatable, Sendable {
    /// The 1Password desktop app isn't installed; the CLI integration needs it.
    case appNotInstalled
    /// The `op` command-line tool isn't installed (or not where Stash looks).
    case cliNotInstalled
    /// The `op` found isn't signed by 1Password; carries its path.
    case untrustedCLI(String)
    /// `op` couldn't reach the desktop app: it isn't running, or CLI integration is off.
    case integrationUnavailable
    /// The user declined (or didn't answer) 1Password's prompt to let Stash use the CLI.
    case accessDenied
    /// 1Password has no account signed in for the CLI to use.
    case notSignedIn
    /// 1Password didn't answer in time (usually an unanswered unlock prompt).
    case timedOut
    /// Anything else; carries `op`'s cleaned-up message.
    case other(String)

    public init(error: OnePasswordError, appInstalled: Bool) {
        switch error {
        case .cliNotFound:
            self = appInstalled ? .cliNotInstalled : .appNotInstalled
        case .timedOut:
            self = .timedOut
        case .untrustedCLI(let path):
            self = .untrustedCLI(path)
        case .missingField, .emptyField:
            self = .other(error.errorDescription ?? "")
        case .commandFailed(let message):
            let text = message.lowercased()
            if !appInstalled {
                self = .appNotInstalled
            } else if text.contains("authorization")
                && ["dismissed", "denied", "declined", "rejected", "timeout", "timed out"].contains(
                    where: text.contains)
            {
                self = .accessDenied
            } else if text.contains("connect to the 1password desktop app")
                || text.contains("connecting to desktop app")
            {
                self = .integrationUnavailable
            } else if text.contains("no accounts configured") || text.contains("not signed in")
                || text.contains("account is not signed in")
            {
                self = .notSignedIn
            } else {
                self = .other(message.isEmpty ? "1Password CLI failed." : message)
            }
        }
    }

    public var title: String {
        switch self {
        case .appNotInstalled: "Install 1Password"
        case .cliNotInstalled: "Install the 1Password CLI"
        case .untrustedCLI: "This 1Password CLI isn't from 1Password"
        case .integrationUnavailable: "Connect 1Password to Stash"
        case .accessDenied: "Stash wasn't allowed to use 1Password"
        case .notSignedIn: "Sign in to 1Password"
        case .timedOut: "1Password didn't respond"
        case .other: "1Password unavailable"
        }
    }

    /// Short, ordered instructions; each line is one step.
    public var steps: [String] {
        switch self {
        case .appNotInstalled:
            [
                "Install the 1Password app for Mac and sign in.",
                "Then install the 1Password CLI and turn on CLI integration.",
            ]
        case .cliNotInstalled:
            ["Install it with Homebrew: brew install 1password-cli", "Or download it from 1Password's developer site."]
        case .untrustedCLI(let path):
            [
                "\(path) isn't signed by 1Password, so Stash won't run it.",
                "Reinstall the CLI: brew reinstall --cask 1password-cli",
                "If you set a custom op path in Stash Settings, clear it.",
            ]
        case .integrationUnavailable:
            [
                "Open 1Password and unlock it.",
                "Go to Settings › Developer and turn on “Integrate with 1Password CLI”.",
                "Try again, then choose Authorize when 1Password asks about Stash.",
            ]
        case .accessDenied:
            ["Try again and choose Authorize when 1Password asks to allow Stash."]
        case .notSignedIn:
            ["Open 1Password and sign in to your account, then try again."]
        case .timedOut:
            ["Unlock 1Password (Touch ID or password) when it asks, then try again."]
        case .other(let message):
            [message]
        }
    }
}
