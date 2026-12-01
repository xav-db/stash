import Foundation
import Testing

@testable import StashCore

/// Records invocations and replays a canned result.
private final class FakeRunner: CommandRunning, @unchecked Sendable {
    let result: Result<CommandOutput, any Error>
    private let lock = NSLock()
    private var _calls: [[String]] = []
    var calls: [[String]] { lock.withLock { _calls } }

    init(_ result: Result<CommandOutput, any Error>) {
        self.result = result
    }

    convenience init(status: Int32 = 0, stdout: String = "", stderr: String = "") {
        self.init(.success(CommandOutput(status: status, stdout: Data(stdout.utf8), stderr: Data(stderr.utf8))))
    }

    func run(_ executable: URL, arguments: [String]) async throws -> CommandOutput {
        lock.withLock { _calls.append(arguments) }
        return try result.get()
    }
}

private let item = OPItem(
    id: "item123", title: "GitHub", category: "LOGIN",
    vault: .init(id: "vault456", name: "Work"), subtitle: "octocat",
    urls: [.init(href: "https://github.com")])

private func client(_ runner: FakeRunner) -> OnePasswordClient {
    OnePasswordClient(executable: URL(filePath: "/usr/bin/false"), runner: runner)
}

@Suite struct OnePasswordClientTests {
    @Test func listDecodesAndSortsItems() async throws {
        let json = """
            [
              {"id":"b","title":"zeta","category":"LOGIN","vault":{"id":"v","name":"Personal"},
               "additional_information":"me@example.com","urls":[{"href":"https://z.example","primary":true}],
               "version":3,"created_at":"2024-01-01T00:00:00Z"},
              {"id":"a","title":"Alpha","category":"PASSWORD","vault":{"id":"v","name":"Personal"}}
            ]
            """
        let runner = FakeRunner(stdout: json)
        let items = try await client(runner).listItems()
        #expect(items.map(\.id) == ["a", "b"])
        #expect(items[0].subtitle == nil)
        #expect(items[0].urls.isEmpty)
        #expect(items[1].subtitle == "me@example.com")
        #expect(items[1].urls.map(\.href) == ["https://z.example"])
        #expect(runner.calls == [["item", "list", "--format=json"]])
    }

    @Test func listThrowsOnMalformedJSON() async {
        await #expect(throws: DecodingError.self) { try await client(FakeRunner(stdout: "nope")).listItems() }
    }

    @Test(arguments: [
        (OPField.password, ["read", "--no-newline", "op://vault456/item123/password"]),
        (OPField.username, ["read", "--no-newline", "op://vault456/item123/username"]),
        (OPField.oneTimePassword, ["item", "get", "item123", "--vault", "vault456", "--otp"]),
    ])
    func fieldArgumentsUseOpaqueIDs(field: OPField, expected: [String]) async throws {
        let runner = FakeRunner(stdout: "value")
        _ = try await client(runner).value(of: field, for: item)
        #expect(runner.calls == [expected])
    }

    @Test func passwordIsReturnedVerbatimIncludingWhitespace() async throws {
        let value = try await client(FakeRunner(stdout: " p@ss word \n")).value(of: .password, for: item)
        #expect(value == " p@ss word \n")
    }

    @Test func oneTimePasswordIsTrimmed() async throws {
        let value = try await client(FakeRunner(stdout: "123456\n")).value(of: .oneTimePassword, for: item)
        #expect(value == "123456")
    }

