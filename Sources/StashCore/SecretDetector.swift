import Foundation

/// What kind of secret a clipboard value looks like. Drives masking in the picker: a value with a
/// kind is shown as dots and needs Touch ID to paste or reveal.
public enum SecretKind: String, CaseIterable, Sendable {
    case anthropicKey, openAIKey, stripeKey, githubToken, gitlabToken, slackToken, awsAccessKey, googleAPIKey
    case npmToken, pypiToken, huggingFaceToken, sendGridKey, digitalOceanToken, shopifyToken, telegramBotToken
    case privateKey, jwt, connectionString, authorizationHeader, webhookURL, signedURL, oneTimeCodeSecret, cardNumber
    case credential, password
    /// Not detected from the text, but the pin's name says it is a secret (e.g. "Wi-Fi password").
    case namedSecret
    /// Marked secret by hand.
    case markedSecret

    public var displayName: String {
        switch self {
        case .anthropicKey: "Anthropic key"
        case .openAIKey: "OpenAI key"
        case .stripeKey: "Stripe key"
        case .githubToken: "GitHub token"
        case .gitlabToken: "GitLab token"
        case .slackToken: "Slack token"
        case .awsAccessKey: "AWS access key"
        case .googleAPIKey: "Google API key"
        case .npmToken: "npm token"
        case .pypiToken: "PyPI token"
        case .huggingFaceToken: "Hugging Face token"
        case .sendGridKey: "SendGrid key"
        case .digitalOceanToken: "DigitalOcean token"
        case .shopifyToken: "Shopify token"
        case .telegramBotToken: "Telegram bot token"
        case .privateKey: "Private key"
        case .jwt: "JSON Web Token"
        case .connectionString: "Connection string"
        case .authorizationHeader: "Authorization header"
        case .webhookURL: "Webhook URL"
        case .signedURL: "Signed URL"
        case .oneTimeCodeSecret: "One-time code secret"
        case .cardNumber: "Card number"
        case .credential: "Credential"
        case .password: "Password"
        case .namedSecret, .markedSecret: "Secret"
        }
    }

    /// Whether the last four characters may be shown: only for long machine-issued keys, where
    /// they help tell keys apart and reveal nothing useful. Passwords, cards and anything named or
    /// marked by hand show dots only.
    var showsTail: Bool {
        switch self {
        case .password, .cardNumber, .credential, .connectionString, .privateKey, .namedSecret, .markedSecret,
            .authorizationHeader, .webhookURL, .signedURL, .oneTimeCodeSecret:
            false
        default:
            true
        }
    }

    /// Dots, plus the last four characters of a long single-token key (see ``showsTail``).
    ///
    /// ```swift
    /// assert(SecretKind.openAIKey.maskedPreview(of: "sk-proj-abcdefghijklmnopqrstuvwxyz1234") == "••••••••1234")
    /// assert(SecretKind.password.maskedPreview(of: "correct-horse-battery-staple-9") == "••••••••")
    /// ```
    public func maskedPreview(of text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard showsTail, trimmed.count >= 24, !trimmed.contains(where: \.isWhitespace) else { return "••••••••" }
        return "••••••••" + trimmed.suffix(4)
    }
}

