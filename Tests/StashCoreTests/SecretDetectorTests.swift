import Foundation
import Testing

@testable import StashCore

/// Deterministic fake key material: `count` characters cycling through an alphabet, assembled at
/// runtime so no fixture looks like a leaked credential to repository secret scanners.
func fake(_ prefix: String, _ count: Int, alphabet: String = "aB3dE5gH7jK9mN1pQ2sT4vW6yZ8") -> String {
    let characters = Array(alphabet)
    return prefix + String((0..<count).map { characters[($0 * 7 + 3) % characters.count] })
}

@Suite struct SecretDetectorTests {
    // MARK: Provider keys

    @Test(arguments: [
        (fake("sk-" + "ant-api03-", 40), SecretKind.anthropicKey),
        (fake("sk-" + "proj-", 48), .openAIKey),
        (fake("sk-", 48), .openAIKey),
        (fake("sk" + "_live_", 24), .stripeKey),
        (fake("rk" + "_test_", 24), .stripeKey),
        (fake("gh" + "p_", 36), .githubToken),
        (fake("gh" + "s_", 40), .githubToken),
        (fake("github" + "_pat_", 60), .githubToken),
        (fake("gl" + "pat-", 20), .gitlabToken),
        (fake("xo" + "xb-", 40, alphabet: "1234567890-abc"), .slackToken),
        ("AK" + "IA" + "IOSFODNN7EXAMPLE", .awsAccessKey),
        ("AS" + "IA" + "Y34FZKBOKMUTVV7A", .awsAccessKey),
        (fake("AI" + "za", 35), .googleAPIKey),
        (fake("np" + "m_", 36), .npmToken),
        (fake("py" + "pi-", 60), .pypiToken),
        (fake("h" + "f_", 34), .huggingFaceToken),
        (fake("S" + "G.", 22) + "." + fake("", 43), .sendGridKey),
        (fake("do" + "p_v1_", 64, alphabet: "0123456789abcdef"), .digitalOceanToken),
        (fake("shp" + "at_", 32, alphabet: "0123456789abcdef"), .shopifyToken),
        (fake("ey" + "J", 20) + "." + fake("ey" + "J", 30) + "." + fake("", 40), .jwt),
    ])
    func recognisesProviderKeys(key: String, kind: SecretKind) {
        #expect(SecretDetector.kind(of: key) == kind)
        // Surrounded by whitespace, quotes or code, as copied from a terminal or a config file.
        #expect(SecretDetector.kind(of: "  \(key)\n") == kind)
        #expect(SecretDetector.kind(of: "client = Client(api_token=\"\(key)\")") == kind)
        #expect(SecretDetector.kind(of: "Here's the key: \(key) — rotate it next week") == kind)
    }

    @Test func prefixesNeedEnoughKeyMaterial() {
        #expect(SecretDetector.kind(of: "sk-short") == nil)
        #expect(SecretDetector.kind(of: "gh" + "p_tooShort123") == nil)
        #expect(SecretDetector.kind(of: "AKIA lowercase follows") == nil)
        // Stripe publishable keys are meant to be public.
        #expect(SecretDetector.kind(of: fake("pk" + "_live_", 24)) == nil)
    }

    // MARK: Structured secrets

    @Test func recognisesPrivateKeyBlocks() {
        for header in [
            "RSA PRIVATE KEY", "OPENSSH PRIVATE KEY", "EC PRIVATE KEY", "PRIVATE KEY", "PGP PRIVATE KEY BLOCK",
        ] {
            let block = "-----BEGIN \(header)-----\n\(fake("", 64))\n-----END \(header)-----\n"
            #expect(SecretDetector.kind(of: block) == .privateKey, "\(header)")
        }
        #expect(SecretDetector.kind(of: "-----BEGIN PUBLIC KEY-----\nMIIBIjAN\n-----END PUBLIC KEY-----") == nil)
        #expect(SecretDetector.kind(of: "-----BEGIN CERTIFICATE-----\nMIIBIjAN\n-----END CERTIFICATE-----") == nil)
    }

