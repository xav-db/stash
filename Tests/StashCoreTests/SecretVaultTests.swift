import Foundation
import Synchronization
import Testing

@testable import StashCore

/// In-memory ``SecretVault`` with switchable failures, for exercising every PinFile path.
final class MemoryVault: SecretVault {
    struct Broken: Error {}

    private let state = Mutex<(entries: [UUID: String], failReads: Bool, failWrites: Bool)>(([:], false, false))

    var entries: [UUID: String] { state.withLock { $0.entries } }
    func set(failReads: Bool = false, failWrites: Bool = false) {
        state.withLock {
            $0.failReads = failReads
            $0.failWrites = failWrites
        }
    }
    func remove(_ id: UUID) { _ = state.withLock { $0.entries.removeValue(forKey: id) } }

    func read(_ id: UUID) throws -> String? {
        try state.withLock {
            guard !$0.failReads else { throw Broken() }
            return $0.entries[id]
        }
    }
    func write(_ text: String, for id: UUID) throws {
        try state.withLock {
            guard !$0.failWrites else { throw Broken() }
            $0.entries[id] = text
        }
    }
    func delete(_ id: UUID) throws { _ = state.withLock { $0.entries.removeValue(forKey: id) } }
}

@Suite struct SecretPinStorageTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "stash-vault-\(UUID().uuidString)")
    let vault = MemoryVault()
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let key = fake("gh" + "p_", 36)
    var file: PinFile { PinFile(url: directory.appending(path: "pins.json"), vault: vault) }

    func cleanup() { try? FileManager.default.removeItem(at: directory) }
    func json() throws -> String { String(decoding: try Data(contentsOf: file.url), as: UTF8.self) }
    func writeJSON(_ text: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file.url)
    }

    @Test func secretsGoToTheVaultAndNeverIntoTheFile() throws {
        defer { cleanup() }
        let pins = [
            Pin(text: "zoom.us/j/1", label: "Standup", createdAt: now),
            Pin(text: key, createdAt: now),  // detected
            Pin(text: "hunter22", label: "Router password", createdAt: now),  // named
            Pin(text: "4821", createdAt: now, protection: .secret),  // marked
            Pin(text: fake("sk-", 40), createdAt: now, protection: .plain),  // unmarked by hand
        ]
        try file.save(pins)
        let stored = try json()
        for secret in [key, "hunter22", "4821"] { #expect(!stored.contains(secret)) }
        #expect(stored.contains("zoom.us"))  // JSON escapes "/"
        #expect(stored.contains(pins[4].text))
        #expect(vault.entries == [pins[1].id: key, pins[2].id: "hunter22", pins[3].id: "4821"])

        let loaded = try file.load()
        #expect(loaded.pins == pins)
        #expect(loaded.missingSecrets == 0)
        #expect(!loaded.needsMigration)
    }

    @Test func version1FilesLoadAndMigrate() throws {
        defer { cleanup() }
        // As written by Stash 1.0: every text in the file, no protection.
        try writeJSON(
            """
            [{"createdAt":"2026-12-01T10:00:00Z","id":"4C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61","text":"\(key)"},
             {"createdAt":"2026-12-01T10:00:00Z","id":"5C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61","label":"Wi-Fi pw","text":"hunter22"},
             {"createdAt":"2026-12-01T10:00:00Z","id":"6C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61","text":"zoom.us/j/1"}]
            """)
        let loaded = try file.load()
        #expect(loaded.pins.map(\.protection) == [.automatic, .automatic, .automatic])
        #expect(loaded.pins.map(\.secretKind) == [.githubToken, .namedSecret, nil])
        #expect(loaded.needsMigration)

        try file.save(loaded.pins)
        #expect(!(try json()).contains(key))
        #expect(!(try json()).contains("hunter22"))
        let reloaded = try file.load()
        #expect(reloaded.pins == loaded.pins)
        #expect(!reloaded.needsMigration)
    }

    @Test func unmarkingMovesTheTextBackAndCleansTheVault() throws {
        defer { cleanup() }
        var pin = Pin(text: "hunter22", createdAt: now, protection: .secret)
        try file.save([pin])
        #expect(vault.entries.count == 1)
        pin.protection = .plain
        try file.save([pin])
        #expect((try json()).contains("hunter22"))
        #expect(vault.entries.isEmpty)
        #expect(try file.load().pins == [pin])
    }

    @Test func deletingASecretPinRemovesItsVaultEntry() throws {
        defer { cleanup() }
        let secret = Pin(text: key, createdAt: now)
        let plain = Pin(text: "a", createdAt: now)
        try file.save([secret, plain])
        try file.save([plain])
        #expect(vault.entries.isEmpty)
    }

    @Test func aMissingVaultEntryIsSkippedAndCounted() throws {
        defer { cleanup() }
        let secret = Pin(text: key, createdAt: now)
        let plain = Pin(text: "a", createdAt: now)
        try file.save([secret, plain])
        vault.remove(secret.id)
        let loaded = try file.load()
        #expect(loaded.pins == [plain])
        #expect(loaded.missingSecrets == 1)
    }

    @Test func anUnreadableVaultThrowsAndLeavesTheFileAlone() throws {
        defer { cleanup() }
        try file.save([Pin(text: key, createdAt: now), Pin(text: "a", createdAt: now)])
        let before = try json()
        vault.set(failReads: true)
        #expect(throws: PinFile.LoadError.self) { try file.load() }
        #expect(try json() == before)
    }

    @Test func aFailedVaultWriteLeavesTheOldFile() throws {
        defer { cleanup() }
        try file.save([Pin(text: "a", createdAt: now)])
        let before = try json()
        vault.set(failWrites: true)
        #expect(throws: MemoryVault.Broken.self) { try file.save([Pin(text: key, createdAt: now)]) }
        #expect(try json() == before)
    }

    @Test func neverDeletesSecretsAnotherFileStillNeeds() throws {
        defer { cleanup() }
        // A file with a secret is moved aside as corrupt; Stash starts over and saves new pins.
        let secret = Pin(text: key, createdAt: now)
        try file.save([secret])
        try FileManager.default.moveItem(at: file.url, to: directory.appending(path: "pins.corrupt.json"))
        try file.save([Pin(text: "a", createdAt: now)])
        // The moved-aside file's secret is still recoverable.
        #expect(vault.entries == [secret.id: key])
    }

    @Test func entriesTheFileNeverReferencedAreLeftAlone() throws {
        defer { cleanup() }
        let stray = UUID()
        try vault.write("left by a crash between vault and file", for: stray)
        try file.save([Pin(text: "a", createdAt: now)])
        #expect(vault.entries[stray] != nil)
    }

    @Test func secrecyIsStickyWhenDetectionChanges() throws {
        defer { cleanup() }
        // Saved as secret by a version whose detector flagged it; today's detector doesn't.
        try writeJSON(
            #"[{"createdAt":"2026-12-01T10:00:00Z","id":"4C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61","protection":"automatic","textInKeychain":true}]"#
        )
        let id = UUID(uuidString: "4C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61")!
        try vault.write("plain-looking value", for: id)
        let loaded = try file.load()
        #expect(loaded.pins.first?.protection == .secret)
        #expect(loaded.pins.first?.secretKind == .markedSecret)
        try file.save(loaded.pins)
        #expect(!(try json()).contains("plain-looking value"))
        #expect(vault.entries[id] == "plain-looking value")
    }

    @Test func aFailedFileWriteRemovesTheNewVaultEntries() throws {
        defer { cleanup() }
        let existing = Pin(text: key, createdAt: now)
        try file.save([existing])
        // Make the file unwritable by putting a directory where the temp file's parent is.
        let blocked = PinFile(url: directory.appending(path: "pins.json/inside"), vault: vault)
        let fresh = Pin(text: fake("np" + "m_", 36), createdAt: now)
        #expect(throws: (any Error).self) { try blocked.save([fresh]) }
        #expect(vault.entries[fresh.id] == nil)
        #expect(vault.entries[existing.id] == key)  // untouched
    }

    @Test func unchangedSecretsAreNotRewritten() throws {
        defer { cleanup() }
        let secret = Pin(text: key, createdAt: now)
        try file.save([secret])
        vault.set(failWrites: true)
        // Renaming another pin shouldn't touch the vault at all.
        try file.save([secret, Pin(text: "a", createdAt: now)])
        #expect(try file.load().pins.count == 2)
    }

    @Test func anEntryWithNoTextIsCorrupt() throws {
        defer { cleanup() }
        try writeJSON(#"[{"createdAt":"2026-12-01T10:00:00Z","id":"4C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61"}]"#)
        #expect(throws: DecodingError.self) { try file.load() }
    }

    @Test func anUnknownProtectionIsCorrupt() throws {
        defer { cleanup() }
        try writeJSON(
            #"[{"createdAt":"2026-12-01T10:00:00Z","id":"4C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61","text":"a","protection":"maybe"}]"#
        )
        #expect(throws: DecodingError.self) { try file.load() }
    }

    @Test func loadErrorExplainsItself() {
        #expect(PinFile.LoadError.vaultUnavailable("locked").errorDescription?.contains("locked") == true)
    }
}

/// The real login Keychain, under a throwaway service that is removed afterwards.
@Suite struct KeychainVaultTests {
    @Test func roundTrip() throws {
        let vault = KeychainVault(service: "app.stash.Stash.tests.\(UUID().uuidString)")
        let a = UUID()
        let b = UUID()
        defer {
            try? vault.delete(a)
            try? vault.delete(b)
        }
        #expect(try vault.read(a) == nil)
        try vault.write("first", for: a)
        try vault.write("second", for: a)  // replaces
        try vault.write("other ✓", for: b)
        #expect(try vault.read(a) == "second")
        #expect(try vault.read(b) == "other ✓")
        try vault.delete(a)
        try vault.delete(a)  // deleting a missing entry is fine
        #expect(try vault.read(a) == nil)
        #expect(try vault.read(b) == "other ✓")
    }

    @Test func failureExplainsItself() {
        #expect(KeychainVault.Failure(status: -25300).errorDescription?.isEmpty == false)
    }
}
