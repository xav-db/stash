import Testing

@testable import StashCore

private struct Thing: Identifiable, Equatable {
    let id: String
}

@Suite struct RecentItemsTests {
    @Test func useMovesToFrontWithoutDuplicates() {
        var recents = RecentItems()
        ["a", "b", "a", "c"].forEach { recents.use($0) }
        #expect(recents.ids == ["c", "a", "b"])
    }

    @Test func capacityIsEnforced() {
        var recents = RecentItems()
        (0..<(RecentItems.capacity + 5)).forEach { recents.use("\($0)") }
        #expect(recents.ids.count == RecentItems.capacity)
        #expect(recents.ids.first == "\(RecentItems.capacity + 4)")
    }

    @Test func initDedupesAndCaps() {
        let ids = ["a", "a", "b"] + (0..<RecentItems.capacity).map { "\($0)" }
        let recents = RecentItems(ids: ids)
        #expect(recents.ids.prefix(2) == ["a", "b"])
        #expect(recents.ids.count == RecentItems.capacity)
    }

    @Test func retainDropsMissingItems() {
        var recents = RecentItems(ids: ["a", "gone", "b"])
        recents.retain(["a", "b", "c"])
        #expect(recents.ids == ["a", "b"])
    }

    @Test func rankedPutsRecentFirstAndKeepsRestInOrder() {
        let items = ["a", "b", "c", "d"].map(Thing.init)
        let recents = RecentItems(ids: ["c", "zzz", "a"])
        #expect(recents.ranked(items).map(\.id) == ["c", "a", "b", "d"])
        #expect(RecentItems().ranked(items) == items)
        #expect(recents.ranked([Thing]()).isEmpty)
    }
}