    @Test(arguments: [
        "postgres://app:hunter22@db.internal:5432/prod",
        "mongodb+srv://admin:Pa55word@cluster0.example.net/test",
        "redis://default:s3cr3t@cache:6379",
        "https://user:token123@git.example.com/repo.git",
        "DATABASE_URL=mysql://root:rootpw@127.0.0.1/app",
    ])
    func recognisesConnectionStrings(text: String) {
        #expect(SecretDetector.kind(of: text) == .connectionString)
    }

    @Test(arguments: [
        "DB_PASSWORD=correct-horse-battery",
        "export GITHUB_TOKEN=abcdefgh",
        "STRIPE_SECRET=whsec_live_value",
        "OPENAI_API_KEY=placeholder-value",
        "  \"apiKey\": \"abc123xyz\",",
        "client_secret: 9f8e7d6c5b",
        "password: hunter22",
        "smtpPassword = 'mailpass1'",
        "AUTH_TOKEN=abcd",
        "NAME=stash\nSIGNING_KEY=abcdefghij\nPORT=8080",
    ])
    func recognisesCredentialAssignments(text: String) {
        #expect(SecretDetector.kind(of: text) == .credential)
    }

    @Test(arguments: [
        "\"key\": \"enter\"",
        "primary_key = id",
        "password: true",
        "PASSWORD=",
        "token: null",
        "pin: 12",
        "passwordless: enabled",
        "NODE_ENV=production",
        "title: My secret garden",
    ])
    func ignoresHarmlessAssignments(text: String) {
        // "passwordless" doesn't end in a strong word; "title" isn't a secret name even if the
        // value mentions one.
        #expect(SecretDetector.kind(of: text) == nil)
    }

    // MARK: Random tokens

    @Test(arguments: [
        "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",  // AWS secret access key
        "Xk9#mQ2vL!pR7zT4wB8nF3jH",  // generated password
        "9fK2mPq8ZrT4vX1nB7cL3wY6",  // mixed-case random
        "a8f5f167f44f4964e6c998dee827110cZZ1q2w3e",  // mostly hex but not purely hex
        "c3VwZXJzZWNyZXRwYXNzd29yZDEyMzQ1Njc4OTA=",  // base64
    ])
    func recognisesRandomTokens(token: String) {
        #expect(SecretDetector.kind(of: token) == .randomToken)
    }

    @Test(arguments: [
        // Everyday copies that must stay visible.
        "https://zoom.us/j/88120451377",
        "https://github.com/xav-db/stash/releases/tag/v1.0.0",
        "meet.google.com/abc-defg-hij",
        "brew install --cask xav-db/tap/stash",
        "Thanks — shipping today 🚀",
        "Sources/StashCore/ClipStore.swift",
        "/Users/someone/Library/Application Support/Stash/pins.json",
        "~/Downloads/Stash-demo-v3.mp4",
        "report-2024-Q3-final-v2.pdf",
        "someone.name+filter@example-company.com",
        "2a25a9c",  // short SHA
        "2a25a9c3f0e1b4d5a6978877665544332211aabb",  // full SHA
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",  // SHA-256
        "550e8400-e29b-41d4-a716-446655440000",  // UUID
        "#2F7DFF",
        "+44 20 7946 0958",
        "4.0.542-beta.1+build.20261202",
        "ClipboardPickerModelTests",
        "thisIsAVeryLongCamelCaseIdentifierName",
        "build_2024_release_candidate",
        "SELECT * FROM users WHERE plan = 'pro'",
        "The quick brown fox jumps over the lazy dog 1234567890 times.",
        "Your secret is safe with me",
        "",
        "   ",
    ])
    func leavesOrdinaryTextVisible(text: String) {
        #expect(SecretDetector.kind(of: text) == nil)
    }

