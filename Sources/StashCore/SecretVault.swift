import Foundation
import Security

/// Where the values of secret pins are kept, keyed by pin id. Lets ``PinFile`` keep secrets out
/// of `pins.json` (and so out of backups), and lets tests use an in-memory store.
///
/// Contract: `read` returns `nil` only when there is no entry for the id; any other failure
/// (locked keychain, access denied) throws, so callers never mistake "can't read" for "gone".
public protocol SecretVault: Sendable {
    func read(_ id: UUID) throws -> String?
    /// Creates or replaces the entry for `id`.
    func write(_ text: String, for id: UUID) throws
    /// Removes the entry for `id`; removing a missing entry is not an error.
    func delete(_ id: UUID) throws
    /// Every id with an entry.
    func ids() throws -> Set<UUID>
}

/// A ``SecretVault`` in the user's login Keychain: generic passwords under one service, one per
/// pin (account = pin id). The Keychain is encrypted with the login password, isn't synced to
/// iCloud for these items, and only Stash (by its code signature) can read them without asking.
public struct KeychainVault: SecretVault {
    public let service: String

    /// The vault Stash uses for pins.
    public static let pins = KeychainVault(service: "app.stash.Stash.pins")

    public init(service: String) {
        self.service = service
    }

    public struct Failure: Error, LocalizedError, Equatable {
        public let status: OSStatus

        public var errorDescription: String? {
            (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
        }
    }

    private func query(_ id: UUID? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let id { query[kSecAttrAccount as String] = id.uuidString }
        return query
    }

    public func read(_ id: UUID) throws -> String? {
        var query = query(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    public func write(_ text: String, for id: UUID) throws {
        let data = Data(text.utf8)
        let status = SecItemUpdate(query(id) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else {
            guard status == errSecSuccess else { throw Failure(status: status) }
            return
        }
        var item = query(id)
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "Stash pinned secret"
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure(status: added) }
    }

    public func delete(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    public func ids() throws -> Set<UUID> {
        var query = query()
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw Failure(status: status) }
        return Set(items.compactMap { ($0[kSecAttrAccount as String] as? String).flatMap(UUID.init(uuidString:)) })
    }
}