/// Recognises values that look like keys, tokens and passwords, and pin names that say a value
/// is secret. Pure and deterministic, so every rule is unit tested.
///
/// Tuned for precision over recall: a false alarm costs a Touch ID prompt on every paste of an
/// everyday value, while a miss costs one ⌘L. So random-looking IDs (database IDs, Stripe object
/// IDs, document IDs, hashes) are left visible, and only values with a recognisable shape are
/// hidden.
///
/// Contract:
/// - ``kind(of:)`` flags provider keys with well-known prefixes anywhere in the text; private key
///   blocks; JWTs; URLs with an embedded password; authorization headers; webhook URLs;
///   `otpauth://` links; payment card numbers; `NAME=value` / `name: value` pairs whose name ends
///   in a secret word and whose value is a real-looking single token; and a lone token shaped
///   like a generated password (letters of both cases, digits and a symbol).
/// - It does not flag prose, URLs, file paths, emails, UUIDs, hashes, plain alphanumeric IDs,
///   code (`password = getpass()`), types (`apiKey: string`) or placeholders (`<password>`).
/// - Only the first ``scanLimit`` bytes are scanned, bounding the cost of huge copies.
///
/// ```swift
/// assert(SecretDetector.kind(of: "ghp_0123456789abcdefghijklmnopqrstuvwxyzAB") == .githubToken)
/// assert(SecretDetector.kind(of: "https://github.com/xav-db/stash") == nil)
/// assert(SecretDetector.nameSuggestsSecret("Wi-Fi password"))
/// assert(!SecretDetector.nameSuggestsSecret("Passport scan"))
/// ```
public enum SecretDetector {
    public static let scanLimit = 64 * 1024

    public static func kind(of text: String) -> SecretKind? {
        let text = String(decoding: text.utf8.prefix(scanLimit), as: UTF8.self)
        if text.contains("-----BEGIN"), text.contains("PRIVATE KEY") { return .privateKey }
        if text.contains("PuTTY-User-Key-File-"), text.contains("Private-Lines") { return .privateKey }
        if let kind = inline.first(where: { text.firstMatch(of: $0.0) != nil })?.1 { return kind }
        if hasPasswordInURL(text) { return .connectionString }
        for token in text.split(whereSeparator: isTokenSeparator) {
            if let kind = prefixed.first(where: { token.wholeMatch(of: $0.0) != nil })?.1,
                kind != .openAIKey || isMixedKeyMaterial(token)
            {
                return kind
            }
        }
        if containsCardNumber(text) { return .cardNumber }
        let segments = text.split { $0.isNewline || ";&?".contains($0) }
        if segments.contains(where: isCredentialAssignment) { return .credential }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains(where: \.isWhitespace), isGeneratedPassword(Substring(trimmed)) { return .password }
        return nil
    }

    /// Whether a name (a pin's label) says its value is secret. Matches whole words, split on
    /// punctuation and camelCase, so "API key", "db_password" and "wifiPW" match but "Keynote",
    /// "passport", "bypass" and "monkey" don't.
    public static func nameSuggestsSecret(_ name: String) -> Bool {
        let words = words(in: name)
        return words.contains { secretWords.contains($0) || strongSuffixes.contains(where: $0.hasSuffix) }
            || zip(words, words.dropFirst()).contains { keyQualifiers.contains($0) && ["key", "keys"].contains($1) }
    }

    // MARK: Names

    /// Words that on their own mark a pin's name as secret.
    static let secretWords: Set<String> = [
        "password", "passwords", "passwd", "passcode", "passphrase", "pass", "pw", "pwd", "pword",
        "secret", "secrets", "key", "keys", "apikey", "token", "tokens", "otp", "totp", "2fa", "mfa",
        "pin", "cvv", "cvc", "credential", "credentials", "creds", "privatekey", "seed", "mnemonic",
        "passwort", "kennwort", "contraseña", "contrasena", "senha", "wachtwoord", "lösenord", "salasana",
    ]
    /// Glued-together forms ("dbpassword", "authtoken"). "key" is deliberately not here:
    /// "monkey", "turkey" and "hockey" end in it.
    static let strongSuffixes = ["password", "passwd", "passphrase", "secret", "token", "apikey"]
    /// Words that make a following "key" a secret.
    static let keyQualifiers: Set<String> = [
        "api", "access", "secret", "private", "signing", "encryption", "client", "master", "license", "app",
        "account", "shared", "service", "role", "auth", "admin", "server", "webhook", "ssh", "deploy",
    ]

