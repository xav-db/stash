import Foundation

/// What kind of secret a clipboard value looks like. Drives masking in the picker: a value with a
/// kind is shown as dots and needs Touch ID to paste or reveal.
public enum SecretKind: String, CaseIterable, Sendable {
    case anthropicKey, openAIKey, stripeKey, githubToken, gitlabToken, slackToken, awsAccessKey, googleAPIKey
    case npmToken, pypiToken, huggingFaceToken, sendGridKey, digitalOceanToken, shopifyToken
    case privateKey, jwt, connectionString, credential, randomToken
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
        case .privateKey: "Private key"
        case .jwt: "JSON Web Token"
        case .connectionString: "Connection string"
        case .credential: "Credential"
        case .randomToken: "Key or token"
        case .namedSecret, .markedSecret: "Secret"
        }
    }

    /// Dots, plus the last four characters for long single-token keys so similar keys can be told
    /// apart. Short values (passwords, PINs) show dots only, so nothing about them leaks.
    ///
    /// ```swift
    /// assert(SecretKind.maskedPreview(of: "sk-proj-abcdefghijklmnopqrstuvwxyz1234") == "••••••••1234")
    /// assert(SecretKind.maskedPreview(of: "hunter2") == "••••••••")
    /// ```
    public static func maskedPreview(of text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 24, !trimmed.contains(where: \.isWhitespace) else { return "••••••••" }
        return "••••••••" + trimmed.suffix(4)
    }
}