    @Test(arguments: OPField.allCases)
    func emptyValueThrows(field: OPField) async {
        let empty = field == .oneTimePassword ? "\n" : ""
        await #expect(throws: OnePasswordError.emptyValue(field)) {
            try await client(FakeRunner(stdout: empty)).value(of: field, for: item)
        }
    }

    @Test func invalidUTF8Throws() async {
        let runner = FakeRunner(.success(CommandOutput(status: 0, stdout: Data([0xFF, 0xFE]), stderr: Data())))
        await #expect(throws: OnePasswordError.emptyValue(.password)) {
            try await client(runner).value(of: .password, for: item)
        }
    }

    @Test func nonZeroExitSurfacesCleanedStderr() async {
        let stderr = "[ERROR] 2026/12/01 15:38:48 connecting to desktop app: nope\nsecond line\n"
        await #expect(throws: OnePasswordError.commandFailed("connecting to desktop app: nope\nsecond line")) {
            try await client(FakeRunner(status: 1, stderr: stderr)).listItems()
        }
    }

    @Test func timeoutMapsToOnePasswordError() async {
        await #expect(throws: OnePasswordError.timedOut) {
            try await client(FakeRunner(.failure(CommandError.timedOut))).listItems()
        }
    }

    @Test func otherRunnerErrorsPropagate() async {
        await #expect(throws: CocoaError.self) {
            try await client(FakeRunner(.failure(CocoaError(.fileNoSuchFile)))).listItems()
        }
    }

    @Test func locatePicksFirstExecutable() {
        #expect(OnePasswordClient.locate(candidates: ["/a", "/b"], isExecutable: { $0 == "/b" })?.path == "/b")
        #expect(OnePasswordClient.locate(candidates: ["/a"], isExecutable: { _ in false }) == nil)
    }

    @Test func errorDescriptionsAreUserFacing() {
        #expect(OnePasswordError.cliNotFound.errorDescription?.contains("brew install 1password-cli") == true)
        #expect(OnePasswordError.commandFailed("").errorDescription == "1Password CLI failed.")
        #expect(OnePasswordError.commandFailed("boom").errorDescription == "boom")
        #expect(OnePasswordError.emptyValue(.oneTimePassword).errorDescription == "This item has no one-time code.")
        #expect(OnePasswordError.timedOut.errorDescription?.contains("in time") == true)
    }
}

@Suite struct OPItemTests {
    @Test func matchesTitleVaultSubtitleAndURLs() {
        #expect(item.matches(SearchQuery("git")))
        #expect(item.matches(SearchQuery("work octo")))
        #expect(item.matches(SearchQuery("github.com")))
        #expect(!item.matches(SearchQuery("personal")))
    }

    @Test func fieldMetadata() {
        #expect(OPField.allCases.map(\.displayName) == ["Password", "Username", "One-time code"])
        #expect(OPField.allCases.map(\.isSecret) == [true, false, true])
    }
}

@Suite struct ProcessRunnerTests {
    let runner = ProcessRunner(timeout: .seconds(10))

    @Test func capturesStdoutStderrAndStatus() async throws {
        let output = try await runner.run(
            URL(filePath: "/bin/sh"), arguments: ["-c", "printf out; printf err >&2; exit 3"])
        #expect(output == CommandOutput(status: 3, stdout: Data("out".utf8), stderr: Data("err".utf8)))
    }

    @Test func argumentsAreNotShellInterpreted() async throws {
        let output = try await runner.run(URL(filePath: "/bin/echo"), arguments: ["$HOME", "; rm -rf /"])
        #expect(String(decoding: output.stdout, as: UTF8.self) == "$HOME ; rm -rf /\n")
    }

    @Test func largeOutputOnBothPipesDoesNotDeadlock() async throws {
        let output = try await runner.run(
            URL(filePath: "/bin/sh"),
            arguments: ["-c", "head -c 1000000 /dev/zero; head -c 1000000 /dev/zero >&2"])
        #expect(output.stdout.count == 1_000_000)
        #expect(output.stderr.count == 1_000_000)
    }

    @Test func stdinIsClosed() async throws {
        let output = try await runner.run(URL(filePath: "/bin/cat"), arguments: [])
        #expect(output.status == 0)
        #expect(output.stdout.isEmpty)
    }

    @Test func timesOut() async {
        await #expect(throws: CommandError.timedOut) {
            try await ProcessRunner(timeout: .milliseconds(200)).run(URL(filePath: "/bin/sleep"), arguments: ["5"])
        }
    }

    @Test func launchFailureThrows() async {
        await #expect(throws: (any Error).self) {
            try await runner.run(URL(filePath: "/nonexistent/op"), arguments: [])
        }
    }
}