    /// Lowercased words, split on anything that isn't a letter or digit and on camelCase humps.
    static func words(in name: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previous: Character?
        for character in name {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { words.append(current) }
                current = ""
                previous = nil
                continue
            }
            if character.isUppercase, let previous, previous.isLowercase, !current.isEmpty {
                words.append(current)
                current = ""
            }
            current.append(contentsOf: character.lowercased())
            previous = character
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    // MARK: Patterns

    private static func isTokenSeparator(_ character: Character) -> Bool {
        character.isWhitespace || "\"'`=:,;()[]{}<>|\\/@?&#".contains(character)
    }

    // Regex is immutable after construction; these are only ever read.
    nonisolated(unsafe) private static let prefixed: [(Regex<Substring>, SecretKind)] = [
        (#/sk-ant-[A-Za-z0-9_\-]{32,}/#, .anthropicKey),
        (#/sk-(?:(?:proj|svcacct|admin)-[A-Za-z0-9_\-]{40,}|[A-Za-z0-9]{32,})/#, .openAIKey),
        (#/(?:(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}|whsec_[A-Za-z0-9]{24,})/#, .stripeKey),
        (#/(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})/#, .githubToken),
        (#/glpat-[A-Za-z0-9_\-]{20,}/#, .gitlabToken),
        (#/xox[abposr]-[A-Za-z0-9\-]{10,}/#, .slackToken),
        // Access key IDs use base32 (A–Z, 2–7), which rules out lookalikes such as "ASIAPACIFIC2026".
        (#/(?:AKIA|ASIA)[A-Z2-7]{16}/#, .awsAccessKey),
        (#/AIza[0-9A-Za-z_\-]{35}/#, .googleAPIKey),
        (#/npm_[A-Za-z0-9]{36}/#, .npmToken),
        (#/pypi-[A-Za-z0-9_\-]{50,}/#, .pypiToken),
        (#/hf_[A-Za-z0-9]{30,}/#, .huggingFaceToken),
        (#/SG\.[A-Za-z0-9_\-]{22}\.[A-Za-z0-9_\-]{43}/#, .sendGridKey),
        (#/do[por]_v1_[a-f0-9]{64}/#, .digitalOceanToken),
        (#/shp(?:at|ca|pa|ss)_[a-fA-F0-9]{32}/#, .shopifyToken),
        (#/eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}/#, .jwt),
        (#/AGE-SECRET-KEY-1[0-9A-Z]{50,}/#, .privateKey),
    ]

    /// Shapes found anywhere in the text, including across separators.
    nonisolated(unsafe) private static let inline: [(Regex<Substring>, SecretKind)] = [
        (#/(?i)(?:authorization\s*:\s*)?(?:bearer|basic)\s+[A-Za-z0-9._~+\/\-]{16,}=*/#, .authorizationHeader),
        (#/(?i)hooks\.slack\.com\/(?:services|workflows)\/[A-Za-z0-9\/]+/#, .webhookURL),
        (#/(?i)discord(?:app)?\.com\/api\/webhooks\/\d+\/[A-Za-z0-9_\-]+/#, .webhookURL),
        (#/(?i)(?:webhook\.office\.com|outlook\.office\.com\/webhook)\/[A-Za-z0-9@\-\/]+/#, .webhookURL),
        (#/(?i)[?&](?:x-amz-signature|x-goog-signature|sig)=[A-Za-z0-9%+\/=]{16,}/#, .signedURL),
        (#/(?i)x-api-key\s*[:=]?\s*["']?[A-Za-z0-9._\-]{16,}/#, .authorizationHeader),
        (#/_authToken=\S{16,}/#, .credential),  // .npmrc
        (#/(?i)\bmysql(?:dump|admin)?\b.*\s-p[^\s]{4,}/#, .credential),  // mysql -pPASSWORD
        (#/(?i)otpauth:\/\/[a-z]+\/\S*[?&]secret=/#, .oneTimeCodeSecret),
        (#/(?:^|[^0-9])[0-9]{8,10}:AA[A-Za-z0-9_\-]{30,}/#, .telegramBotToken),
        (#/https?:\/\/[0-9a-f]{32}@[^\s\/]+\/\d+/#, .connectionString),  // Sentry DSN
        (#/(?:^|\s)(?:-u|--user)\s+["']?[^\s:"']+:[^\s"']{4,}/#, .credential),  // curl -u user:pass
    ]

    /// `scheme://user:password@host` with a real (non-placeholder) password.
    nonisolated(unsafe) private static let urlCredentials =
        #/[A-Za-z][A-Za-z0-9+.\-]*:\/\/[^\s\/:@?#]+:([^\s\/@?#]+)@/#

    private static func hasPasswordInURL(_ text: String) -> Bool {
        text.matches(of: urlCredentials).contains { !isPlaceholder(String($0.1)) }
    }

    /// OpenAI-style key material mixes cases and digits; slugs ("sk-onboarding-flow-v2") don't.
    private static func isMixedKeyMaterial(_ token: Substring) -> Bool {
        token.contains(where: \.isUppercase) && token.contains(where: \.isLowercase)
            && token.contains(where: \.isNumber)
    }

    // MARK: Cards

    /// A 15- or 16-digit run, or groups of four (Amex: 4-6-5) separated by spaces or dashes.
    nonisolated(unsafe) private static let cardShape =
        #/(?:^|[^0-9])([0-9]{15,16}|[0-9]{4}([ \-])[0-9]{4}\2[0-9]{4}\2[0-9]{4}|3[47][0-9]{2}([ \-])[0-9]{6}\3[0-9]{5})(?:$|[^0-9])/#

    /// A payment card number: a card network's prefix and a valid Luhn check digit.
    static func containsCardNumber(_ text: String) -> Bool {
        text.matches(of: cardShape).contains { match in
            let digits = match.1.compactMap(\.wholeNumberValue)
            return isCardPrefix(digits) && luhn(digits)
        }
    }

    private static func isCardPrefix(_ digits: [Int]) -> Bool {
        let two = digits.prefix(2).reduce(0) { $0 * 10 + $1 }
        let four = digits.prefix(4).reduce(0) { $0 * 10 + $1 }
        return switch digits.count {
        case 15: two == 34 || two == 37
        case 16:
            digits[0] == 4 || (51...55).contains(two) || (2221...2720).contains(four) || four == 6011 || two == 65
        default: false
        }
    }

    static func luhn(_ digits: [Int]) -> Bool {
        let sum = digits.reversed().enumerated().reduce(0) { sum, pair in
            let (index, digit) = pair
            guard index % 2 == 1 else { return sum + digit }
            let doubled = digit * 2
            return sum + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }

    // MARK: Assignments

    /// `NAME=value`, `Name: value`, `"name": "value"`, `export NAME=value`. Names may have spaces
    /// ("Wi-Fi password: hunter22").
    nonisolated(unsafe) private static let assignment =
        #/\s*(?:export\s+)?["']?([A-Za-z][A-Za-z0-9 _.\-]{0,40}?)["']?\s*[:=]\s*(.+)/#

    /// The last word of a credential's name ("DB_PASSWORD", "clientSecret", "GITHUB_TOKEN").
    static let credentialNameEndings: Set<String> = [
        "password", "passwd", "pwd", "pw", "pass", "passcode", "passphrase", "secret", "token", "apikey",
        "secretkey", "privatekey", "accesskey", "credential", "credentials", "creds", "pin",
        "passwort", "kennwort", "contraseña", "contrasena", "senha", "wachtwoord", "lösenord", "salasana", "passe",
    ]
    /// Words before "key" that make it an ordinary field rather than a secret.
    static let nonSecretKeyQualifiers: Set<String> = [
        "primary", "foreign", "partition", "sort", "cache", "hash", "public", "publishable", "idempotency",
        "unique", "composite", "map", "object", "row", "index", "hot", "shortcut", "music", "lookup", "react",
    ]

    static func isCredentialAssignment(_ segment: Substring) -> Bool {
        guard let match = segment.wholeMatch(of: assignment) else { return false }
        let nameWords = words(in: String(match.1))
        guard let last = nameWords.last else { return false }
        let qualifiedKey =
            ["key", "keys"].contains(last) && nameWords.count >= 2
            && !nonSecretKeyQualifiers.contains(nameWords[nameWords.count - 2])
        guard
            credentialNameEndings.contains(last) || qualifiedKey || last.hasSuffix("password")
                || last.hasSuffix("token")
        else { return false }

        let value = match.2.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'`,;"))
        guard !value.contains(where: \.isWhitespace), !isPlaceholder(value),
            !nameWords.contains(value.lowercased()), value.lowercased() != nameWords.joined()
        else { return false }
        // PINs and passcodes are short digit runs; everything else needs some length.
        if ["pin", "passcode"].contains(last) { return (4...8).contains(value.count) && value.allSatisfy(\.isNumber) }
        return value.count >= 6
    }

    /// Placeholders, code and type names rather than real values: `<password>`, `{{apiKey}}`,
    /// `${TOKEN}`, `getpass()`, `os.environ['X']`, `string`, `YOUR_PASSWORD`, `xxxxxx`.
    static func isPlaceholder(_ value: String) -> Bool {
        let lower = value.lowercased()
        if value.contains(where: { "<>{}()[]$%".contains($0) }) { return true }
        let typesAndWords: Set<String> = [
            "string", "number", "boolean", "bool", "int", "str", "any", "null", "none", "nil", "true", "false",
            "undefined", "required", "optional", "hidden", "redacted", "changeme", "example", "placeholder",
        ]
        if typesAndWords.contains(lower) { return true }
        if let first = lower.first, lower.allSatisfy({ $0 == first || $0 == "-" }) { return true }  // xxxxxx, ******
        if value.allSatisfy({ $0.isUppercase || $0 == "_" }) { return true }  // USER, YOUR_PASSWORD
        return ["password", "passwd", "pass", "secret", "token", "user", "username", "your"].contains { word in
            lower.hasPrefix(word) && lower.allSatisfy { $0.isLetter || $0 == "_" || $0 == "-" }
        }
    }

    // MARK: Passwords

    /// Symbols that generated passwords use and identifiers, paths and IDs don't.
    private static let passwordSymbols = "!#$%^&*@~+=/"

    /// A lone token shaped like a generated (or strong human) password or base64 secret:
    /// upper case, lower case, digits and a password symbol. Plain alphanumeric runs are left
    /// alone; database, document, payment and media IDs look exactly like that.
    static func isGeneratedPassword(_ token: Substring) -> Bool {
        guard (10...256).contains(token.count), let first = token.first else { return false }
        guard !"/~.#".contains(first), !token.contains(where: { ":|()[]{}<>,;'\"`\\".contains($0) }),
            !(token.contains(".") && token.contains("/")), token.wholeMatch(of: email) == nil,
            token.wholeMatch(of: hashPrefix) == nil,
            // "=" only as base64 padding, not KEY=value; "/" as in base64, not branch/paths with
            // words; and at most one dot, which rules out versions and host names.
            !token.drop { $0 != "=" }.contains { $0 != "=" },
            !(token.contains("/") && token.contains { "-_".contains($0) }),
            token.filter({ $0 == "." }).count <= 1
        else { return false }
        guard token.contains(where: \.isUppercase), token.contains(where: \.isLowercase),
            token.contains(where: \.isNumber), token.contains(where: { passwordSymbols.contains($0) })
        else { return false }
        return entropy(of: token) >= (token.count < 16 ? 2.6 : 3.0)
    }

    nonisolated(unsafe) private static let email = #/[^@\s]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}/#
    /// Published integrity hashes: `sha512-…`, `sha384-…`.
    nonisolated(unsafe) private static let hashPrefix = #/(?i)(?:sha|md)[0-9]*-.+/#

    /// Shannon entropy in bits per character.
    static func entropy(of token: Substring) -> Double {
        let counts = Dictionary(token.map { ($0, 1) }, uniquingKeysWith: +).values
        let total = Double(token.count)
        return counts.reduce(0) { sum, count in
            let p = Double(count) / total
            return sum - p * log2(p)
        }
    }
}