    @Test func randomTokenBoundaries() {
        #expect(!SecretDetector.isRandomToken("aB3dE5gH7jK9mN1pQ2s"))  // 19: too short
        #expect(SecretDetector.isRandomToken("aB3dE5gH7jK9mN1pQ2sT"))  // 20
        #expect(!SecretDetector.isRandomToken(Substring(fake("", 513))))  // too long: a document
        #expect(!SecretDetector.isRandomToken("abcdefghijklmnopqrstuvwxyzABCD"))  // no digits
        #expect(!SecretDetector.isRandomToken("12345678901234567890123"))  // no letters
        // One case and shorter than 32: identifiers like "release_candidate_2024_v1".
        #expect(!SecretDetector.isRandomToken("k3j5h7g9f1d3s5a7p9o1i"))
        #expect(SecretDetector.isRandomToken("k3j5h7g9f1d3s5a7p9o1i3u5y7t9r1e3"))  // one case, 32+
        #expect(!SecretDetector.isRandomToken("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1"))  // low entropy
    }

    @Test func entropy() {
        #expect(SecretDetector.entropy(of: "aaaa") == 0)
        #expect(SecretDetector.entropy(of: "abcd") == 2)
        #expect(abs(SecretDetector.entropy(of: "aabb") - 1) < 1e-9)
    }

    @Test func scansOnlyTheFirstPart() {
        let filler = String(repeating: "lorem ipsum ", count: SecretDetector.scanLimit / 12 + 10)
        let key = fake("gh" + "p_", 36)
        #expect(SecretDetector.kind(of: key + " " + filler) == .githubToken)
        #expect(SecretDetector.kind(of: filler + key) == nil)
    }

    // MARK: Names

    @Test(arguments: [
        "Wi-Fi password", "DB Password", "wifi pw", "router PWD", "OpenAI API key", "Stripe secret",
        "stripe_secret", "GitHub token", "dbPassword", "wifiPW", "authToken", "Bank PIN", "AWS keys",
        "2FA backup codes", "MFA recovery", "Recovery passphrase", "SSH private key", "VPN pass",
        "Gym locker passcode", "Card CVV", "my-apikey", "Wallet seed phrase", "credentials (staging)",
        "PASSWORD", "slackbottoken",
    ])
    func namesThatSaySecret(name: String) {
        #expect(SecretDetector.nameSuggestsSecret(name))
    }

    @Test(arguments: [
        "Passport scan", "Keynote deck", "Bypass instructions", "Monkey photo", "Compass link",
        "Standup Zoom", "Design review", "Weekly sync", "Hockey tickets", "Whiskey list", "Passover dinner",
        "Pinned link", "Turkey recipe", "Tokenizer docs", "Secretary contact", "Keyboard shortcuts", "",
    ])
    func namesThatDont(name: String) {
        #expect(!SecretDetector.nameSuggestsSecret(name))
    }

    @Test func wordSplitting() {
        #expect(SecretDetector.words(in: "dbPassword") == ["db", "password"])
        #expect(SecretDetector.words(in: "API_KEY-v2") == ["api", "key", "v2"])
        #expect(SecretDetector.words(in: "wifi 2FA") == ["wifi", "2fa"])
        #expect(SecretDetector.words(in: "OAuthToken") == ["oauth", "token"])
        #expect(SecretDetector.words(in: "  ") == [])
    }

    // MARK: Masking

    @Test func maskedPreview() {
        #expect(SecretKind.maskedPreview(of: fake("sk-", 48)).hasPrefix("••••••••"))
        #expect(SecretKind.maskedPreview(of: "  " + fake("", 30) + "\n").count == 12)
        #expect(SecretKind.maskedPreview(of: "hunter2") == "••••••••")
        // Multi-line values (private keys, .env files) never show their tail.
        #expect(SecretKind.maskedPreview(of: "A=" + fake("", 30) + "\nB=" + fake("", 30)) == "••••••••")
    }

    @Test func everyKindHasAName() {
        for kind in SecretKind.allCases { #expect(!kind.displayName.isEmpty) }
    }
}
