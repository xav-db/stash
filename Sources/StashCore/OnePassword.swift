import Foundation
import Security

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

/// A field from `op item get --format=json`. Secret values are never taken from here; they
/// are read one at a time with ``OnePasswordClient/value(of:in:)``.
public struct OPItemField: Decodable, Hashable, Sendable {
    public struct Section: Decodable, Hashable, Sendable {
        public let id: String
        public let label: String?

        public init(id: String, label: String? = nil) {
            self.id = id
            self.label = label
        }
    }

    public let id: String
    public let type: String
    public let purpose: String?
    public let label: String?
    /// Plain-text value of a non-secret field, used only for display; copying always goes
    /// through `op` so 1Password's lock applies. Always `nil` for secrets: `op item get` JSON
    /// includes concealed values and TOTP seeds, and they are dropped at decode time so they are
    /// never kept or cached. (They do pass briefly through the subprocess output buffer, which
    /// Swift can't reliably wipe.)
    public let value: String?
    public let section: Section?
    /// True when 1Password reported the field as present but empty. Kept for secrets in place
    /// of their value, so empty secret fields can be hidden without retaining any content.
    public let isKnownEmpty: Bool

    public init(
        id: String, type: String, purpose: String? = nil, label: String? = nil, value: String? = nil,
        section: Section? = nil
    ) {
        self.id = id
        self.type = type
        self.purpose = purpose
        self.label = label
        self.section = section
        let secret = Self.isSecret(type: type, purpose: purpose)
        self.value = secret ? nil : value
        self.isKnownEmpty = value == ""
    }

    enum CodingKeys: String, CodingKey { case id, type, purpose, label, value, section }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        // A missing type is unknown, which classifies as secret (fail closed).
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        purpose = try container.decodeIfPresent(String.self, forKey: .purpose)
        label = try container.decodeIfPresent(String.self, forKey: .label)
        section = try? container.decodeIfPresent(Section.self, forKey: .section)
        // Some field types (addresses, …) carry objects; one odd field must not make the whole
        // item unreadable. Secret values are discarded immediately.
        let decoded = try? container.decodeIfPresent(String.self, forKey: .value)
        value = Self.isSecret(type: type, purpose: purpose) ? nil : decoded
        isKnownEmpty = decoded == ""
    }

    /// Types whose values are ordinary, displayable text. Everything else, including notes,
    /// unknown and future types, is treated as secret.
    static let plainTypes: Set<String> = ["STRING", "EMAIL", "URL", "PHONE", "DATE", "MONTH_YEAR", "MENU", "ADDRESS"]

    static func isSecret(type: String, purpose: String?) -> Bool {
        !plainTypes.contains(type) || purpose == "PASSWORD" || purpose == "NOTES"
    }

    /// Secrets are never displayed, always fetched on demand, and copied as concealed.
    public var isSecret: Bool { Self.isSecret(type: type, purpose: purpose) }

    public var isOneTimePassword: Bool { type == "OTP" }

    public var displayLabel: String {
        if purpose == "NOTES" { return "Notes" }
        if let label = label?.trimmingCharacters(in: .whitespaces), !label.isEmpty { return label }
        return switch purpose {
        case "USERNAME": "Username"
        case "PASSWORD": "Password"
        default: id
        }
    }

    /// Worth listing: anything not known to be empty. Secrets' values are unknown until read;
    /// structured values (e.g. addresses) have no string value but are readable.
    public var isListable: Bool { !isKnownEmpty }
}

struct OPItemDetails: Decodable, Sendable {
    let fields: [OPItemField]

    enum CodingKeys: String, CodingKey { case fields }

    init(from decoder: Decoder) throws {
        // Items with no fields omit the key entirely.
        fields =
            try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([OPItemField].self, forKey: .fields) ?? []
    }
}

/// The three one-keystroke actions on an item.
public enum OPQuickField: String, CaseIterable, Sendable {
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

    /// The actions an item with `fields` supports: those whose field exists and isn't known
    /// to be empty, in ``allCases`` order.
    public static func available(in fields: [OPItemField]) -> [OPQuickField] {
        allCases.filter { $0.resolve(in: fields)?.isListable == true }
    }

    /// Picks the field this action means in `fields`, preferring 1Password's own `purpose`.
    public func resolve(in fields: [OPItemField]) -> OPItemField? {
        switch self {
        case .username:
            let labels: Set<String> = ["username", "user name", "user", "email", "e-mail", "login"]
            return fields.first { $0.purpose == "USERNAME" }
                ?? fields.first { !$0.isSecret && labels.contains($0.label?.lowercased() ?? "") }
                ?? fields.first { $0.type == "EMAIL" }
        case .password:
            return fields.first { $0.purpose == "PASSWORD" }
                ?? fields.first { $0.type == "CONCEALED" && $0.label?.lowercased() == "password" }
                ?? fields.first { $0.type == "CONCEALED" }
        case .oneTimePassword:
            return fields.first(where: \.isOneTimePassword)
        }
    }
}

