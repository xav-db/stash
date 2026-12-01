import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Synthesises ⌘V into the frontmost app. Requires Accessibility permission.
@MainActor
enum Paster {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that links to Privacy & Security › Accessibility.
    static func requestTrust() {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt; the
        // constant itself is a mutable global that Swift 6 rejects as not concurrency-safe.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Opens System Settings › Privacy & Security › Accessibility. Unlike `requestTrust`, this
    /// also helps when a stale entry exists (macOS then shows no prompt at all).
    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        NSWorkspace.shared.open(url)
    }

    static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey = keyCodeTypingV()
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// The key that types "v" with ⌘ held on the current layout (Dvorak, AZERTY, …), so the
    /// synthetic ⌘V is read as paste. Falls back to the ANSI V key, which is also right for
    /// layouts that switch to QWERTY while ⌘ is down and for non-Latin layouts.
    private static func keyCodeTypingV() -> CGKeyCode {
        let fallback = CGKeyCode(kVK_ANSI_V)
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return fallback }
        let layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return layoutData.withUnsafeBytes { buffer in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return fallback
            }
            let commandState = UInt32((cmdKey >> 8) & 0xFF)
            return (0..<CGKeyCode(128)).first { code in
                var deadKeys: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, code, UInt16(kUCKeyActionDown), commandState, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
                return status == noErr && length == 1 && characters[0] == UniChar(UInt8(ascii: "v"))
            } ?? fallback
        }
    }
}
