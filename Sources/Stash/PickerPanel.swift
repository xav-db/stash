import AppKit
import SwiftUI
import os

/// How a picker was closed.
enum Dismissal {
    case cancel
    /// A value was put on the clipboard and should be pasted into the previous app.
    case paste
    /// A value was put on the clipboard only.
    case copyOnly
}

/// A searchable list shown in a ``PickerPanelController``.
@MainActor
protocol PickerModel: AnyObject {
    /// Called on keyDown while the panel is key. Return `true` to swallow the event.
    func handleKey(_ event: NSEvent) -> Bool
    /// While `true` the panel stays open when it loses focus (e.g. a 1Password unlock prompt).
    var keepsOpenWhenInactive: Bool { get }
    func willShow()
    func didDismiss()
    /// Set by the panel controller; the model calls it to close the panel.
    var dismiss: (Dismissal) -> Void { get set }
    /// Set by the panel controller; the model calls it when ``keepsOpenWhenInactive`` turns
    /// false, so a panel that lost focus while busy is either refocused or closed.
    var settled: () -> Void { get set }
}

private final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// A Spotlight-style floating panel. Remembers which app was frontmost when it opened and
/// hands focus back to it on close, optionally pasting into it.
@MainActor
final class PickerPanelController: NSObject, NSWindowDelegate {
    private let panel: PickerPanel
    private let model: any PickerModel
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var didRequestAccessibility = false
    private let log = Logger(subsystem: "app.stash.Stash", category: "paste")
    /// Set when the user activates another app while the panel is open (unlock prompts from
    /// 1Password or system authentication agents don't count).
    private var switchedAway = false
    private var activationObserver: (any NSObjectProtocol)?

    var isVisible: Bool { panel.isVisible }

    init(model: any PickerModel, size: NSSize, @ViewBuilder content: () -> some View) {
        self.model = model
        panel = PickerPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        super.init()

        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Fully clear window: only the SwiftUI Liquid Glass shapes draw, and they render
        // their own edge highlights and shadow.
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.delegate = self

        let hosting = NSHostingView(rootView: content())
        hosting.sizingOptions = []
        panel.contentView = hosting

        model.dismiss = { [weak self] in self?.dismiss($0) }
        model.settled = { [weak self] in self?.settle() }
    }

    /// Opens the panel. `returnTo` carries the original target app over when switching from
    /// another picker (by then Stash itself is frontmost).
    func show(returnTo: NSRunningApplication? = nil) {
        guard !isVisible else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication
        let stashIsFrontmost = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        // A hand-off target is only trustworthy while Stash still has focus; if the user
        // moved to another app meanwhile, that app is the real target.
        previousApp = stashIsFrontmost ? returnTo : frontmost
        switchedAway = false
        let targetPID = previousApp?.processIdentifier
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isUserSwitch = app.map { Self.isUserSwitch($0, returningTo: targetPID) } ?? false
            MainActor.assumeIsolated {
                if isUserSwitch { self?.switchedAway = true }
            }
        }

