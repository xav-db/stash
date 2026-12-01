import AppKit
import Observation
import StashCore
import os

/// Owns clipboard state: watches the system pasteboard, records history, persists pins,
/// and writes values (including auto-expiring secrets) back to the pasteboard.
@MainActor @Observable
final class ClipboardController {
    private(set) var store: ClipStore
    var isPaused = false
    /// The most recent pin-file failure, shown in the menu so it is never silent.
    private(set) var pinFileError: String?

    @ObservationIgnored private let pasteboard = NSPasteboard.general
    @ObservationIgnored private let policy = ClipboardPolicy()
    @ObservationIgnored private let pinFile: PinFile?
    @ObservationIgnored private var lastChangeCount: Int
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var secretClearTask: Task<Void, Never>?
    @ObservationIgnored private var pendingSecretChangeCount: Int?
    @ObservationIgnored private let log = Logger(subsystem: "app.stash.Stash", category: "clipboard")

    init() {
        lastChangeCount = pasteboard.changeCount
        let (file, pins, error) = Self.loadPins()
        pinFile = file
        pinFileError = error
        store = ClipStore(historyLimit: Preferences.historyLimit, pins: pins)
    }

    func start() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func applyPreferences() {
        store.historyLimit = Preferences.historyLimit
    }

    // MARK: Pasteboard

    private func poll() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount
        guard !isPaused else { return }

        let types = pasteboard.types?.map(\.rawValue) ?? []
        let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard case .record = policy.decide(types: types, sourceBundleID: source),
            let text = pasteboard.string(forType: .string)
        else { return }
        store.record(text, at: .now)
    }

    /// Current pasteboard generation; changes on every write by any app.
    var changeCount: Int { pasteboard.changeCount }

    /// Writes plain text. The poller then records it like any other copy, which promotes it
    /// to the top of history (or leaves it alone if pinned).
    func copy(_ text: String) {
        cancelSecretClear()
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Writes a secret flagged as concealed and transient so neither Stash nor other
    /// well-behaved clipboard managers keep it, then clears it after `clearAfter` unless
    /// something else has been copied in the meantime.
    ///
    /// The secret and its flags are written as one pasteboard item in a single call, so no
    /// reader can observe the value without its flags, and `.currentHostOnly` keeps it off
    /// Universal Clipboard (other devices would never see the auto-clear).
    func copySecret(_ secret: String, clearAfter: Duration) {
        cancelSecretClear()
        let item = NSPasteboardItem()
        item.setString("", forType: .init(ClipboardPolicy.concealed))
        item.setString("", forType: .init(ClipboardPolicy.transient))
        item.setString(secret, forType: .string)
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.writeObjects([item])

        let written = pasteboard.changeCount
        pendingSecretChangeCount = written
        secretClearTask = Task { [weak self] in
            try? await Task.sleep(for: clearAfter)
            guard !Task.isCancelled else { return }
            self?.clearPendingSecret()
        }
    }

    /// Clears a secret Stash wrote if it is still on the clipboard. Called by the timer and
    /// on quit, so quitting never leaves a password behind.
    func clearPendingSecret() {
        defer { pendingSecretChangeCount = nil }
        guard let pendingSecretChangeCount, pasteboard.changeCount == pendingSecretChangeCount else { return }
        pasteboard.clearContents()
    }

    private func cancelSecretClear() {
        secretClearTask?.cancel()
        secretClearTask = nil
        pendingSecretChangeCount = nil
    }

    // MARK: Store mutations

    func pinCurrentClipboard() -> Pin? {
        let types = pasteboard.types?.map(\.rawValue) ?? []
        // Deliberately ignore the source-app rule: the user explicitly asked to pin this.
        guard policy.decide(types: types, sourceBundleID: nil) == .record,
            let text = pasteboard.string(forType: .string)
        else { return nil }
        return mutatePins { $0.pin(text: text, at: .now) }
    }

    @discardableResult
    func togglePin(_ entry: Entry) -> Bool {
        switch entry {
        case .pin(let pin): mutatePins { $0.unpin(pin.id, at: .now) }
        case .history(let item): mutatePins { $0.pin(historyID: item.id, at: .now) } != nil
        }
    }

    func rename(pin id: UUID, to label: String) {
        mutatePins { $0.rename(pin: id, to: label) }
    }

    func movePin(_ id: UUID, by offset: Int) {
        mutatePins { $0.movePin(id, by: offset) }
    }

    func remove(_ entry: Entry) {
        mutatePins { $0.remove(entry.id) }
    }

    func clearHistory() {
        store.clearHistory()
    }

    /// Applies a mutation and persists pins if they changed.
    @discardableResult
    private func mutatePins<Result>(_ body: (inout ClipStore) -> Result) -> Result {
        let before = store.pins
        let result = body(&store)
        guard store.pins != before, let pinFile else { return result }
        do {
            try pinFile.save(store.pins)
            pinFileError = nil
        } catch {
            log.error("Saving pins failed: \(error.localizedDescription, privacy: .public)")
            pinFileError = "Couldn't save pins: \(error.localizedDescription)"
        }
        return result
    }

    /// Loads pins. A corrupt file is moved aside (never overwritten) so the user can recover it.
    private static func loadPins() -> (PinFile?, [Pin], String?) {
        let file: PinFile
        do {
            file = try PinFile.standard()
        } catch {
            return (nil, [], "Pins are disabled: \(error.localizedDescription)")
        }
        do {
            return (file, try file.load(), nil)
        } catch {
            let stamp = Int(Date.now.timeIntervalSince1970)
            let backup = file.url.deletingPathExtension().appendingPathExtension("corrupt-\(stamp).json")
            do {
                try FileManager.default.moveItem(at: file.url, to: backup)
            } catch {
                // Keep the bad file in place and disable saving so it is never clobbered.
                return (nil, [], "Pins file unreadable and couldn't be moved aside: \(error.localizedDescription)")
            }
            return (file, [], "Pins file was unreadable; moved to \(backup.lastPathComponent).")
        }
    }
}
