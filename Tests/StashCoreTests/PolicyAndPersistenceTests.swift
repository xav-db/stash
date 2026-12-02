import Foundation
import Testing

@testable import StashCore

@Suite struct ClipboardPolicyTests {
    let policy = ClipboardPolicy()
    let text = ClipboardPolicy.plainText

    @Test func recordsPlainText() {
        #expect(policy.decide(types: [text, "public.html"], sourceBundleID: "com.apple.Safari") == .record)
        #expect(policy.decide(types: [text], sourceBundleID: nil) == .record)
    }

    @Test(arguments: Array(ClipboardPolicy.concealedTypes))
    func skipsConcealed(type: String) {
        #expect(policy.decide(types: [text, type], sourceBundleID: nil) == .skip(.concealed))
    }

    @Test(arguments: Array(ClipboardPolicy.transientTypes))
    func skipsTransient(type: String) {
        #expect(policy.decide(types: [text, type], sourceBundleID: nil) == .skip(.transient))
    }

    @Test func stashSecretMarkersAreRecognised() {
        // Exactly what ClipboardController.copySecret writes.
        let types = [ClipboardPolicy.concealed, ClipboardPolicy.transient, text]
        #expect(policy.decide(types: types, sourceBundleID: nil) == .skip(.concealed))
        #expect(policy.decide(types: [text, ClipboardPolicy.transient], sourceBundleID: nil) == .skip(.transient))
    }

    @Test func concealedWinsOverTransient() {
        let types = [text, "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]
        #expect(policy.decide(types: types, sourceBundleID: nil) == .skip(.concealed))
    }

    @Test(arguments: Array(ClipboardPolicy.defaultIgnoredApps))
    func skipsIgnoredApps(bundleID: String) {
        #expect(policy.decide(types: [text], sourceBundleID: bundleID) == .skip(.ignoredApp(bundleID)))
    }

    @Test func customIgnoreList() {
        let custom = ClipboardPolicy(ignoredApps: ["com.example"])
        #expect(custom.decide(types: [text], sourceBundleID: "com.example") == .skip(.ignoredApp("com.example")))
        #expect(custom.decide(types: [text], sourceBundleID: "com.1password.1password") == .record)
    }

    @Test func skipsNonTextAndFiles() {
        #expect(policy.decide(types: ["public.png"], sourceBundleID: nil) == .skip(.unsupportedContent))
        #expect(policy.decide(types: [], sourceBundleID: nil) == .skip(.unsupportedContent))
        #expect(
            policy.decide(types: [text, ClipboardPolicy.fileURL], sourceBundleID: "com.apple.finder")
                == .skip(.unsupportedContent))
    }
}

@Suite struct PinFileTests {
    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "stash-tests-\(UUID().uuidString)")
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func missingFileLoadsEmpty() throws {
        defer { cleanup() }
        #expect(try PinFile(url: directory.appending(path: "pins.json"), vault: MemoryVault()).load().pins.isEmpty)
    }

    @Test func roundTripsWithPrivatePermissions() throws {
        defer { cleanup() }
        let file = PinFile(url: directory.appending(path: "nested/pins.json"), vault: MemoryVault())
        let pins = [
            Pin(text: "https://zoom.us/j/1", label: "Standup", createdAt: Date(timeIntervalSince1970: 1_700_000_000)),
            Pin(text: "multi\nline", createdAt: Date(timeIntervalSince1970: 1_700_000_001)),
        ]
        try file.save(pins)
        #expect(try file.load().pins == pins)

        let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        let dirAttributes = try FileManager.default.attributesOfItem(
            atPath: file.url.deletingLastPathComponent().path)
        #expect((dirAttributes[.posixPermissions] as? Int) == 0o700)
    }

    @Test func overwriteReplacesAndLeavesNoTempFiles() throws {
        defer { cleanup() }
        let file = PinFile(url: directory.appending(path: "pins.json"), vault: MemoryVault())
        try file.save([Pin(text: "a", createdAt: .distantPast)])
        try file.save([])
        #expect(try file.load().pins.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["pins.json"])
    }

    @Test func corruptFileThrowsInsteadOfReturningEmpty() throws {
        defer { cleanup() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "pins.json")
        try Data("{not json".utf8).write(to: url)
        #expect(throws: DecodingError.self) { try PinFile(url: url, vault: MemoryVault()).load() }
    }

    @Test func saveFailsWhenDirectoryIsAFile() throws {
        defer { cleanup() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let blocker = directory.appending(path: "blocker")
        try Data().write(to: blocker)
        #expect(throws: (any Error).self) {
            try PinFile(url: blocker.appending(path: "pins.json"), vault: MemoryVault()).save([])
        }
    }

    @Test func standardLocationIsInApplicationSupport() throws {
        let file = try PinFile.standard()
        #expect(file.url.path.hasSuffix("Application Support/Stash/pins.json"))
    }
}