        model.willShow()
        position()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let swallowed = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return swallowed ? nil : event
        }
    }

    /// Returns whether the event was consumed.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        // Let input methods (Japanese, Chinese, …) finish composing before we act on ⏎/arrows.
        if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        if model.handleKey(event) { return true }
        guard event.keyCode == KeyCode.escape else { return false }
        dismiss(.cancel)
        return true
    }

    /// Closes the panel without touching focus and returns the app it would have returned
    /// to, so another picker can take over.
    func handOff() -> NSRunningApplication? {
        guard isVisible else { return nil }
        let target = previousApp
        close()
        return target
    }

    func dismiss(_ outcome: Dismissal) {
        guard isVisible else { return }
        let target = previousApp
        close()
        guard let target else {
            if case .paste = outcome { log.notice("Paste skipped: no previous app to paste into") }
            return
        }
        target.activate()

        guard case .paste = outcome, Preferences.autoPaste else { return }
        guard Paster.isTrusted else {
            log.notice("Paste skipped: Accessibility permission missing; value was copied only")
            // The copy already happened. Say so every time, rather than failing silently: macOS
            // can drop the permission (e.g. a re-signed build) while Settings still shows it on.
            PasteNotice.show()
            // The system prompt only appears when there's no entry yet; ask once per launch.
            if !didRequestAccessibility {
                didRequestAccessibility = true
                Paster.requestTrust()
            }
            return
        }
        // Only paste once the target is really frontmost. Activation can be refused (e.g. the
        // user switched apps during a 1Password unlock), and a secret must never be typed
        // into whatever app happens to be in front instead; it simply stays copied.
        Task {
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(50))
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
                else { continue }
                try? await Task.sleep(for: .milliseconds(30))
                Paster.pressCommandV()
                return
            }
            log.notice("Paste skipped: target app never became frontmost; value was copied only")
        }
    }

    private func close() {
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        activationObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
        activationObserver = nil
        previousApp = nil
        panel.orderOut(nil)
        model.didDismiss()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard isVisible, !model.keepsOpenWhenInactive else { return }
        // Focus already moved elsewhere (a click on another window); don't steal it back.
        previousApp = nil
        dismiss(.cancel)
    }

    /// The model finished background work while the panel had lost focus. If only an unlock
    /// prompt took focus, bring the panel back (so results or errors are visible); if the user
    /// switched to another app or is working in another Stash window, close instead.
    private func settle() {
        guard isVisible, !panel.isKeyWindow, !model.keepsOpenWhenInactive else { return }
        let otherStashWindowIsKey = NSApp.keyWindow.map { $0 !== panel } ?? false
        guard !switchedAway, !otherStashWindowIsKey else {
            previousApp = nil
            return dismiss(.cancel)
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Regular apps other than Stash, 1Password and the app the picker was opened from.
    /// While the panel waits on 1Password, its approval/unlock prompts take focus, and when
    /// they close macOS hands focus back to the app the user was in; neither means the user
    /// moved on.
    nonisolated private static func isUserSwitch(_ app: NSRunningApplication, returningTo targetPID: pid_t?) -> Bool {
        let bundleID = app.bundleIdentifier ?? ""
        return app.activationPolicy == .regular
            && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            && app.processIdentifier != targetPID
            && !bundleID.hasPrefix("com.1password")
            && bundleID != "com.agilebits.onepassword7"
    }

    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return panel.center() }
        let size = panel.frame.size
        panel.setFrameOrigin(
            NSPoint(x: visible.midX - size.width / 2, y: visible.minY + visible.height * 0.72 - size.height / 2))
    }
}

/// Virtual key codes (layout-independent) used by the pickers.
enum KeyCode {
    static let returnKey: UInt16 = 36
    static let keypadEnter: UInt16 = 76
    static let escape: UInt16 = 53
    static let delete: UInt16 = 51
    static let upArrow: UInt16 = 126
    static let downArrow: UInt16 = 125
    static let leftArrow: UInt16 = 123
    static let rightArrow: UInt16 = 124
    static let tab: UInt16 = 48
    /// Digit row 1–9 (kVK_ANSI_1…9) by physical position, so ⌘1–9 works on any layout.
    /// Keypad 1–9 work too.
    static let digitRow: [UInt16: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
        83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9,
    ]
}

extension NSEvent {
    /// Modifiers relevant for shortcuts (ignores caps lock, fn, numeric pad flags).
    var shortcutModifiers: NSEvent.ModifierFlags {
        modifierFlags.intersection([.command, .shift, .option, .control])
    }

    /// The key's character with no modifiers applied (so ⇧⌘1 reads as "1", not "!").
    var baseCharacter: String? {
        characters(byApplyingModifiers: [])?.lowercased()
    }

    var isReturn: Bool { keyCode == KeyCode.returnKey || keyCode == KeyCode.keypadEnter }

    /// -1 / +1 for ↑/↓ and ⌃P/⌃N (emacs-style), otherwise `nil`. Ignores other modifiers.
    var verticalStep: Int? {
        switch (keyCode, shortcutModifiers) {
        case (KeyCode.upArrow, []): -1
        case (KeyCode.downArrow, []): 1
        case (_, [.control]) where baseCharacter == "p": -1
        case (_, [.control]) where baseCharacter == "n": 1
        default: nil
        }
    }
}
