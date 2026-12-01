import Foundation

/// Item metadata from `op item list`. Contains no secret values.
public struct OPItem: Decodable, Hashable, Identifiable, Sendable {
    public struct Vault: Decodable, Hashable, Sendable {
        public let id: String
        public let name: String
    }

    public struct Link: Decodable, Hashable, Sendable {
        public let href: String
    }

    public let id: String
    public let title: String
    public let category: String
    public let vault: Vault
    /// For logins this is usually the username; for other categories a short summary.
    public let subtitle: String?
    public let urls: [Link]

    public init(id: String, title: String, category: String, vault: Vault, subtitle: String?, urls: [Link]) {
        self.id = id
        self.title = title
        self.category = category
        self.vault = vault
        self.subtitle = subtitle
        self.urls = urls
    }

    enum CodingKeys: String, CodingKey {
        case id, title, category, vault, urls
        case subtitle = "additional_information"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        category = try container.decode(String.self, forKey: .category)
        vault = try container.decode(Vault.self, forKey: .vault)
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        urls = try container.decodeIfPresent([Link].self, forKey: .urls) ?? []
    }

    public func matches(_ query: SearchQuery) -> Bool {
        query.matches([title, vault.name, subtitle ?? ""] + urls.map(\.href))
    }
}

/// Which secret to fetch from an item.
public enum OPField: String, CaseIterable, Sendable {
    case password
    case username
    case oneTimePassword

    public var displayName: String {
        switch self {
        case .password: "Password"
        case .username: "Username"
        case .oneTimePassword: "One-time code"
        }
    }

    /// Usernames are not secret; passwords and one-time codes are.
    public var isSecret: Bool { self != .username }
}

public enum OnePasswordError: Error, Equatable, LocalizedError {
    /// No `op` executable was found.
    case cliNotFound
    /// `op` exited non-zero. Carries its stderr, which never contains the secret.
    case commandFailed(String)
    /// `op` succeeded but returned an empty value (e.g. the item has no such field).
    case emptyValue(OPField)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .cliNotFound:
            "1Password CLI (op) not found. Install it with `brew install 1password-cli` and enable "
                + "Settings › Developer › Integrate with 1Password CLI in the 1Password app."
        case .commandFailed(let message):
            message.isEmpty ? "1Password CLI failed." : message
        case .emptyValue(let field):
            "This item has no \(field.displayName.lowercased())."
        case .timedOut:
            "1Password did not respond in time (was the unlock prompt dismissed?)."
        }
    }
}

/// Talks to 1Password through the official `op` CLI using desktop-app integration, so
/// unlocking happens via 1Password's own Touch ID / password prompt and no credentials
/// are ever handled or stored by Stash.
///
/// Contract:
/// - Secrets travel only over the subprocess's stdout pipe, never argv or disk.
/// - Item references use opaque vault/item IDs, so titles with special characters are safe.
public struct OnePasswordClient: Sendable {
    public static let defaultCandidates = ["/opt/homebrew/bin/op", "/usr/local/bin/op"]

    public let executable: URL
    let runner: any CommandRunning

    public init(executable: URL, runner: any CommandRunning) {
        self.executable = executable
        self.runner = runner
    }

    /// The first candidate path that is an executable file, if any.
    public static func locate(
        candidates: [String] = defaultCandidates,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> URL? {
        candidates.first(where: isExecutable).map { URL(filePath: $0) }
    }

    public func listItems() async throws -> [OPItem] {
        let data = try await run(["item", "list", "--format=json"])
        return try JSONDecoder().decode([OPItem].self, from: data)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    public func value(of field: OPField, for item: OPItem) async throws -> String {
        let data = try await run(Self.arguments(for: field, item: item))
        guard let raw = String(data: data, encoding: .utf8) else { throw OnePasswordError.emptyValue(field) }
        // `read --no-newline` returns the exact value; `--otp` appends a newline.
        let value = field == .oneTimePassword ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw
        guard !value.isEmpty else { throw OnePasswordError.emptyValue(field) }
        return value
    }

    static func arguments(for field: OPField, item: OPItem) -> [String] {
        switch field {
        case .password:
            ["read", "--no-newline", "op://\(item.vault.id)/\(item.id)/password"]
        case .username:
            ["read", "--no-newline", "op://\(item.vault.id)/\(item.id)/username"]
        case .oneTimePassword:
            ["item", "get", item.id, "--vault", item.vault.id, "--otp"]
        }
    }

    private func run(_ arguments: [String]) async throws -> Data {
        let output: CommandOutput
        do {
            output = try await runner.run(executable, arguments: arguments)
        } catch CommandError.timedOut {
            throw OnePasswordError.timedOut
        }
        guard output.status == 0 else {
            let message = String(decoding: output.stderr, as: UTF8.self)
            throw OnePasswordError.commandFailed(Self.cleaned(stderr: message))
        }
        return output.stdout
    }

    /// Strips `op`'s `[ERROR] yyyy/mm/dd hh:mm:ss ` prefix so messages read cleanly in the UI.
    static func cleaned(stderr: String) -> String {
        stderr
            .split(whereSeparator: \.isNewline)
            .map { line in
                guard let match = line.firstMatch(of: #/^\[ERROR\] \d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2} /#) else {
                    return String(line)
                }
                return String(line[match.range.upperBound...])
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
