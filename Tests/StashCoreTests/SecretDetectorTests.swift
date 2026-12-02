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
        "AUTH_TOKEN=abcd1234",
        "Wi-Fi password: hunter22",
        "Server=tcp:db,1433;Database=prod;User ID=sa;Password=Xk9mQ2zLw7;",
        "AccountName=acme;AccountKey=RkFLRWZha2VGQUtFZmFrZQ==;EndpointSuffix=core.windows.net",
        "https://app.example.com/reset?user=42&token=Xk9mP2vL5qR8wN3t",
        "DB_PASS=Xk9mQ2zLw7",
        "PIN: 4821",
        "export SUPABASE_SERVICE_ROLE_KEY=sbsecretz1zLyqdJ",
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
        // From an adversarial review: config, code, docs and prose that mention secrets.
        "max_tokens: 4096", "\"max_tokens\": 1024,", "maxTokens: 2048", "input_tokens: 1532",
        "TOKEN_EXPIRY_SECONDS=3600", "JWT_TOKEN_TTL=86400", "PASSWORD_RESET_URL=https://app.example.com/reset",
        "SECRET_MANAGER_REGION=us-east-1", "API_KEY_HEADER=X-Api-Key",
        "token_endpoint: https://oauth2.example.com/token",
        "token: ${{ secrets.GITHUB_TOKEN }}", "x-api-key: {{apiKey}}", "client_secret: <your client secret here>",
        "password: string;", "apiKey: string", "\"password\": \"Password\",",
        "\"forgotPassword\": \"Forgot your password?\",", "password = getpass.getpass()",
        "token = os.environ['GITHUB_TOKEN']", "self.token = token", "tokens: update brand color palette",
        "design-tokens: rename spacing scale", "password-reset: fix email template copy",
        "Password: must be at least 12 characters", "Secret: Santa draw is on Friday",
        "secret_santa_budget: 25 dollars", "token=expired reason=clock_skew user=42", "secretName: acme-tls-cert",
        "PARTITION_KEY=userId", "API_KEY=YOUR_API_KEY", "password: ********", "PASSWORD=xxxxxxxx",
    ])
    func ignoresHarmlessAssignments(text: String) {
        // The name must end in a secret word, and the value must be one real-looking token.
        #expect(SecretDetector.kind(of: text) == nil)
    }

    @Test(arguments: [
        ("Authorization: Bearer " + fake("", 40), SecretKind.authorizationHeader),
        ("curl -H 'Authorization: Basic " + fake("", 28) + "=' https://api.example.com", .authorizationHeader),
        ("https://hooks.slack.com/services/T00000000/B00000000/" + fake("", 24), .webhookURL),
        ("https://discord.com/api/webhooks/123456789012345678/" + fake("", 40), .webhookURL),
        ("https://acme.webhook.office.com/webhookb2/" + fake("", 30), .webhookURL),
        ("otpauth://totp/Acme:jane@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Acme", .oneTimeCodeSecret),
        ("0123456789:AA" + fake("", 33), .telegramBotToken),
        ("https://0123456789abcdef0123456789abcdef@o12345.ingest.sentry.io/678", .connectionString),
        ("curl -u admin:Pa55w0rdX https://api.example.com/v1/items", .credential),
        ("AGE-SECRET-KEY-1" + fake("", 58, alphabet: "QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L"), .privateKey),
        ("PuTTY-User-Key-File-3: ssh-ed25519\nPrivate-Lines: 1\nAAAA", .privateKey),
        (fake("wh" + "sec_", 32), .stripeKey),
        ("curl -H 'X-API-Key: " + fake("", 32) + "' https://api.example.com/v2/data", .authorizationHeader),
        ("//registry.example.com/:_authToken=" + fake("", 36), .credential),
        ("mysql -h db.internal -u root -pXk9mQ2zLw7Rv prod", .credential),
        (
            "https://b.s3.amazonaws.com/r.pdf?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Signature="
                + fake("", 64, alphabet: "0123456789abcdef"), .signedURL
        ),
        ("https://a.blob.core.windows.net/c/db.bak?sv=2022-11-02&sp=r&sig=" + fake("", 43) + "%3D", .signedURL),
    ])
    func recognisesStructuredSecrets(text: String, kind: SecretKind) {
        #expect(SecretDetector.kind(of: text) == kind)
    }

    @Test(arguments: [
        "4111 1111 1111 1111", "4242424242424242", "5555-5555-5555-4444", "3782 822463 10005",
        "Card: 5555 5555 5555 4444  12/29  737",
    ])
    func recognisesCardNumbers(text: String) {
        #expect(SecretDetector.kind(of: text) == .cardNumber)
    }

    @Test(arguments: [
        "4111 1111 1111 1112",  // fails Luhn
        "1234 5678 9012 3456",  // no card network starts with 1
        "Order 4111111111111111111",  // 19 digits: an ID, not a card
        "+44 20 7946 0958",
        "Tracking 1Z999AA10123456784",
    ])
    func leavesNonCardNumbersVisible(text: String) {
        #expect(SecretDetector.kind(of: text) == nil)
    }

    @Test func luhn() {
        #expect(SecretDetector.luhn([4, 2, 4, 2, 4, 2, 4, 2, 4, 2, 4, 2, 4, 2, 4, 2]))
        #expect(!SecretDetector.luhn([4, 2, 4, 2, 4, 2, 4, 2, 4, 2, 4, 2, 4, 2, 4, 3]))
    }

    @Test(arguments: [
        "postgresql://USER:PASSWORD@HOST:5432/DATABASE", "mongodb+srv://<username>:<password>@cluster0.example.net/",
        "http://localhost:3000?email=test@example.com", "https://app.example.com:8443?invite=jane@example.com",
    ])
    func ignoresPlaceholderAndLookalikeURLs(text: String) {
        #expect(SecretDetector.kind(of: text) == nil)
    }

    // MARK: Random tokens

    @Test(arguments: [
        "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",  // AWS secret access key
        "Xk9#mQ2vL!pR7zT4wB8nF3jH",  // generated password
        "c3VwZXJzZWNyZXRwYXNzd29yZDEyMzQ1Njc4OTA=",  // base64
        "Summer2026!",  // human password
        "q7#Vm!2xTz&9Lp",  // short generated password
        "Kp8@xR2mN5vQ7wZ3tL9s",  // contains @ but isn't an email
    ])
    func recognisesGeneratedPasswords(token: String) {
        #expect(SecretDetector.kind(of: token) == .password)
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
        // Random-looking IDs and references people copy all day: never hidden.
        "9fK2mPq8ZrT4vX1nB7cL3wY6", "Xk9mP2vL5qR8wN3tZ7bQ", "cus_Q2xK9mP7vR4tL8wN3b", "pi_3MtwBwLkdIwHu7ix28a3tqPa",
        "1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms", "V1StGXR8_Z5jdHi6B-myT", "0ujsswThIGTUYm2K8FjOOfXtY1K",
        "docs.google.com/document/d/1aBcD2eFgH3iJkL4mNoP5qRsT6uVwX7yZ8/edit",
        "figma.com/design/k9XzQ2mP7vR4tL8wN3bY5c/Onboarding?node-id=1234-5678", "youtube.com/watch?v=dQw4w9WgXcQ",
        "github.com/acme/api/blob/9fceb02/src/server.ts#L42", "localhost:5173/Dashboard?tab=Overview",
        "sha256:9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
        "ghcr.io/acme/checkout-service:v2.14.0-rc1", "checkout-service-deployment-5f7b9c8d6-qx7zp",
        "arn:aws:iam::123456789012:role/AdminRole", "Button_primary__3xK9q", "css-k9xz2m-ButtonBase",
        "!function(e,t){e.v2=t;return!0}(window,1024)", "eyJhbGciOiJIUzI1NiJ9", "getUserProfileByIdV2",
        "handleOAuth2Callback", "testParsesISO8601DatesWithFractionalSeconds", "ProductRoadmapQ3FY2026Final",
        "Screenshot2026-12-02at14.30.15", "#ThrowbackThursday2026", "feature/PROJ-4821-checkout-redesign",
        "1.0.0-alpha.1+Build.2026.12.02", "0x71C7656EC7ab88b098defB751B7401B5f6d8976F",
        "bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh", "SHA256:nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8",
        "sha384-oqVuAfXRKap7fdgcCY5uykM6+R9GqQ8K/uxy9rx7HNQlGYl1kPzQho1wx4JwY8wC",
        "sha512-VeXfr6AEFaO9UFtR8QDtQP52/lpQH1irv7vLLhu0fjqqMj3d57YgwAi9XHovnLDeyCb0Y/Jqc7mPpyQsLKB0WQ==",
        "QmXoypizjW3WknFiJnKLwHCnL72vedxjQkDDP1mXWo6uco", "spotify:track:4cOdK2wGLETKBW3PvgPWqT",
        "ChIJN1t_tDeuEmsRUsoyG83frY4", "data:image/png;base64,m+5JMKboA4+yRsmOKRyf22xpe+K5hapMg4llZaObNR4f",
        "google-oauth2|103547991597142817347", "SKUv2Gen3A7xL9pQ2mRt4Wz", "ASIAPACIFICSALES2026",
        "sk-folding-cube-animation-delay", "sk-onboarding-flow-redesign-v2", "Meeting ID: 845 1234 5678",
        "a8f5f167f44f4964e6c998dee827110cZZ1q2w3e", "~/projects/stash2", "/Users/someone/Library/Stash2",
    ])
    func leavesOrdinaryTextVisible(text: String) {
        #expect(SecretDetector.kind(of: text) == nil)
    }

    @Test func generatedPasswordBoundaries() {
        #expect(!SecretDetector.isGeneratedPassword("Ab3!dE5gH"))  // 9: too short
        #expect(SecretDetector.isGeneratedPassword("Ab3!dE5gHj"))  // 10
        #expect(!SecretDetector.isGeneratedPassword(Substring("Ab3!" + fake("", 253))))  // 257: a document
        #expect(!SecretDetector.isGeneratedPassword("ab3!de5ghjk7"))  // no upper case
        #expect(!SecretDetector.isGeneratedPassword("AB3!DE5GHJK7"))  // no lower case
        #expect(!SecretDetector.isGeneratedPassword("Abc!deFghIjk"))  // no digits
        #expect(!SecretDetector.isGeneratedPassword("Ab3dE5gH7jK9mN1p"))  // no symbol: an ID
        #expect(!SecretDetector.isGeneratedPassword("Aa1!Aa1!Aa1!Aa1!"))  // low entropy
        #expect(!SecretDetector.isGeneratedPassword("someone+tag@Example2.com"))  // email
        #expect(!SecretDetector.isGeneratedPassword("/Kp9xR2mWq7Lz4Tn8"))  // looks like a path
    }

    @Test func placeholders() {
        for value in [
            "<password>", "{{apiKey}}", "${TOKEN}", "getpass()", "string", "YOUR_PASSWORD", "xxxxxx", "******",
            "password123abc",
        ] {
            #expect(SecretDetector.isPlaceholder(value) == (value != "password123abc"), "\(value)")
        }
        #expect(SecretDetector.isPlaceholder("passwordonly"))
        #expect(!SecretDetector.isPlaceholder("hunter22"))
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
        let key = fake("sk-", 48)
        #expect(SecretKind.openAIKey.maskedPreview(of: key) == "••••••••" + key.suffix(4))
        #expect(SecretKind.githubToken.maskedPreview(of: "  " + fake("", 30) + "\n").count == 12)
        #expect(SecretKind.githubToken.maskedPreview(of: "short") == "••••••••")
        // Passwords, credentials and anything named or marked by hand never show a tail.
        for kind in [SecretKind.password, .credential, .namedSecret, .markedSecret, .cardNumber, .connectionString] {
            #expect(kind.maskedPreview(of: fake("", 40)) == "••••••••", "\(kind)")
        }
        // Multi-line values never show their tail.
        #expect(SecretKind.privateKey.maskedPreview(of: "A=" + fake("", 30) + "\nB=" + fake("", 30)) == "••••••••")
    }

    @Test func everyKindHasAName() {
        for kind in SecretKind.allCases { #expect(!kind.displayName.isEmpty) }
    }
}
