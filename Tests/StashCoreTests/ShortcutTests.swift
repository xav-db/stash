import Foundation
import Testing

@testable import StashCore

@Suite struct ShortcutTests {
    @Test func requiresCommandOptionOrControl() {
        #expect(Shortcut(keyCode: 9, modifiers: [], key: "V") == nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.shift], key: "V") == nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.command], key: "V") != nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.option], key: "V") != nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.control], key: "V") != nil)
    }

    @Test func requiresKeyName() {
        #expect(Shortcut(keyCode: 9, modifiers: [.command], key: "") == nil)
    }

    @Test func displayUsesStandardModifierOrder() {
        let all = Shortcut(keyCode: 96, modifiers: [.command, .shift, .option, .control], key: "F5")
        #expect(all?.displayString == "⌃⌥⇧⌘F5")
    }

    static let carbonCases: [(Shortcut.Modifiers, UInt32)] = [
        ([.command], 256),
        ([.command, .shift], 768),
        ([.option], 2048),
        ([.control], 4096),
        ([.control, .option, .shift, .command], 6912),
    ]

    @Test(arguments: carbonCases)
    func carbonModifierBits(modifiers: Shortcut.Modifiers, expected: UInt32) throws {
        let shortcut = try #require(Shortcut(keyCode: 0, modifiers: modifiers, key: "A"))
        #expect(shortcut.carbonModifiers == expected)
    }

    @Test func codableRoundTrip() throws {
        let shortcut = HotkeyAction.pinClipboard.defaultShortcut
        let data = try JSONEncoder().encode(shortcut)
        #expect(try JSONDecoder().decode(Shortcut.self, from: data) == shortcut)
    }

    @Test func decodingRejectsInvalidShortcut() {
        let json = Data(#"{"keyCode":9,"modifiers":4,"key":"V"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Shortcut.self, from: json) }
    }

    @Test func defaultsAreDistinctAndTitled() {
        let defaults = HotkeyAction.allCases.map(\.defaultShortcut)
        #expect(Set(defaults).count == defaults.count)
        #expect(defaults.map(\.displayString) == ["⌥⌘V", "⌥⌘P", "⌥⇧⌘S"])
        #expect(HotkeyAction.allCases.allSatisfy { !$0.title.isEmpty })
    }
}
