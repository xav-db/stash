import Foundation
import Testing

@testable import StashCore

/// Records invocations and answers each one with `respond`.
private final class FakeRunner: CommandRunning, @unchecked Sendable {
    let respond: @Sendable ([String]) throws -> CommandOutput
    private let lock = NSLock()
    private var _calls: [[String]] = []
    var calls: [[String]] { lock.withLock { _calls } }

    init(_ respond: @escaping @Sendable ([String]) throws -> CommandOutput) {
        self.respond = respond
    }

    convenience init(_ result: Result<CommandOutput, any Error>) {
        self.init { _ in try result.get() }
    }

    convenience init(status: Int32 = 0, stdout: String = "", stderr: String = "") {
        self.init(.success(CommandOutput(status: status, stdout: Data(stdout.utf8), stderr: Data(stderr.utf8))))
    }

    func run(_ executable: URL, arguments: [String]) async throws -> CommandOutput {
        lock.withLock { _calls.append(arguments) }
        return try respond(arguments)
    }

    /// Serves `itemJSON` for `op item get … --format=json` and `value` for everything else.
    static func item(_ itemJSON: String, value: String = "") -> FakeRunner {
        FakeRunner { arguments in
            let body = arguments.contains("--format=json") ? itemJSON : value
            return CommandOutput(status: 0, stdout: Data(body.utf8), stderr: Data())
        }
    }
}

/// A typical Login item as `op item get --format=json` prints it (concealed values omitted).
private let loginJSON = """
    {"id":"item123","title":"GitHub","category":"LOGIN","fields":[
      {"id":"username","type":"STRING","purpose":"USERNAME","label":"username","value":"octocat"},
      {"id":"password","type":"CONCEALED","purpose":"PASSWORD","label":"password"},
      {"id":"notesPlain","type":"STRING","purpose":"NOTES","label":"notesPlain"},
      {"id":"x7k2totp","type":"OTP","label":"one-time password"}
    ]}
    """

