import AppKit
import SwiftUI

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

    var isVisible: Bool { panel.isVisible }

    init(model: any PickerModel, size: NSSize, @ViewBuilder content: () -> some View) {
        self.model = model
        panel = PickerPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: true)
        super.init()

        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.delegate = self

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        let hosting = NSHostingView(rootView: content())
        hosting.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: background.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        panel.contentView = background

        model.dismiss = { [weak self] in self?.dismiss($0) }
    }

    func toggle() {
        isVisible ? dismiss(.cancel) : show()
    }

    func show() {
        guard !isVisible else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApp = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost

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
        if model.handleKey(event) { return true }
        guard event.keyCode == KeyCode.escape else { return false }
        dismiss(.cancel)
        return true
    }

    func dismiss(_ outcome: Dismissal) {
        guard isVisible else { return }
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        panel.orderOut(nil)
        model.didDismiss()

        let target = previousApp
        previousApp = nil
        guard let target else { return }
        target.activate()

        guard case .paste = outcome else { return }
        guard Paster.isTrusted else {
            // Copy already happened; ask once per launch for the permission auto-paste needs.
            if !didRequestAccessibility {
                didRequestAccessibility = true
                Paster.requestTrust()
            }
            return
        }
        // Give the target app a moment to become key before the synthetic ⌘V arrives.
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            Paster.pressCommandV()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard isVisible, !model.keepsOpenWhenInactive else { return }
        // Focus already moved elsewhere (a click on another window); don't steal it back.
        previousApp = nil
        dismiss(.cancel)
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
