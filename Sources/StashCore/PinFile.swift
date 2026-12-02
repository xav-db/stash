import Foundation

/// Reads and writes pins as JSON at a fixed location, readable only by the current user. The
/// values of secret pins live in a ``SecretVault`` (the Keychain), never in the file.
///
/// Contract:
/// - The parent directory is created with mode `0700` and the file is written atomically
///   with mode `0600`, so a crash mid-write never leaves a truncated file.
/// - A pin whose ``Pin/secretKind`` is non-nil is saved with its text in the vault and only its
///   id, label and protection in the file. Plain pins keep their text in the file.
/// - `save` writes the vault first, then the file, then removes the vault entries that the
///   previous file referenced and the new one doesn't, so a crash at any point leaves a file
///   whose pins can all be read. Entries the previous file didn't reference (e.g. from a file
///   that was moved aside as corrupt) are never deleted: losing a secret is worse than keeping
///   a stray Keychain item.
/// - A missing file loads as an empty list. A corrupt file throws `DecodingError` (the caller
///   moves it aside). A vault that can't be read throws ``LoadError/vaultUnavailable(_:)``
///   instead, so the caller keeps the file and never saves over it.
/// - A secret whose vault entry is gone (e.g. the Keychain was reset) is skipped and counted in
///   ``Loaded/missingSecrets``; the other pins still load.
/// - Secrecy is sticky: a pin stored in the vault stays secret on load even if today's detector
///   no longer flags it. Only marking it plain (`.plain`) moves its text back into the file.
public struct PinFile: Sendable {
    public let url: URL
    public let vault: any SecretVault

    public init(url: URL, vault: any SecretVault) {
        self.url = url
        self.vault = vault
    }

    /// `~/Library/Application Support/Stash/pins.json`, with secrets in the login Keychain.
    public static func standard(fileManager: FileManager = .default) throws -> PinFile {
        let support = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return PinFile(url: support.appending(path: "Stash/pins.json"), vault: KeychainVault.pins)
    }

    public struct Loaded: Equatable, Sendable {
        public let pins: [Pin]
        /// Secret pins skipped because their vault entry no longer exists.
        public let missingSecrets: Int
        /// The file stores some pin's text in the wrong place (a secret in plain text, e.g. from
        /// before the vault existed, or a plain pin in the vault); saving fixes it.
        public let needsMigration: Bool
    }

    public enum LoadError: Error, LocalizedError, Equatable {
        case vaultUnavailable(String)

        public var errorDescription: String? {
            switch self {
            case .vaultUnavailable(let reason): "Couldn't read pinned secrets from the Keychain: \(reason)"
            }
        }
    }

    public func load() throws -> Loaded {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return Loaded(pins: [], missingSecrets: 0, needsMigration: false)
        }
        let stored = try Self.decoder.decode([StoredPin].self, from: data)
        var missing = 0
        var needsMigration = false
        let pins: [Pin] = try stored.compactMap { entry in
            let text: String
            if entry.textInKeychain == true {
                let secret: String?
                do {
                    secret = try vault.read(entry.id)
                } catch {
                    throw LoadError.vaultUnavailable(error.localizedDescription)
                }
                guard let secret else {
                    missing += 1
                    return nil
                }
                text = secret
            } else {
                guard let plain = entry.text else {
                    throw DecodingError.dataCorrupted(
                        .init(codingPath: [], debugDescription: "Pin \(entry.id) has no text"))
                }
                text = plain
            }
            var pin = Pin(
                id: entry.id, text: text, label: entry.label, createdAt: entry.createdAt,
                // Pins saved before protection existed (v1.0.0) use automatic detection.
                protection: entry.protection ?? .automatic)
            if entry.textInKeychain == true, pin.secretKind == nil, pin.protection == .automatic {
                pin.protection = .secret
            }
            if (pin.secretKind != nil) != (entry.textInKeychain == true) { needsMigration = true }
            return pin
        }
        return Loaded(pins: pins, missingSecrets: missing, needsMigration: needsMigration)
    }

    public func save(_ pins: [Pin]) throws {
        let secretIDs = Set(pins.filter { $0.secretKind != nil }.map(\.id))
        let previouslyInVault = vaultIDsInFile()
        // A pin's text never changes, so entries the file already points to are left as they are.
        let added = secretIDs.subtracting(previouslyInVault)
        for pin in pins where added.contains(pin.id) {
            try vault.write(pin.text, for: pin.id)
        }
        do {
            try writeFile(
                pins.map { pin in
                    let secret = secretIDs.contains(pin.id)
                    return StoredPin(
                        id: pin.id, text: secret ? nil : pin.text, textInKeychain: secret ? true : nil,
                        label: pin.label, createdAt: pin.createdAt, protection: pin.protection)
                })
        } catch {
            // The old file still holds these texts itself; don't leave copies in the vault.
            for id in added { try? vault.delete(id) }
            throw error
        }
        // Best effort: an entry that fails to delete stays in the Keychain, unused.
        for orphan in previouslyInVault.subtracting(secretIDs) {
            try? vault.delete(orphan)
        }
    }

    /// Ids whose text the current file keeps in the vault; empty if it is missing or unreadable.
    private func vaultIDsInFile() -> Set<UUID> {
        guard let data = try? Data(contentsOf: url), let stored = try? Self.decoder.decode([StoredPin].self, from: data)
        else { return [] }
        return Set(stored.filter { $0.textInKeychain == true }.map(\.id))
    }

    private func writeFile(_ stored: [StoredPin]) throws {
        let fileManager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let data = try Self.encoder.encode(stored)
        // Write to a private temp file first, then swap it in, so the file is never
        // world-readable even for an instant and never partially written.
        let temp = directory.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard fileManager.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600])
        else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temp.path])
        }
        // rename(2) atomically replaces any existing file on the same volume.
        guard rename(temp.path, url.path) == 0 else {
            let code = errno
            try? fileManager.removeItem(at: temp)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    /// One pin as written to disk. `text` is absent when `textInKeychain` is true.
    private struct StoredPin: Codable {
        let id: UUID
        let text: String?
        let textInKeychain: Bool?
        let label: String?
        let createdAt: Date
        let protection: Pin.Protection?
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