public enum OnePasswordError: Error, Equatable, LocalizedError {
    /// No `op` executable was found.
    case cliNotFound
    /// The `op` found isn't signed by 1Password, so Stash won't run it.
    case untrustedCLI(String)
    /// `op` exited non-zero. Carries its stderr, which never contains the secret.
    case commandFailed(String)
    /// The item has no field for this quick action.
    case missingField(OPQuickField)
    /// The field exists but `op` returned nothing for it.
    case emptyField(String)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .cliNotFound:
            "1Password CLI (op) not found. Install it with `brew install 1password-cli` and enable "
                + "Settings › Developer › Integrate with 1Password CLI in the 1Password app."
        case .untrustedCLI(let path):
            "\(path) isn't signed by 1Password, so Stash won't run it."
        case .commandFailed(let message):
            message.isEmpty ? "1Password CLI failed." : message
        case .missingField(let field):
            "This item has no \(field.displayName.lowercased())."
        case .emptyField(let label):
            "“\(label)” is empty."
        case .timedOut:
            "1Password did not respond in time (was the unlock prompt dismissed?)."
        }
    }
}

/// Talks to 1Password through the official `op` CLI using desktop-app integration, so
/// unlocking happens via 1Password's own Touch ID / password prompt and no credentials
/// are ever handled or stored by Stash.
///
/// Field IDs vary between items (imports, custom fields, non-Login categories), so fields
/// are always located from the item's field list rather than assumed.
///
/// Contract:
/// - Secrets travel only over the subprocess's stdout pipe, never argv or disk.
/// - Item references use opaque vault/item/field IDs, so titles with special characters are safe.
public struct OnePasswordClient: Sendable {
    public static let defaultCandidates = ["/opt/homebrew/bin/op", "/usr/local/bin/op"]

    public let executable: URL
    let runner: any CommandRunning

    public init(executable: URL, runner: any CommandRunning) {
        self.executable = executable
        self.runner = runner
    }

    /// Code requirement for binaries signed by 1Password (AgileBits Inc., team 2BUA8C4S2C).
    public static let signingRequirement = "anchor apple generic and certificate leaf[subject.OU] = \"2BUA8C4S2C\""

    /// Whether `executable` (after resolving symlinks, e.g. Homebrew's) carries a valid
    /// signature from 1Password. Stash hands `op` its 1Password session and pastes what it
    /// prints, so it refuses to run a lookalike planted on the path or in the op path setting.
    public static func isGenuine(_ executable: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(executable.resolvingSymlinksInPath() as CFURL, [], &code) == errSecSuccess,
            SecRequirementCreateWithString(signingRequirement as CFString, [], &requirement) == errSecSuccess,
            let code, let requirement
        else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement)
            == errSecSuccess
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

    /// Every field of `item`, in 1Password's order. Read without `--reveal`; secret values are
    /// never taken from here.
    public func fields(of item: OPItem) async throws -> [OPItemField] {
        let data = try await run(["item", "get", item.id, "--vault", item.vault.id, "--format=json"])
        return try JSONDecoder().decode(OPItemDetails.self, from: data).fields
    }

    /// Reads one field by ID, so no other secret is revealed. Always goes through `op`, even
    /// for values already shown, so a locked 1Password blocks copying.
    public func value(of field: OPItemField, in item: OPItem) async throws -> String {
        let value: String
        if field.isOneTimePassword {
            let reference = try Self.reference(to: field, in: item) + "?attribute=otp"
            let data = try await run(["read", "--no-newline", reference])
            value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } else {
            let data = try await run(["read", "--no-newline", try Self.reference(to: field, in: item)])
            value = String(data: data, encoding: .utf8) ?? ""
        }
        guard !value.isEmpty else { throw OnePasswordError.emptyField(field.displayLabel) }
        return value
    }

    /// Runs a quick action against an already-fetched field list.
    public func value(of quick: OPQuickField, in item: OPItem, fields: [OPItemField]) async throws -> String {
        guard let field = quick.resolve(in: fields) else { throw OnePasswordError.missingField(quick) }
        return try await value(of: field, in: item)
    }

    /// Fetches the field list, then runs a quick action.
    public func value(of quick: OPQuickField, for item: OPItem) async throws -> String {
        try await value(of: quick, in: item, fields: fields(of: item))
    }

    /// `op://vault/item/[section/]field`, all by ID. The section is included when it has a
    /// usable ID, since a field inside a custom section may not resolve without it.
    static func reference(to field: OPItemField, in item: OPItem) throws -> String {
        let section = field.section.map(\.id).flatMap { isSafeReferenceComponent($0) ? $0 : nil }
        let components = [item.vault.id, item.id] + (section.map { [$0] } ?? []) + [field.id]
        guard components.allSatisfy(isSafeReferenceComponent) else {
            throw OnePasswordError.commandFailed("Unsupported 1Password field ID “\(field.id)”.")
        }
        return "op://" + components.joined(separator: "/")
    }

    /// Generated vault/item/field IDs are alphanumeric; anything else could change the
    /// meaning of an `op://` reference, so it is refused.
    static func isSafeReferenceComponent(_ component: String) -> Bool {
        !component.isEmpty
            && component.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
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
