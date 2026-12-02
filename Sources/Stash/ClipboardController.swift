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
    /// Keeps a lazily provided secret alive while the pasteboard may still ask for it.
    @ObservationIgnored private var secretProvider: SecretProvider?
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
        // Checked without mutating first, so observers only hear about real changes.
        if store.hasExpiredSecrets(now: .now) { store.expireSecrets(now: .now) }
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount
        guard !isPaused else { return }

        let types = pasteboard.types?.map(\.rawValue) ?? []
        let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard case .record = policy.decide(types: types, sourceBundleID: source),
            let text = pasteboard.string(forType: .string),
            // Types and text are read separately; if another write landed in between, the
            // flags checked above may not belong to this text. The next poll sees the new one.
            pasteboard.changeCount == changeCount
        else { return }
        store.record(text, at: .now)
    }

    /// Current pasteboard generation; changes on every write by any app.
    var changeCount: Int { pasteboard.changeCount }

    /// Writes plain text. The poller then records it like any other copy, which promotes it
    /// to the top of history (or leaves it alone if pinned).
    ///
    /// `.currentHostOnly` keeps it off Universal Clipboard: Stash never sends history, pins or
    /// 1Password fields to other devices. (What other apps copy is up to macOS and Handoff.)
    func copy(_ text: String) {
        cancelSecretClear()
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
    }

    /// Writes a secret flagged as concealed and transient so neither Stash nor other
    /// well-behaved clipboard managers keep it, then clears it after `clearAfter` unless
    /// something else has been copied in the meantime.
    ///
    /// The secret and its flags are written as one pasteboard item in a single call, so no
    /// reader can observe the value without its flags, and `.currentHostOnly` keeps it off
    /// Universal Clipboard (other devices would never see the auto-clear).
    ///
    /// The text is always handed over lazily: the pasteboard only promises it and asks Stash
    /// when an app reads it, so if Stash crashes or is force-quit before the timer runs, the
    /// promise dies with it instead of leaving the secret on the clipboard.
    ///
    /// `onFirstRead` runs (on the main actor, shortly after) once an app has actually read it,
    /// e.g. when the target app handles ⌘V. Used to copy a one-time code right after the
    /// password has really been pasted, rather than guessing with a timer.
    func copySecret(_ secret: String, clearAfter: Duration, onFirstRead: (@MainActor () -> Void)? = nil) {
        cancelSecretClear()
        let item = NSPasteboardItem()
        item.setString("", forType: .init(ClipboardPolicy.concealed))
        item.setString("", forType: .init(ClipboardPolicy.transient))
        let provider = SecretProvider(secret: secret, onFirstRead: onFirstRead)
        item.setDataProvider(provider, forTypes: [.string])
        secretProvider = provider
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
        secretProvider = nil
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

    /// Marks an entry secret or not. History stays in memory (never pinned to disk by this).
    /// Callers authenticate before making a secret `.plain`.
    func setProtection(of entry: Entry, to protection: Pin.Protection) {
        switch entry {
        case .pin(let pin): mutatePins { $0.setProtection(pin: pin.id, to: protection) }
        case .history(let item): store.setProtection(history: item.id, to: protection, at: .now)
        }
    }

    @discardableResult
    func rename(pin id: UUID, to label: String) -> Bool {
        mutatePins { $0.rename(pin: id, to: label) }
    }

    /// Pins a history item with a name. Returns the new pin's id.
    func pin(historyID id: UUID, label: String) -> UUID? {
        mutatePins { $0.pin(historyID: id, label: label, at: .now)?.id }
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
    /// If the Keychain can't be read, the file is left alone and saving is disabled for this run,
    /// so pins whose secrets couldn't be loaded are never saved over.
    private static func loadPins() -> (PinFile?, [Pin], String?) {
        let file: PinFile
        do {
            file = try PinFile.standard()
        } catch {
            return (nil, [], "Pins are disabled: \(error.localizedDescription)")
        }
        let loaded: PinFile.Loaded
        do {
            loaded = try file.load()
        } catch let error as PinFile.LoadError {
            return (nil, [], "\(error.localizedDescription) Pins are read-only until Stash restarts.")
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
        var message: String?
        if loaded.missingSecrets > 0 {
            // Keep a copy that still lists them, in case the old keychain comes back.
            let stamp = Int(Date.now.timeIntervalSince1970)
            let backup = file.url.deletingPathExtension().appendingPathExtension("missing-\(stamp).json")
            try? FileManager.default.copyItem(at: file.url, to: backup)
            message =
                "\(loaded.missingSecrets) pinned secret(s) weren't in the Keychain and were removed; "
                + "the old list is in \(backup.lastPathComponent)."
        }
        // Move secrets saved in plain text (before the Keychain was used) into the Keychain now.
        if loaded.needsMigration || loaded.missingSecrets > 0 {
            do {
                try file.save(loaded.pins)
            } catch {
                message = "Couldn't move pinned secrets into the Keychain: \(error.localizedDescription)"
            }
        }
        return (file, loaded.pins, message)
    }
}

/// Supplies a secret to the pasteboard on demand and reports the first read.
private final class SecretProvider: NSObject, NSPasteboardItemDataProvider {
    private let secret: String
    private var onFirstRead: (@MainActor () -> Void)?

    init(secret: String, onFirstRead: (@MainActor () -> Void)?) {
        self.secret = secret
        self.onFirstRead = onFirstRead
    }

    func pasteboard(
        _ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType
    ) {
        item.setString(secret, forType: type)
        guard let callback = onFirstRead else { return }
        onFirstRead = nil
        // Don't touch the pasteboard while it is mid-read; let the reader finish first.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            callback()
        }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {}
}
