import Foundation
import Testing

@testable import StashCore

private let t0 = Date(timeIntervalSince1970: 0)
private let t1 = Date(timeIntervalSince1970: 1)

@Suite struct ClipStoreTests {
    @Test func recordInsertsNewestFirstAndCapsAtLimit() {
        var store = ClipStore(historyLimit: 2)
        let r1 = store.record("a", at: t0)
        #expect(r1 == .inserted)
        let r2 = store.record("b", at: t0)
        #expect(r2 == .inserted)
        let r3 = store.record("c", at: t0)
        #expect(r3 == .inserted)
        #expect(store.history.map(\.text) == ["c", "b"])
    }

    @Test func recordPromotesDuplicateKeepingIdentity() {
        var store = ClipStore(historyLimit: 5)
        store.record("a", at: t0)
        store.record("b", at: t0)
        let id = store.history[1].id
        let r4 = store.record("a", at: t1)
        #expect(r4 == .promoted)
        #expect(store.history.map(\.text) == ["a", "b"])
        #expect(store.history[0].id == id)
        #expect(store.history[0].copiedAt == t1)
    }

    @Test(arguments: ["", " ", "\n\t "])
    func recordSkipsBlank(text: String) {
        var store = ClipStore(historyLimit: 5)
        let r5 = store.record(text, at: t0)
        #expect(r5 == .skipped(.blank))
        #expect(store.history.isEmpty)
    }

    @Test func recordSkipsOversizedButAcceptsExactLimit() {
        var store = ClipStore(historyLimit: 5)
        let limit = String(repeating: "x", count: ClipStore.maxTextBytes)
        let r6 = store.record(limit + "x", at: t0)
        #expect(r6 == .skipped(.tooLarge))
        let r7 = store.record(limit, at: t0)
        #expect(r7 == .inserted)
    }

    @Test func recordSkipsPinnedText() {
        var store = ClipStore(historyLimit: 5)
        store.pin(text: "zoom", at: t0)
        let r8 = store.record("zoom", at: t0)
        #expect(r8 == .skipped(.alreadyPinned))
        #expect(store.history.isEmpty)
    }

    @Test func pinFromHistoryMovesItem() throws {
        var store = ClipStore(historyLimit: 5)
        store.record("a", at: t0)
        store.record("b", at: t0)
        let pinValue = store.pin(historyID: store.history[1].id, at: t1)
        let pin = try #require(pinValue)
        #expect(pin.text == "a")
        #expect(pin.createdAt == t1)
        #expect(store.history.map(\.text) == ["b"])
        #expect(store.pins.map(\.text) == ["a"])
    }

    @Test func pinUnknownHistoryIDReturnsNil() {
        var store = ClipStore(historyLimit: 5)
        let r10 = store.pin(historyID: UUID(), at: t0)
        #expect(r10 == nil)
    }

    @Test func pinTextIsIdempotentAndUpdatesLabelOnlyWhenGiven() throws {
        var store = ClipStore(historyLimit: 5)
        let firstValue = store.pin(text: "x", label: "  Label ", at: t0)
        let first = try #require(firstValue)
        #expect(first.label == "Label")
        let againValue = store.pin(text: "x", at: t1)
        let again = try #require(againValue)
        #expect(again.id == first.id)
        #expect(again.label == "Label")
        let relabelledValue = store.pin(text: "x", label: "New", at: t1)
        let relabelled = try #require(relabelledValue)
        #expect(relabelled.label == "New")
        #expect(store.pins.count == 1)
    }

    @Test func pinRejectsBlankAndOversized() {
        var store = ClipStore(historyLimit: 5)
        let r14 = store.pin(text: "  ", at: t0)
        #expect(r14 == nil)
        let r15 = store.pin(text: String(repeating: "x", count: ClipStore.maxTextBytes + 1), at: t0)
        #expect(r15 == nil)
        #expect(store.pins.isEmpty)
    }

    @Test func pinBlankLabelBecomesNil() throws {
        var store = ClipStore(historyLimit: 5)
        let pinValue = store.pin(text: "x", label: "   ", at: t0)
        let pin = try #require(pinValue)
        #expect(pin.label == nil)
        #expect(pin.title == "x")
    }

    @Test func unpinMovesBackToTopOfHistoryRespectingLimit() throws {
        var store = ClipStore(historyLimit: 1)
        let pinValue = store.pin(text: "p", at: t0)
        let pin = try #require(pinValue)
        store.record("h", at: t0)
        let r18 = store.unpin(pin.id, at: t1)
        #expect(r18)
        #expect(store.pins.isEmpty)
        #expect(store.history.map(\.text) == ["p"])
        let r19 = store.unpin(pin.id, at: t1)
        #expect(!r19)
    }

    @Test func renameSetsAndClearsLabel() throws {
        var store = ClipStore(historyLimit: 5)
        let pinValue = store.pin(text: "x", at: t0)
        let pin = try #require(pinValue)
        let r21 = store.rename(pin: pin.id, to: " Zoom ")
        #expect(r21)
        #expect(store.pins[0].title == "Zoom")
        let r22 = store.rename(pin: pin.id, to: "")
        #expect(r22)
        #expect(store.pins[0].label == nil)
        let r23 = store.rename(pin: pin.id, to: nil)
        #expect(r23)
        let r24 = store.rename(pin: UUID(), to: "x")
        #expect(!r24)
    }

