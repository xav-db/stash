import Testing

@testable import StashCore

@Suite struct OnePasswordIssueTests {
    /// Real `op` 2.x stderr after Stash's cleanup of the `[ERROR] date time` prefix.
    static let integrationOff =
        "connecting to desktop app: 1Password CLI couldn't connect to the 1Password desktop app. "
        + "To fix this, update the 1Password app to the latest version and restart the app."

    @Test func missingCLIDependsOnWhetherTheAppIsInstalled() {
        #expect(OnePasswordIssue(error: .cliNotFound, appInstalled: true) == .cliNotInstalled)
        #expect(OnePasswordIssue(error: .cliNotFound, appInstalled: false) == .appNotInstalled)
    }

    @Test func missingAppWinsOverAnyCommandError() {
        #expect(OnePasswordIssue(error: .commandFailed(Self.integrationOff), appInstalled: false) == .appNotInstalled)
    }

    @Test func desktopAppUnreachable() {
        #expect(
            OnePasswordIssue(error: .commandFailed(Self.integrationOff), appInstalled: true) == .integrationUnavailable)
    }

    @Test(arguments: [
        "authorization prompt dismissed, please try again",
        "connecting to desktop app: authorization denied",
        "Authorization timeout",
        "authorization was declined by the user",
    ])
    func accessDenied(message: String) {
        #expect(OnePasswordIssue(error: .commandFailed(message), appInstalled: true) == .accessDenied)
    }

    @Test(arguments: ["No accounts configured for use with 1Password CLI.", "account is not signed in"])
    func notSignedIn(message: String) {
        #expect(OnePasswordIssue(error: .commandFailed(message), appInstalled: true) == .notSignedIn)
    }

    @Test func timeoutAndOtherErrors() {
        #expect(OnePasswordIssue(error: .timedOut, appInstalled: true) == .timedOut)
        #expect(OnePasswordIssue(error: .commandFailed("boom"), appInstalled: true) == .other("boom"))
        #expect(OnePasswordIssue(error: .commandFailed(""), appInstalled: true) == .other("1Password CLI failed."))
        #expect(
            OnePasswordIssue(error: .missingField(.username), appInstalled: true)
                == .other("This item has no username."))
    }

    @Test func everyIssueHasATitleAndSteps() {
        let issues: [OnePasswordIssue] = [
            .appNotInstalled, .cliNotInstalled, .integrationUnavailable, .accessDenied, .notSignedIn, .timedOut,
            .other("x"), .untrustedCLI("/tmp/op"),
        ]
        #expect(issues.allSatisfy { !$0.title.isEmpty && !$0.steps.isEmpty })
        #expect(Set(issues.map(\.title)).count == issues.count)
        #expect(OnePasswordIssue.cliNotInstalled.steps.joined().contains("brew install 1password-cli"))
    }

    @Test func untrustedCLI() {
        let issue = OnePasswordIssue(error: .untrustedCLI("/tmp/op"), appInstalled: true)
        #expect(issue == .untrustedCLI("/tmp/op"))
        #expect(issue.steps.joined().contains("/tmp/op"))
        #expect(issue.steps.joined().contains("brew reinstall --cask 1password-cli"))
        #expect(
            OnePasswordError.untrustedCLI("/tmp/op").errorDescription?.contains("isn't signed by 1Password") == true)
    }
}
