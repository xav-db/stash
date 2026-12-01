import Foundation
import Testing

@testable import StashCore

@Suite struct ShortcutTests {
    @Test func requiresCommandOrControl() {
        #expect(Shortcut(keyCode: 9, modifiers: [], key: "V") == nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.shift], key: "V") == nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.option], key: "V") == nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.option, .shift], key: "V") == nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.control], key: "V") != nil)
        #expect(Shortcut(keyCode: 9, modifiers: [.command, .option], key: "V") != nil)
    }

    @Test(arguments: [UInt32(0), 6, 7, 8, 9])
    func rejectsBareCommandEditingKeys(keyCode: UInt32) {
        #expect(Shortcut(keyCode: keyCode, modifiers: [.command], key: "K") == nil)
        #expect(Shortcut(keyCode: keyCode, modifiers: [.command, .shift], key: "K") != nil)
        #expect(Shortcut(keyCode: keyCode, modifiers: [.control], key: "K") != nil)
    }

    @Test(arguments: ["v", "C", "x", "A", "z"])
    func rejectsBareCommandEditingLettersOnOtherLayouts(letter: String) {
        // e.g. Dvorak: the physical key at kVK_ANSI_K types "v".
        #expect(Shortcut(keyCode: 40, modifiers: [.command], key: letter) == nil)
        #expect(Shortcut(keyCode: 40, modifiers: [.command, .option], key: letter) != nil)
    }

    @Test func equalityIgnoresDisplayName() throws {
        let a = try #require(Shortcut(keyCode: 9, modifiers: [.command, .option], key: "V"))
        let b = try #require(Shortcut(keyCode: 9, modifiers: [.command, .option], key: "Ü"))
        let c = try #require(Shortcut(keyCode: 9, modifiers: [.command, .control], key: "V"))
        #expect(a == b)
        #expect(Set([a, b]).count == 1)
        #expect(a != c)
    }

    @Test func allowsOtherBareCommandKeys() {
        #expect(Shortcut(keyCode: 40, modifiers: [.command], key: "K") != nil)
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
        ([.option, .command], 2304),
        ([.control], 4096),
        ([.control, .option, .shift, .command], 6912),
    ]

    @Test(arguments: carbonCases)
    func carbonModifierBits(modifiers: Shortcut.Modifiers, expected: UInt32) throws {
        let shortcut = try #require(Shortcut(keyCode: 40, modifiers: modifiers, key: "K"))
        #expect(shortcut.carbonModifiers == expected)
    }

    @Test func codableRoundTrip() throws {
        let shortcut = HotkeyAction.pinClipboard.defaultShortcut
        let data = try JSONEncoder().encode(shortcut)
        #expect(try JSONDecoder().decode(Shortcut.self, from: data) == shortcut)
    }

    @Test(arguments: [
        #"{"keyCode":9,"modifiers":4,"key":"V"}"#,  // ⇧ only
        #"{"keyCode":9,"modifiers":2,"key":"V"}"#,  // ⌥ only
        #"{"keyCode":9,"modifiers":8,"key":"V"}"#,  // bare ⌘V
        #"{"keyCode":9,"modifiers":8,"key":""}"#,
    ])
    func decodingRejectsInvalidShortcut(json: String) {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Shortcut.self, from: Data(json.utf8)) }
    }

    @Test func defaultsAreDistinctAndTitled() {
        let defaults = HotkeyAction.allCases.map(\.defaultShortcut)
        #expect(Set(defaults).count == defaults.count)
        #expect(defaults.map(\.displayString) == ["⌥⌘V", "⌥⌘P", "⌥⇧⌘S"])
        #expect(HotkeyAction.allCases.allSatisfy { !$0.title.isEmpty })
    }
}