/// Recognises values that look like keys, tokens and passwords, and pin names that say a value
/// is secret. Pure and deterministic, so every rule is unit tested.
///
/// Contract:
/// - ``kind(of:)`` flags: provider keys with well-known prefixes anywhere in the text, private key
///   blocks, JWTs, URLs with an embedded password, `NAME=value` lines whose name says secret
///   (`.env`, YAML, JSON), and a lone random-looking token (letters and digits mixed, high entropy).
/// - It does not flag ordinary prose, URLs, file paths, emails, UUIDs, or hex hashes (git SHAs,
///   checksums): those are common copies and hiding them would make history useless.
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
        if text.firstMatch(of: connectionString) != nil { return .connectionString }
        let tokens = text.split(whereSeparator: isTokenSeparator)
        for token in tokens {
            if let kind = prefixedKind(of: token) { return kind }
        }
        if text.split(whereSeparator: \.isNewline).contains(where: isCredentialAssignment) { return .credential }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains(where: \.isWhitespace), isRandomToken(Substring(trimmed)) { return .randomToken }
        return nil
    }

    /// Whether a name (a pin's label, or the key in `NAME=value`) says its value is secret.
    /// Matches whole words, split on punctuation and camelCase, so "API key", "db_password" and
    /// "wifiPW" match but "Keynote", "passport", "bypass" and "monkey" don't.
    public static func nameSuggestsSecret(_ name: String) -> Bool {
        let words = words(in: name)
        return words.contains { secretWords.contains($0) || strongSuffixes.contains(where: $0.hasSuffix) }
            || zip(words, words.dropFirst()).contains { keyQualifiers.contains($0) && ["key", "keys"].contains($1) }
    }

    // MARK: Names

    /// Words that on their own mark a name as secret.
    static let secretWords: Set<String> = [
        "password", "passwords", "passwd", "passcode", "passphrase", "pass", "pw", "pwd", "pword",
        "secret", "secrets", "key", "keys", "apikey", "token", "tokens", "otp", "totp", "2fa", "mfa",
        "pin", "cvv", "cvc", "credential", "credentials", "creds", "privatekey", "seed", "mnemonic",
    ]
    /// Glued-together forms ("dbpassword", "authtoken"). "key" is deliberately not here:
    /// "monkey", "turkey" and "hockey" end in it.
    static let strongSuffixes = ["password", "passwd", "passphrase", "secret", "token", "apikey"]
    /// Words that make a following "key" a secret in `NAME=value` lines, where a bare "key" is
    /// usually just a field name (`"key": "enter"`).
    static let keyQualifiers: Set<String> = [
        "api", "access", "secret", "private", "signing", "encryption", "client", "master", "license", "app",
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

    // MARK: Text

    private static func isTokenSeparator(_ character: Character) -> Bool {
        character.isWhitespace || "\"'`=:,;()[]{}<>|\\".contains(character)
    }

    // Regex is immutable after construction; these are only ever read.
    nonisolated(unsafe) private static let prefixed: [(Regex<Substring>, SecretKind)] = [
        (#/sk-ant-[A-Za-z0-9_\-]{20,}/#, .anthropicKey),
        (#/sk-(?:proj-|svcacct-|admin-)?[A-Za-z0-9_\-]{20,}/#, .openAIKey),
        (#/(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}/#, .stripeKey),
        (#/(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})/#, .githubToken),
        (#/glpat-[A-Za-z0-9_\-]{20,}/#, .gitlabToken),
        (#/xox[abposr]-[A-Za-z0-9\-]{10,}/#, .slackToken),
        (#/(?:AKIA|ASIA)[A-Z0-9]{16}/#, .awsAccessKey),
        (#/AIza[0-9A-Za-z_\-]{35}/#, .googleAPIKey),
        (#/npm_[A-Za-z0-9]{36}/#, .npmToken),
        (#/pypi-[A-Za-z0-9_\-]{50,}/#, .pypiToken),
        (#/hf_[A-Za-z0-9]{30,}/#, .huggingFaceToken),
        (#/SG\.[A-Za-z0-9_\-]{22}\.[A-Za-z0-9_\-]{43}/#, .sendGridKey),
        (#/do[por]_v1_[a-f0-9]{64}/#, .digitalOceanToken),
        (#/shp(?:at|ca|pa|ss)_[a-fA-F0-9]{32}/#, .shopifyToken),
        (#/eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}/#, .jwt),
    ]

    private static func prefixedKind(of token: Substring) -> SecretKind? {
        prefixed.first { token.wholeMatch(of: $0.0) != nil }?.1
    }

    /// `scheme://user:password@host`, e.g. `postgres://app:hunter2@db.internal/prod`.
    nonisolated(unsafe) private static let connectionString = #/[A-Za-z][A-Za-z0-9+.\-]*://[^\s/:@]+:[^\s/@]+@/#

    /// `NAME=value`, `NAME: value`, `"name": "value"` or `export NAME=value`.
    nonisolated(unsafe) private static let assignment =
        #/\s*(?:export\s+)?["']?([A-Za-z_][A-Za-z0-9_.\-]*)["']?\s*[:=]\s*(.+)/#

    private static func isCredentialAssignment(_ line: Substring) -> Bool {
        guard let match = line.wholeMatch(of: assignment) else { return false }
        let value = match.2.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"',;"))
        guard value.count >= 4, !["true", "false", "null", "none", "nil", "undefined"].contains(value.lowercased())
        else { return false }
        let words = words(in: String(match.1))
        // Bare "key", "pin" and "pass" are too common as field names here; require a strong word
        // or a qualified key ("api_key", "secretKey").
        return words.contains { secretWords.subtracting(["key", "keys", "pin", "pass", "seed"]).contains($0) }
            || words.contains { strongSuffixes.contains(where: $0.hasSuffix) }
            || zip(words, words.dropFirst()).contains { keyQualifiers.contains($0) && ["key", "keys"].contains($1) }
    }

    /// A lone token that mixes letters and digits and is close to random: what generated keys,
    /// passwords and tokens look like. Paths, URLs, emails, UUIDs and hex hashes are excluded.
    static func isRandomToken(_ token: Substring) -> Bool {
        guard (20...512).contains(token.count) else { return false }
        guard !token.contains("://"), !token.contains("@"), !"/~.".contains(token.first!),
            token.wholeMatch(of: fileName) == nil, token.wholeMatch(of: publicKey) == nil
        else { return false }
        let hasLower = token.contains(where: \.isLowercase)
        let hasUpper = token.contains(where: \.isUppercase)
        let hasDigit = token.contains(where: \.isNumber)
        guard hasDigit, hasLower || hasUpper else { return false }
        // Hex only: git SHAs, checksums, UUIDs and colours are copied far more often than hex keys.
        guard !token.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return false }
        guard (hasLower && hasUpper) || token.count >= 32 else { return false }
        return entropy(of: token) >= 3.5
    }

    /// Keys that are public by design (Stripe publishable keys).
    nonisolated(unsafe) private static let publicKey = #/pk_(?:live|test)_[A-Za-z0-9]+/#

    /// Paths and file names (`Sources/Stash/App.swift`, `report-2024-Q3.pdf`).
    nonisolated(unsafe) private static let fileName = #/.*\.[A-Za-z][A-Za-z0-9]{0,4}/#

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
