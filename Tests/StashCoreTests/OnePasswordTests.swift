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

    @Test func usernameIsResolvedFromFieldListAndReadThroughOp() async throws {
        let runner = FakeRunner.item(loginJSON, value: "octocat")
        #expect(try await client(runner).value(of: .username, for: item) == "octocat")
        #expect(
            runner.calls == [
                ["item", "get", "item123", "--vault", "vault456", "--format=json"],
                ["read", "--no-newline", "op://vault456/item123/username"],
            ])
        #expect(!runner.calls.joined().contains("--reveal"))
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
        let username = FakeRunner.item(importedJSON, value: "me@example.com")
        #expect(try await client(username).value(of: .username, for: item) == "me@example.com")
        #expect(username.calls.last == ["read", "--no-newline", "op://vault456/item123/abc222"])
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

    @Test func oneTimePasswordReadsOTPAttributeAndIsTrimmed() async throws {
        let runner = FakeRunner.item(loginJSON, value: "123456\n")
        #expect(try await client(runner).value(of: .oneTimePassword, for: item) == "123456")
        #expect(runner.calls.last == ["read", "--no-newline", "op://vault456/item123/x7k2totp?attribute=otp"])
    }

    @Test(arguments: OPQuickField.allCases)
    func missingFieldThrowsFriendlyErrorWithoutReadingSecrets(field: OPQuickField) async {
        let runner = FakeRunner.item(#"{"id":"note"}"#)
        await #expect(throws: OnePasswordError.missingField(field)) {
            try await client(runner).value(of: field, for: item)
        }
        #expect(runner.calls.count == 1)
    }

    static let emptyCases: [(OPQuickField, String)] = [
        (.username, "Username"), (.password, "Password"), (.oneTimePassword, "Authenticator"),
    ]

    @Test(arguments: emptyCases)
    func emptyValueThrows(field: OPQuickField, label: String) async {
        let json =
            #"{"fields":[{"id":"u","type":"STRING","purpose":"USERNAME","value":""},"#
            + #"{"id":"p","type":"CONCEALED","purpose":"PASSWORD"},{"id":"o","type":"OTP","label":"Authenticator"}]}"#
        await #expect(throws: OnePasswordError.emptyField(label)) {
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

    @Test func quickFieldResolutionPrefersPurpose() {
        let fields = [
            OPItemField(id: "e", type: "EMAIL", label: "email", value: "a@b.c"),
            OPItemField(id: "u", type: "STRING", purpose: "USERNAME", label: "login", value: "me"),
            OPItemField(id: "c", type: "CONCEALED", label: "PIN"),
            OPItemField(id: "p", type: "CONCEALED", purpose: "PASSWORD", label: "pw"),
            OPItemField(id: "t1", type: "OTP"),
            OPItemField(id: "t2", type: "OTP"),
        ]
        #expect(OPQuickField.username.resolve(in: fields)?.id == "u")
        #expect(OPQuickField.password.resolve(in: fields)?.id == "p")
        #expect(OPQuickField.oneTimePassword.resolve(in: fields)?.id == "t1")
        #expect(OPQuickField.allCases.allSatisfy { $0.resolve(in: []) == nil })
    }

    @Test func availableActionsFollowTheItemsFields() {
        let login = [
            OPItemField(id: "u", type: "STRING", purpose: "USERNAME", value: "me"),
            OPItemField(id: "p", type: "CONCEALED", purpose: "PASSWORD"),
            OPItemField(id: "t", type: "OTP"),
        ]
        #expect(OPQuickField.available(in: login) == [.password, .username, .oneTimePassword])
        // A Secure Note: notes only.
        #expect(OPQuickField.available(in: [OPItemField(id: "n", type: "STRING", purpose: "NOTES")]).isEmpty)
        #expect(OPQuickField.available(in: []).isEmpty)
        // Present but known empty counts as unavailable.
        let emptyUsername = [OPItemField(id: "u", type: "STRING", purpose: "USERNAME", value: "")] + login.dropFirst()
        #expect(OPQuickField.available(in: emptyUsername) == [.password, .oneTimePassword])
    }

    @Test func concealedFieldIsNeverUsedAsUsername() {
        let fields = [OPItemField(id: "x", type: "CONCEALED", label: "username", value: "secret")]
        #expect(OPQuickField.username.resolve(in: fields) == nil)
    }

    // MARK: Any field

    @Test func fieldsAreDecodedInOrderAndExposed() async throws {
        let fields = try await client(.item(loginJSON)).fields(of: item)
        #expect(fields.map(\.id) == ["username", "password", "notesPlain", "x7k2totp"])
        #expect(fields.map(\.isSecret) == [false, true, true, true])
    }

    @Test func structuredValuesDoNotBreakDecoding() async throws {
        let json = """
            {"fields":[
              {"id":"addr","type":"ADDRESS","label":"address","value":{"street":"1 Main St","city":"X"}},
              {"id":"key","type":"CONCEALED","label":"API key","section":{"id":"s1","label":"Prod"}},
              {"id":"bare"}
            ]}
            """
        let fields = try await client(.item(json)).fields(of: item)
        #expect(fields.map(\.id) == ["addr", "key", "bare"])
        #expect(fields[0].value == nil)
        #expect(fields[1].section == .init(id: "s1", label: "Prod"))
        #expect(fields[2].type == "")
        #expect(fields[2].isSecret)
    }

    @Test func displayedValueIsStillReadThroughOpSoLockApplies() async throws {
        let runner = FakeRunner.item("", value: "https://fresh.example")
        let field = OPItemField(id: "url", type: "URL", label: "website", value: "https://cached.example")
        #expect(try await client(runner).value(of: field, in: item) == "https://fresh.example")
        #expect(runner.calls == [["read", "--no-newline", "op://vault456/item123/url"]])
    }

    @Test func realisticItemJSONNeverRetainsSecretValues() async throws {
        // Shape of `op item get --format=json` (op 2.x): concealed values and TOTP seeds are
        // present in the JSON even without --reveal.
        let json = """
            {"id":"item123","title":"GitHub","category":"LOGIN","vault":{"id":"vault456","name":"Work"},
             "fields":[
              {"id":"username","type":"STRING","purpose":"USERNAME","label":"username","value":"octocat",
               "reference":"op://Work/GitHub/username"},
              {"id":"password","type":"CONCEALED","purpose":"PASSWORD","label":"password","value":"hunter2",
               "entropy":42.1,"password_details":{"strength":"FAIR"},"reference":"op://Work/GitHub/password"},
              {"id":"notesPlain","type":"STRING","purpose":"NOTES","label":"notesPlain","value":"recovery: 1234"},
              {"id":"TOTP_abc","section":{"id":"add more"},"type":"OTP","label":"one-time password",
               "value":"otpauth://totp/x?secret=JBSWY3DPEHPK3PXP","totp":"123456"},
              {"id":"pin","type":"CONCEALED","label":"PIN","value":""}
             ]}
            """
        let fields = try await client(.item(json)).fields(of: item)
        #expect(fields.filter(\.isSecret).allSatisfy { $0.value == nil })
        #expect(fields.first?.value == "octocat")
        #expect(fields.map(\.isListable) == [true, true, true, true, false])
        let otp = FakeRunner.item(json, value: "987654\n")
        #expect(try await client(otp).value(of: .oneTimePassword, for: item) == "987654")
        #expect(otp.calls.last == ["read", "--no-newline", "op://vault456/item123/TOTP_abc?attribute=otp"])
    }

    @Test func nonSecretWithoutValueIsRead() async throws {
        let runner = FakeRunner.item("", value: "1 Main St")
        let field = OPItemField(id: "addr", type: "ADDRESS", label: "address")
        #expect(try await client(runner).value(of: field, in: item) == "1 Main St")
        #expect(runner.calls == [["read", "--no-newline", "op://vault456/item123/addr"]])
    }

    @Test func secretFieldIsReadEvenIfListHasAValue() async throws {
        let runner = FakeRunner.item("", value: "fresh")
        let field = OPItemField(id: "k", type: "CONCEALED", label: "API key", value: "stale", section: .init(id: "s1"))
        #expect(try await client(runner).value(of: field, in: item) == "fresh")
        #expect(runner.calls == [["read", "--no-newline", "op://vault456/item123/s1/k"]])
    }

    @Test func specificOTPFieldUsesItsOwnReference() async throws {
        let runner = FakeRunner.item("", value: " 654321\n")
        let field = OPItemField(id: "t2", type: "OTP", label: "Backup", section: .init(id: "sec"))
        #expect(try await client(runner).value(of: field, in: item) == "654321")
        #expect(runner.calls == [["read", "--no-newline", "op://vault456/item123/sec/t2?attribute=otp"]])
    }

    @Test func quickActionUsesProvidedFieldsWithoutRefetching() async throws {
        let runner = FakeRunner.item("", value: "pw")
        let fields = [OPItemField(id: "p", type: "CONCEALED", purpose: "PASSWORD")]
        #expect(try await client(runner).value(of: .password, in: item, fields: fields) == "pw")
        #expect(runner.calls == [["read", "--no-newline", "op://vault456/item123/p"]])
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
        await #expect(throws: OnePasswordError.emptyField("password")) {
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
        #expect(OnePasswordError.missingField(.oneTimePassword).errorDescription == "This item has no one-time code.")
        #expect(OnePasswordError.emptyField("API key").errorDescription == "“API key” is empty.")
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

    @Test func quickFieldNames() {
        #expect(OPQuickField.allCases.map(\.displayName) == ["Password", "Username", "One-time code"])
    }
}

@Suite struct OPItemFieldTests {
    static let secretCases: [(String, String?, Bool)] = [
        ("CONCEALED", nil, true), ("CREDIT_CARD_NUMBER", nil, true), ("SSHKEY", nil, true), ("OTP", nil, true),
        ("STRING", "PASSWORD", true), ("STRING", "NOTES", true), ("", nil, true), ("SOME_FUTURE_TYPE", nil, true),
        ("STRING", nil, false), ("STRING", "USERNAME", false), ("EMAIL", nil, false), ("URL", nil, false),
        ("PHONE", nil, false), ("DATE", nil, false), ("MONTH_YEAR", nil, false), ("MENU", nil, false),
        ("ADDRESS", nil, false),
    ]

    @Test(arguments: secretCases)
    func secretClassification(type: String, purpose: String?, secret: Bool) {
        #expect(OPItemField(id: "f", type: type, purpose: purpose).isSecret == secret)
    }

    @Test func displayLabelFallbacks() {
        #expect(
            OPItemField(id: "notesPlain", type: "STRING", purpose: "NOTES", label: "notesPlain").displayLabel == "Notes"
        )
        #expect(OPItemField(id: "f", type: "STRING", label: "  API URL ").displayLabel == "API URL")
        #expect(OPItemField(id: "u", type: "STRING", purpose: "USERNAME", label: " ").displayLabel == "Username")
        #expect(OPItemField(id: "p", type: "CONCEALED", purpose: "PASSWORD").displayLabel == "Password")
        #expect(OPItemField(id: "raw_id", type: "STRING").displayLabel == "raw_id")
    }

    @Test func listableFields() {
        #expect(OPItemField(id: "s", type: "CONCEALED").isListable)
        #expect(OPItemField(id: "v", type: "STRING", value: "x").isListable)
        #expect(OPItemField(id: "addr", type: "ADDRESS").isListable)  // structured, value unknown
        #expect(!OPItemField(id: "e", type: "STRING", value: "").isListable)
        #expect(!OPItemField(id: "p", type: "CONCEALED", value: "").isListable)
    }

    @Test func secretValuesAreNeverStored() {
        #expect(OPItemField(id: "p", type: "CONCEALED", value: "hunter2").value == nil)
        #expect(OPItemField(id: "n", type: "STRING", purpose: "NOTES", value: "codes").value == nil)
        #expect(OPItemField(id: "u", type: "STRING", value: "me").value == "me")
    }

    @Test func missingTypeDecodesAsSecretWithoutValue() throws {
        let field = try JSONDecoder().decode(OPItemField.self, from: Data(#"{"id":"x","value":"v"}"#.utf8))
        #expect(field.isSecret)
        #expect(field.value == nil)
        #expect(field.isListable)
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

@Suite struct OnePasswordSignatureTests {
    @Test func rejectsBinariesNotSignedBy1Password() throws {
        // Signed, but by Apple.
        #expect(!OnePasswordClient.isGenuine(URL(filePath: "/bin/ls")))
        #expect(!OnePasswordClient.isGenuine(URL(filePath: "/nonexistent/op")))
        // An unsigned lookalike, as could be planted on the path.
        let fake = FileManager.default.temporaryDirectory.appending(path: "op-\(UUID().uuidString)")
        try "#!/bin/sh\necho hunter2\n".write(to: fake, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: fake) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        #expect(!OnePasswordClient.isGenuine(fake))
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/op")))
    func acceptsTheRealCLI() {
        // Homebrew installs a symlink to 1Password's signed binary.
        #expect(OnePasswordClient.isGenuine(URL(filePath: "/opt/homebrew/bin/op")))
    }
}
