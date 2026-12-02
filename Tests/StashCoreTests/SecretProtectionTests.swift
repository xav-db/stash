import Foundation
import Testing

@testable import StashCore

@Suite struct SecretProtectionTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let key = fake("gh" + "p_", 36)

    // MARK: Pins

    @Test func pinSecrecyFollowsTextNameAndManualMark() {
        let detected = Pin(text: key, createdAt: now)
        #expect(detected.secretKind == .githubToken)
        #expect(Pin(text: "hunter22", label: "Wi-Fi password", createdAt: now).secretKind == .namedSecret)
        #expect(Pin(text: "hunter22", label: "Wi-Fi", createdAt: now).secretKind == nil)
        #expect(Pin(text: "hunter22", createdAt: now, protection: .secret).secretKind == .markedSecret)
        // A manual mark keeps the detected kind's name.
        #expect(Pin(text: key, createdAt: now, protection: .secret).secretKind == .githubToken)
        #expect(Pin(text: key, label: "API key", createdAt: now, protection: .plain).secretKind == nil)
    }

    @Test func setProtection() {
        var store = ClipStore(historyLimit: 10)
        let pin = store.pin(text: "zoom.us/j/1", at: now)!
        let marked = store.setProtection(pin: pin.id, to: .secret)
        #expect(marked)
        #expect(store.pins[0].secretKind == .markedSecret)
        let unchanged = store.setProtection(pin: pin.id, to: .secret)
        #expect(!unchanged)
        let unmarked = store.setProtection(pin: pin.id, to: .plain)
        #expect(unmarked)
        #expect(store.pins[0].secretKind == nil)
        let missing = store.setProtection(pin: UUID(), to: .secret)
        #expect(!missing)
    }

    @Test func renamingNeverRevealsASecret() {
        var store = ClipStore(historyLimit: 10)
        let pin = store.pin(text: "hunter22", label: "DB password", at: now)!
        #expect(pin.secretKind == .namedSecret)
        store.rename(pin: pin.id, to: "DB")
        #expect(store.pins[0].label == "DB")
        #expect(store.pins[0].protection == .secret)
        #expect(store.pins[0].secretKind == .markedSecret)
        // Clearing the name doesn't reveal it either.
        store.rename(pin: pin.id, to: "")
        #expect(store.pins[0].secretKind == .markedSecret)
    }

    @Test func renamingCanMakeSomethingSecret() {
        var store = ClipStore(historyLimit: 10)
        let pin = store.pin(text: "hunter22", at: now)!
        store.rename(pin: pin.id, to: "Router pw")
        #expect(store.pins[0].protection == .automatic)
        #expect(store.pins[0].secretKind == .namedSecret)
    }

    @Test func renamingAPlainPinKeepsItPlain() {
        var store = ClipStore(historyLimit: 10)
        let pin = store.pin(text: "hunter22", at: now)!
        store.setProtection(pin: pin.id, to: .plain)
        store.rename(pin: pin.id, to: "Router password")
        #expect(store.pins[0].secretKind == nil)
    }

    @Test func unpinningKeepsTheSecretSecret() {
        var store = ClipStore(historyLimit: 10)
        let named = store.pin(text: "hunter22", label: "Router password", at: now)!
        store.unpin(named.id, at: now)
        #expect(store.history[0].text == "hunter22")
        #expect(store.history[0].secretKind == .namedSecret)

        let marked = store.pin(text: "meet.example.com/x", at: now)!
        store.setProtection(pin: marked.id, to: .secret)
        store.unpin(marked.id, at: now)
        #expect(store.history[0].secretKind == .markedSecret)
    }

    @Test func unpinningAPlainPinKeepsItVisible() {
        var store = ClipStore(historyLimit: 10)
        let pin = store.pin(text: key, at: now)!
        store.setProtection(pin: pin.id, to: .plain)
        store.unpin(pin.id, at: now)
        #expect(store.history[0].secretKind == nil)
    }

    @Test func pinningASecretFromHistoryKeepsItSecret() {
        var store = ClipStore(historyLimit: 10)
        // Detected: stays automatic (the text alone makes it secret).
        store.record(key, at: now)
        let detected = store.pin(historyID: store.history[0].id, at: now)!
        #expect(detected.protection == .automatic)
        #expect(detected.secretKind == .githubToken)

        // Secret only because of a pin's name that was since unpinned: re-pinning marks it secret.
        let named = store.pin(text: "hunter22", label: "Router password", at: now)!
        store.unpin(named.id, at: now)
        let repinned = store.pin(historyID: store.history[0].id, at: now)!
        #expect(repinned.label == nil)
        #expect(repinned.protection == .secret)
        #expect(repinned.secretKind == .markedSecret)
        #expect(store.pins.last == repinned)

        #expect(store.pin(historyID: UUID(), at: now) == nil)
    }

    @Test func pinningASecretByTextKeepsItSecret() {
        // The global "pin what you just copied" path pins by text, not by history id.
        var store = ClipStore(historyLimit: 10)
        let named = store.pin(text: "hunter22", label: "Router password", at: now)!
        store.unpin(named.id, at: now)
        let pinned = store.pin(text: "hunter22", at: now)!
        #expect(pinned.protection == .secret)
        #expect(store.history.isEmpty)
    }

    @Test func pinningFromHistoryWithAName() {
        var store = ClipStore(historyLimit: 10)
        store.record("zoom.us/j/1", at: now)
        let pin = store.pin(historyID: store.history[0].id, label: "  Standup ", at: now)!
        #expect(pin.label == "Standup")
        #expect(store.history.isEmpty)
    }

    @Test func markingHistoryKeepsItInMemory() {
        var store = ClipStore(historyLimit: 10)
        store.record("hunter22", at: now)
        store.record(key, at: now)
        let plainID = store.history[1].id
        let keyID = store.history[0].id

        let changed1 = store.setProtection(history: plainID, to: .secret, at: now)
        #expect(changed1)
        #expect(store.history[1].secretKind == .markedSecret)
        #expect(store.pins.isEmpty)  // never written to disk by marking

        let changed2 = store.setProtection(history: keyID, to: .plain, at: now)
        #expect(changed2)
        #expect(store.history[0].secretKind == nil)
        let changed3 = store.setProtection(history: keyID, to: .secret, at: now)
        #expect(changed3)
        #expect(store.history[0].secretKind == .githubToken)  // keeps its detected name
        let changed4 = store.setProtection(history: plainID, to: .automatic, at: now)
        #expect(changed4)
        #expect(store.history[1].secretKind == nil)
        let missing = store.setProtection(history: UUID(), to: .secret, at: now)
        #expect(!missing)
    }

    @Test func markingAnOldItemSecretDoesNotExpireIt() {
        var store = ClipStore(historyLimit: 10)
        store.record("hunter22", at: now)
        let marked = now.addingTimeInterval(15 * 60)
        store.setProtection(history: store.history[0].id, to: .secret, at: marked)
        store.expireSecrets(now: marked.addingTimeInterval(1))
        #expect(store.history.count == 1)
        store.expireSecrets(now: marked.addingTimeInterval(ClipStore.secretLifetime))
        #expect(store.history.isEmpty)
    }

    @Test func pinningAnUnmarkedItemKeepsItVisible() {
        var store = ClipStore(historyLimit: 10)
        store.record(key, at: now)
        store.setProtection(history: store.history[0].id, to: .plain, at: now)
        let pin = store.pin(historyID: store.history[0].id, at: now)!
        #expect(pin.protection == .plain)
        #expect(pin.secretKind == nil)
    }

    @Test func pinningPlainHistoryStaysAutomatic() {
        var store = ClipStore(historyLimit: 10)
        store.record("hello", at: now)
        #expect(store.pin(historyID: store.history[0].id, at: now)?.protection == .automatic)
    }

    @Test func containsFindsPinsAndHistory() {
        var store = ClipStore(historyLimit: 10)
        store.record("a", at: now)
        let pin = store.pin(text: "b", at: now)!
        #expect(store.contains(pin.id))
        #expect(store.contains(store.history[0].id))
        #expect(!store.contains(UUID()))
    }

    // MARK: History

    @Test func historyItemsAreClassifiedOnRecord() {
        var store = ClipStore(historyLimit: 10)
        store.record(key, at: now)
        store.record("hello", at: now)
        #expect(store.history.map(\.secretKind) == [nil, .githubToken])
        #expect(store.entries(matching: "").map(\.secretKind) == [nil, .githubToken])
    }

    @Test func secretsExpireFromHistoryButPinsStay() {
        var store = ClipStore(historyLimit: 10)
        store.record(key, at: now)
        store.record("hello", at: now)
        store.pin(text: fake("sk-", 40), at: now)
        let later = now.addingTimeInterval(ClipStore.secretLifetime - 1)
        #expect(!store.hasExpiredSecrets(now: later))
        store.expireSecrets(now: later)
        #expect(store.history.count == 2)

        let expired = now.addingTimeInterval(ClipStore.secretLifetime)
        #expect(store.hasExpiredSecrets(now: expired))
        store.expireSecrets(now: expired)
        #expect(store.history.map(\.text) == ["hello"])
        #expect(store.pins.count == 1)
        #expect(!store.hasExpiredSecrets(now: expired))
    }

    @Test func recopyingASecretRestartsItsLifetime() {
        var store = ClipStore(historyLimit: 10)
        store.record(key, at: now)
        store.record(key, at: now.addingTimeInterval(500))
        store.expireSecrets(now: now.addingTimeInterval(ClipStore.secretLifetime + 1))
        #expect(store.history.count == 1)
    }

    // MARK: Search

    @Test func searchNeverMatchesASecretsText() {
        var store = ClipStore(historyLimit: 10)
        store.record(key, at: now)
        store.pin(text: "hunter22", label: "Router password", at: now)
        store.pin(text: "hunter22 visible", at: now)
        #expect(store.entries(matching: "ghp").isEmpty)
        #expect(store.entries(matching: "hunter").map(\.text) == ["hunter22 visible"])
        // Found by kind and by label instead.
        #expect(store.entries(matching: "github token").map(\.text) == [key])
        #expect(store.entries(matching: "router").map(\.text) == ["hunter22"])
        #expect(store.entries(matching: "secret").map(\.text) == ["hunter22"])
        // An unnamed secret pin is found by its kind; Entry reports the pin's kind.
        store.pin(text: fake("np" + "m_", 36), at: now)
        let npm = store.entries(matching: "npm token")
        #expect(npm.count == 1)
        #expect(npm.first?.secretKind == .npmToken)
    }

    // MARK: Persistence

    @Test func protectionIsSavedAndDetectedKindIsNot() throws {
        let pins = [
            Pin(text: "a", createdAt: now, protection: .secret),
            Pin(text: key, label: "Token", createdAt: now, protection: .plain),
            Pin(text: "c", createdAt: now),
        ]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(pins)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("detectedKind"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([Pin].self, from: data)
        #expect(decoded == pins)
        #expect(decoded.map(\.protection) == [.secret, .plain, .automatic])
        #expect(decoded[1].detectedKind == .githubToken)
    }

    @Test func pinsSavedByVersion1LoadAsAutomatic() throws {
        let json = """
            [{"createdAt":"2026-12-01T10:00:00Z","id":"4C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61","text":"\(key)"},
             {"createdAt":"2026-12-01T10:00:00Z","id":"5C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61","label":"Wi-Fi pw","text":"x"}]
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let pins = try decoder.decode([Pin].self, from: Data(json.utf8))
        #expect(pins.map(\.protection) == [.automatic, .automatic])
        #expect(pins.map(\.secretKind) == [.githubToken, .namedSecret])
    }

    @Test func unknownProtectionValueFailsLoudly() {
        let json = """
            [{"createdAt":"2026-12-01T10:00:00Z","id":"4C7E9A65-3D51-4F3B-9A58-0C2B8D4E5F61","text":"a","protection":"maybe"}]
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // PinFile moves an unreadable file aside rather than overwriting it.
        #expect(throws: DecodingError.self) { try decoder.decode([Pin].self, from: Data(json.utf8)) }
    }
}
