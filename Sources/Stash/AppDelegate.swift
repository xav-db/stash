import AppKit
import StashCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let clipboard = ClipboardController()
    private let hotkeys = HotkeyCenter()
    private let secretGate = SecretGate()
    private lazy var clipboardModel = ClipboardPickerModel(clipboard: clipboard, gate: secretGate)
    private lazy var onePasswordModel = OnePasswordPickerModel(clipboard: clipboard)
    private lazy var clipboardPanel = PickerPanelController(
        model: clipboardModel, size: NSSize(width: 860, height: 560)
    ) { [clipboardModel] in
        ClipboardPickerView(model: clipboardModel)
    }
    private lazy var onePasswordPanel = PickerPanelController(
        model: onePasswordModel, size: NSSize(width: 860, height: 560)
    ) { [onePasswordModel] in
        OnePasswordPickerView(model: onePasswordModel)
    }
    private var statusItem: NSStatusItem?
    private var terminationSignal: (any DispatchSourceSignal)?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Preferences.register()
        // Only one Stash at a time: two copies would fight over the clipboard and hotkeys.
        let olderCopies = NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? ""
        ).filter { $0 != .current }
        olderCopies.forEach { $0.terminate() }
        // Route SIGTERM (pkill, logout, the install script) through normal termination so a
        // pending 1Password secret is still cleared from the clipboard.
        signal(SIGTERM, SIG_IGN)
        let terminationSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminationSignal.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        terminationSignal.resume()
        self.terminationSignal = terminationSignal
        clipboard.applyPreferences()
        NSApp.mainMenu = Self.makeMainMenu()
        clipboard.start()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Stash")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item

        hotkeys.onPress(.showClipboard) { [weak self] in self?.showClipboard() }
        hotkeys.onPress(.showOnePassword) { [weak self] in self?.showOnePassword() }
        hotkeys.onPress(.pinClipboard) { [weak self] in self?.pinClipboard() }
        // Register hotkeys once older copies have released theirs (force-quit after 3 s).
        Task { [hotkeys] in
            for _ in 0..<60 where olderCopies.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            olderCopies.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
            try? await Task.sleep(for: .milliseconds(olderCopies.isEmpty ? 0 : 100))
            hotkeys.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        clipboard.clearPendingSecret()
    }

    // MARK: Actions

    @objc private func showClipboard() {
        guard !clipboardPanel.isVisible else { return clipboardPanel.dismiss(.cancel) }
        clipboardPanel.show(returnTo: onePasswordPanel.handOff())
    }

    @objc private func showOnePassword() {
        guard !onePasswordPanel.isVisible else { return onePasswordPanel.dismiss(.cancel) }
        onePasswordPanel.show(returnTo: clipboardPanel.handOff())
    }

    @objc private func pinClipboard() {
        guard clipboard.pinCurrentClipboard() != nil else { return NSSound.beep() }
        NSSound(named: "Pop")?.play()
    }

    @objc private func togglePause() {
        clipboard.isPaused.toggle()
    }

    @objc private func clearHistory() {
        clipboard.clearHistory()
    }

    @objc private func copyPin(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
            let pin = clipboard.store.pins.first(where: { $0.id == id })
        else { return }
        guard let kind = pin.secretKind else { return clipboard.copy(pin.text) }
        Task {
            switch await secretGate.authorize("copy \(kind.article) \(kind.displayName)") {
            case .allowed: clipboard.copySecret(pin.text, clearAfter: Preferences.secretClearDelay)
            case .denied: break
            case .unavailable(let message):
                let alert = NSAlert()
                alert.messageText = "Couldn't copy the secret"
                alert.informativeText = message
                alert.runModal()
            }
        }
    }

    @objc private func grantAccessibility() {
        Paster.requestTrust()
        Paster.openAccessibilitySettings()
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentViewController: NSHostingController(
                    rootView: SettingsView(clipboard: clipboard, hotkeys: hotkeys, gate: secretGate)))
            window.title = "Stash Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Shortcut recording is scoped to a focused Settings window; otherwise every global
    /// hotkey would stay unregistered and keystrokes elsewhere would be captured.
    func windowDidResignKey(_ notification: Notification) {
        hotkeys.cancelRecording()
    }

    // MARK: Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if let error = clipboard.pinFileError {
            let item = NSMenuItem(title: "⚠︎ \(error)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            menu.addItem(.separator())
        }

        if !hotkeys.failures.isEmpty {
            let names = hotkeys.failures.map(\.title).sorted().joined(separator: ", ")
            let warning = item("⚠︎ Shortcut unavailable: \(names) — change in Settings", #selector(showSettings))
            menu.addItem(warning)
            menu.addItem(.separator())
        }
        menu.addItem(item("Clipboard History", #selector(showClipboard), shortcut: .showClipboard))
        menu.addItem(item("1Password…", #selector(showOnePassword), shortcut: .showOnePassword))
        menu.addItem(item("Pin Current Clipboard", #selector(pinClipboard), shortcut: .pinClipboard))

        let pins = clipboard.store.pins
        if !pins.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "Pins — click to copy", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for pin in pins.prefix(15) {
                // Secrets show their name or kind, never their value.
                let title = pin.secretKind.map { "🔒 " + (pin.label ?? $0.displayName) } ?? pin.title
                let entry = item(String(title.prefix(60)), #selector(copyPin(_:)))
                entry.representedObject = pin.id
                entry.toolTip = pin.secretKind == nil ? String(pin.text.prefix(500)) : nil
                menu.addItem(entry)
            }
        }

        menu.addItem(.separator())
        let pause = item("Pause Recording", #selector(togglePause))
        pause.state = clipboard.isPaused ? .on : .off
        menu.addItem(pause)
        menu.addItem(item("Clear History", #selector(clearHistory)))
        menu.addItem(.separator())
        if !Paster.isTrusted {
            menu.addItem(item("Enable Auto-Paste (Accessibility)…", #selector(grantAccessibility)))
        }
        let settings = item("Settings…", #selector(showSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(
            NSMenuItem(title: "Quit Stash", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector, shortcut: HotkeyAction? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.display(shortcut.flatMap(hotkeys.shortcut(for:)))
        return item
    }

    /// An accessory app shows no menu bar, but text fields still need the Edit menu's key
    /// equivalents (⌘X/⌘C/⌘V/⌘A/⌘Z) to work.
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}