/// An imported item whose fields have generated IDs and no `purpose`.
private let importedJSON = """
    {"id":"item123","fields":[
      {"id":"abc111","type":"CONCEALED","label":"PIN"},
      {"id":"abc222","type":"EMAIL","label":"Work address","value":"me@example.com"},
      {"id":"abc333","type":"CONCEALED","label":"Password"}
    ]}
    """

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

    @Test func usernameComesFromFieldListWithoutRevealing() async throws {
        let runner = FakeRunner.item(loginJSON)
        #expect(try await client(runner).value(of: .username, for: item) == "octocat")
        #expect(runner.calls == [["item", "get", "item123", "--vault", "vault456", "--format=json"]])
    }

    @Test func passwordIsReadByResolvedFieldID() async throws {
        let runner = FakeRunner.item(loginJSON, value: " p@ss word \n")
        // Returned verbatim, including whitespace.
        #expect(try await client(runner).value(of: .password, for: item) == " p@ss word \n")
        #expect(runner.calls.last == ["read", "--no-newline", "op://vault456/item123/password"])
        #expect(!runner.calls.joined().contains("--reveal"))
    }

    @Test func importedItemFallsBackToLabelAndType() async throws {
        let password = FakeRunner.item(importedJSON, value: "secret")
        #expect(try await client(password).value(of: .password, for: item) == "secret")
        #expect(password.calls.last == ["read", "--no-newline", "op://vault456/item123/abc333"])
        #expect(try await client(.item(importedJSON)).value(of: .username, for: item) == "me@example.com")
    }

    @Test func sectionedPasswordFieldIncludesSection() async throws {
        let json = #"{"fields":[{"id":"abc333","type":"CONCEALED","label":"password","section":{"id":"sec9"}}]}"#
        let runner = FakeRunner.item(json, value: "s3cret")
        #expect(try await client(runner).value(of: .password, for: item) == "s3cret")
        #expect(runner.calls.last == ["read", "--no-newline", "op://vault456/item123/sec9/abc333"])
    }

    @Test func unusableSectionIDIsOmitted() throws {
        let field = OPItemField(
            id: "password", type: "CONCEALED", purpose: "PASSWORD", label: nil, value: nil,
            section: .init(id: "add more"))
        #expect(try OnePasswordClient.reference(to: field, in: item) == "op://vault456/item123/password")
    }

    @Test func passwordFallsBackToFirstConcealedField() async throws {
        let json = #"{"fields":[{"id":"cred","type":"CONCEALED","label":"credential"}]}"#
        let runner = FakeRunner.item(json, value: "token")
        #expect(try await client(runner).value(of: .password, for: item) == "token")
        #expect(runner.calls.last == ["read", "--no-newline", "op://vault456/item123/cred"])
    }

    @Test func oneTimePasswordUsesOTPFlagAndIsTrimmed() async throws {
        let runner = FakeRunner.item(loginJSON, value: "123456\n")
        #expect(try await client(runner).value(of: .oneTimePassword, for: item) == "123456")
        #expect(runner.calls.last == ["item", "get", "item123", "--vault", "vault456", "--otp"])
    }

    @Test(arguments: OPField.allCases)
    func missingFieldThrowsFriendlyErrorWithoutReadingSecrets(field: OPField) async {
        let runner = FakeRunner.item(#"{"id":"note"}"#)
        await #expect(throws: OnePasswordError.emptyValue(field)) {
            try await client(runner).value(of: field, for: item)
        }
        #expect(runner.calls.count == 1)
    }

    @Test(arguments: OPField.allCases)
    func emptyValueThrows(field: OPField) async {
        let json =
            #"{"fields":[{"id":"u","type":"STRING","purpose":"USERNAME","value":""},"#
            + #"{"id":"p","type":"CONCEALED","purpose":"PASSWORD"},{"id":"o","type":"OTP"}]}"#
        await #expect(throws: OnePasswordError.emptyValue(field)) {
            // Passwords are returned verbatim, so only a truly empty read counts as empty.
            try await client(.item(json, value: field == .oneTimePassword ? "\n" : "")).value(of: field, for: item)
        }
    }

    @Test func unsafeFieldIDIsRefused() async {
        let json = #"{"fields":[{"id":"a/b?attribute=otp","type":"CONCEALED","purpose":"PASSWORD"}]}"#
        let runner = FakeRunner.item(json, value: "x")
        await #expect(throws: OnePasswordError.self) { try await client(runner).value(of: .password, for: item) }
        #expect(runner.calls.count == 1)
    }

    @Test func malformedItemJSONThrows() async {
        await #expect(throws: DecodingError.self) {
            try await client(.item("nope")).value(of: .username, for: item)
        }
    }

    @Test func fieldSelectionPrefersPurpose() {
        let fields = [
            OPItemField(id: "e", type: "EMAIL", purpose: nil, label: "email", value: "a@b.c"),
            OPItemField(id: "u", type: "STRING", purpose: "USERNAME", label: "login", value: "me"),
            OPItemField(id: "c", type: "CONCEALED", purpose: nil, label: "PIN", value: nil),
            OPItemField(id: "p", type: "CONCEALED", purpose: "PASSWORD", label: "pw", value: nil),
        ]
        #expect(OnePasswordClient.usernameField(in: fields)?.id == "u")
        #expect(OnePasswordClient.passwordField(in: fields)?.id == "p")
        #expect(OnePasswordClient.usernameField(in: []) == nil)
        #expect(OnePasswordClient.passwordField(in: []) == nil)
    }

    @Test func concealedFieldIsNeverUsedAsUsername() {
        let fields = [OPItemField(id: "x", type: "CONCEALED", purpose: nil, label: "username", value: "secret")]
        #expect(OnePasswordClient.usernameField(in: fields) == nil)
    }

    @Test(arguments: [
        ("password", true), ("abc_12-Z", true), ("", false), ("a/b", false), ("a b", false),
        ("a?x", false), ("é", false),
    ])
    func referenceComponentValidation(component: String, safe: Bool) {
        #expect(OnePasswordClient.isSafeReferenceComponent(component) == safe)
    }

    @Test func invalidUTF8Throws() async {
        let runner = FakeRunner { arguments in
            let body = arguments.contains("--format=json") ? Data(loginJSON.utf8) : Data([0xFF, 0xFE])
            return CommandOutput(status: 0, stdout: body, stderr: Data())
        }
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

    @Test func timeoutEscalatesToSIGKILL() async {
        let start = ContinuousClock.now
        await #expect(throws: CommandError.timedOut) {
            try await ProcessRunner(timeout: .milliseconds(200))
                .run(URL(filePath: "/bin/sh"), arguments: ["-c", "trap '' TERM; sleep 30 & wait; sleep 30"])
        }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func cancellationTerminatesProcess() async {
        let start = ContinuousClock.now
        let task = Task { try await runner.run(URL(filePath: "/bin/sleep"), arguments: ["30"]) }
        try? await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func alreadyCancelledTaskNeverLaunches() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "stash-launch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appending(path: "launched")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await runner.run(URL(filePath: "/usr/bin/touch"), arguments: [marker.path])
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func fastExitIsNotMistakenForTimeout() async throws {
        // Generous timeout vs. an instant exit: must return the real status.
        let output = try await ProcessRunner(timeout: .seconds(5)).run(URL(filePath: "/usr/bin/true"), arguments: [])
        #expect(output.status == 0)
    }

    @Test func launchFailureThrows() async {
        await #expect(throws: (any Error).self) {
            try await runner.run(URL(filePath: "/nonexistent/op"), arguments: [])
        }
    }
}