    @Test func movePinClampsAndReportsNoOp() {
        var store = ClipStore(historyLimit: 5)
        let ids = ["a", "b", "c"].compactMap { store.pin(text: $0, at: t0)?.id }
        let r25 = store.movePin(ids[0], by: 1)
        #expect(r25)
        #expect(store.pins.map(\.text) == ["b", "a", "c"])
        let r26 = store.movePin(ids[0], by: 99)
        #expect(r26)
        #expect(store.pins.map(\.text) == ["b", "c", "a"])
        let r27 = store.movePin(ids[0], by: 1)
        #expect(!r27)
        let r28 = store.movePin(ids[0], by: -99)
        #expect(r28)
        #expect(store.pins.map(\.text) == ["a", "b", "c"])
        let r29 = store.movePin(UUID(), by: 1)
        #expect(!r29)
    }

    @Test func removeDeletesPinsOrHistory() throws {
        var store = ClipStore(historyLimit: 5)
        let pinValue = store.pin(text: "p", at: t0)
        let pin = try #require(pinValue)
        store.record("h", at: t0)
        let r31 = store.remove(pin.id)
        #expect(r31)
        let r32 = store.remove(store.history[0].id)
        #expect(r32)
        #expect(store.pins.isEmpty && store.history.isEmpty)
        let r33 = store.remove(UUID())
        #expect(!r33)
    }

    @Test func clearHistoryKeepsPins() {
        var store = ClipStore(historyLimit: 5)
        store.pin(text: "p", at: t0)
        store.record("h", at: t0)
        store.clearHistory()
        #expect(store.history.isEmpty)
        #expect(store.pins.count == 1)
    }

    @Test func loweringLimitTruncatesHistory() {
        var store = ClipStore(historyLimit: 5)
        ["a", "b", "c"].forEach { store.record($0, at: t0) }
        store.historyLimit = 1
        #expect(store.history.map(\.text) == ["c"])
    }

    @Test func initDropsDuplicatePinTexts() {
        let pins = [Pin(text: "a", createdAt: t0), Pin(text: "a", label: "dup", createdAt: t0)]
        let store = ClipStore(historyLimit: 5, pins: pins)
        #expect(store.pins == [pins[0]])
    }

    @Test func entriesListPinsFirstAndFilterByLabelAndText() {
        var store = ClipStore(historyLimit: 5)
        store.pin(text: "https://zoom.us/j/1", label: "Standup", at: t0)
        store.pin(text: "https://github.com/me", label: "GitHub", at: t0)
        store.record("standup notes", at: t0)
        store.record("other", at: t0)

        #expect(
            store.entries(matching: "").map(\.text) == [
                "https://zoom.us/j/1", "https://github.com/me", "other", "standup notes",
            ])
        #expect(store.entries(matching: "STANDUP").map(\.text) == ["https://zoom.us/j/1", "standup notes"])
        #expect(store.entries(matching: "zoom standup").map(\.text) == ["https://zoom.us/j/1"])
        #expect(store.entries(matching: "nope").isEmpty)
    }

    @Test func entryExposesIDAndText() throws {
        var store = ClipStore(historyLimit: 5)
        let pinValue = store.pin(text: "p", at: t0)
        let pin = try #require(pinValue)
        store.record("h", at: t0)
        let entries = store.entries(matching: "")
        #expect(entries.map(\.id) == [pin.id, store.history[0].id])
        #expect(entries.map(\.text) == ["p", "h"])
    }
}

@Suite struct SearchQueryTests {
    @Test func emptyMatchesEverything() {
        #expect(SearchQuery("   ").matches("anything"))
        #expect(SearchQuery("").matches([]))
    }

    @Test func termsMayMatchDifferentHaystacks() {
        let query = SearchQuery("github work")
        #expect(query.matches("GitHub", "Work vault"))
        #expect(!query.matches("GitHub", "Personal"))
    }

    @Test func diacriticInsensitive() {
        #expect(SearchQuery("cafe").matches("Café"))
    }
}

@Suite struct ListCursorTests {
    @Test func emptyHasNoSelection() {
        var cursor = ListCursor(count: 0)
        #expect(cursor.index == nil)
        cursor.move(by: 1)
        #expect(cursor.index == nil)
        let selected = cursor.select(0)
        #expect(!selected)
    }

    @Test func movesAndClamps() {
        var cursor = ListCursor(count: 3)
        cursor.move(by: 1)
        #expect(cursor.index == 1)
        cursor.move(by: 5)
        #expect(cursor.index == 2)
        cursor.move(by: -5)
        #expect(cursor.index == 0)
    }

    @Test func selectValidatesBounds() {
        var cursor = ListCursor(count: 3)
        let inBounds = cursor.select(2)
        #expect(inBounds)
        #expect(cursor.index == 2)
        let past = cursor.select(3)
        let negative = cursor.select(-1)
        #expect(!past && !negative)
        #expect(cursor.index == 2)
    }

    @Test func resetSelectsFirst() {
        var cursor = ListCursor(count: 3)
        cursor.move(by: 2)
        cursor.reset(count: 5)
        #expect(cursor == ListCursor(count: 5))
    }

    @Test func resizeKeepsRowOrClamps() {
        var cursor = ListCursor(count: 5)
        cursor.move(by: 3)
        cursor.resize(count: 4)
        #expect(cursor.index == 3)
        cursor.resize(count: 2)
        #expect(cursor.index == 1)
        cursor.resize(count: 0)
        #expect(cursor.index == nil)
        cursor.resize(count: 3)
        #expect(cursor.index == 0)
    }
}
