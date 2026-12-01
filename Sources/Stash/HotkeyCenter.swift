import AppKit
import Carbon.HIToolbox
import Observation
import StashCore

/// Registers system-wide hotkeys with Carbon's `RegisterEventHotKey`, which needs no
/// Accessibility or Input Monitoring permission, and records new shortcuts from the keyboard.
@MainActor @Observable
final class HotkeyCenter {
    /// What a user has chosen for an action. Absent from defaults means "use the default".
    private enum Binding: Codable {
        case disabled
        case shortcut(Shortcut)
    }

    /// Actions whose shortcut could not be registered (usually taken by another app).
    private(set) var failures: Set<HotkeyAction> = []
    /// The action currently being recorded in Settings, if any.
    private(set) var recording: HotkeyAction?
    /// Bumped on every change so views and menus refresh.
    private(set) var revision = 0

    @ObservationIgnored private var handlers: [HotkeyAction: () -> Void] = [:]
    @ObservationIgnored private var registered: [EventHotKeyRef] = []
    @ObservationIgnored private var eventHandler: EventHandlerRef?
    @ObservationIgnored private var recordMonitor: Any?

    private static let signature: OSType = 0x5354_5348  // 'STSH'

    func onPress(_ action: HotkeyAction, perform handler: @escaping () -> Void) {
        handlers[action] = handler
    }

    func start() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
            // Carbon dispatches hotkey events on the main thread's event loop.
            MainActor.assumeIsolated { center.fire(hotKeyID) }
            return noErr
        }
        // The app delegate owns this object for the whole app run, so an unretained pointer
        // stays valid for as long as the handler is installed.
        InstallEventHandler(
            GetEventDispatcherTarget(), callback, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        registerAll()
    }

    // MARK: Bindings

    func shortcut(for action: HotkeyAction) -> Shortcut? {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey(action)),
            let binding = try? JSONDecoder().decode(Binding.self, from: data)
        else { return action.defaultShortcut }
        return switch binding {
        case .disabled: nil
        case .shortcut(let shortcut): shortcut
        }
    }

    func set(_ shortcut: Shortcut?, for action: HotkeyAction) {
        shortcut.map { releaseConflicts(with: $0, except: action) }
        saveBinding(shortcut.map(Binding.shortcut) ?? .disabled, for: action)
        registerAll()
    }

    /// One combination, one action: any other action using `shortcut` loses it.
    private func releaseConflicts(with shortcut: Shortcut, except action: HotkeyAction) {
        for other in HotkeyAction.allCases where other != action && self.shortcut(for: other) == shortcut {
            saveBinding(.disabled, for: other)
        }
    }

    private func saveBinding(_ binding: Binding, for action: HotkeyAction) {
        UserDefaults.standard.set(try? JSONEncoder().encode(binding), forKey: Self.defaultsKey(action))
    }

    func reset(_ action: HotkeyAction) {
        releaseConflicts(with: action.defaultShortcut, except: action)
        UserDefaults.standard.removeObject(forKey: Self.defaultsKey(action))
        registerAll()
    }

    private static func defaultsKey(_ action: HotkeyAction) -> String { "hotkey.\(action.rawValue)" }

    private func registerAll() {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        failures = []
        defer { revision += 1 }
        // While recording, hotkeys stay unregistered so the current combo can be captured.
        guard recording == nil else { return }

        for (index, action) in HotkeyAction.allCases.enumerated() {
            guard let shortcut = shortcut(for: action) else { continue }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                shortcut.keyCode, shortcut.carbonModifiers, EventHotKeyID(signature: Self.signature, id: UInt32(index)),
                GetEventDispatcherTarget(), 0, &ref)
            guard status == noErr, let ref else {
                failures.insert(action)
                continue
            }
            registered.append(ref)
        }
    }

    private func fire(_ id: EventHotKeyID) {
        guard id.signature == Self.signature, HotkeyAction.allCases.indices.contains(Int(id.id)) else { return }
        handlers[HotkeyAction.allCases[Int(id.id)]]?()
    }

    // MARK: Recording

    /// Captures the next key press as `action`'s shortcut. Esc cancels; ⌫ disables it.
    func beginRecording(_ action: HotkeyAction) {
        cancelRecording()
        recording = action
        registerAll()
        recordMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.record(event) ?? false }
            return consumed ? nil : event
        }
    }

    func cancelRecording() {
        guard recording != nil else { return }
        endRecording()
        registerAll()
    }

    private func endRecording() {
        recordMonitor.map(NSEvent.removeMonitor)
        recordMonitor = nil
        recording = nil
    }

    private func record(_ event: NSEvent) -> Bool {
        guard let action = recording else { return false }
        let flags = event.modifierFlags
        let modifiers = [
            (NSEvent.ModifierFlags.control, Shortcut.Modifiers.control), (.option, .option),
            (.shift, .shift), (.command, .command),
        ]
        .filter { flags.contains($0.0) }
        .reduce(into: Shortcut.Modifiers()) { $0.insert($1.1) }

        switch (Int(event.keyCode), modifiers) {
        case (kVK_Escape, []):
            cancelRecording()
        case (kVK_Delete, []), (kVK_ForwardDelete, []):
            endRecording()
            set(nil, for: action)
        default:
            guard
                let shortcut = Shortcut(
                    keyCode: UInt32(event.keyCode), modifiers: modifiers, key: Self.keyName(for: event))
            else {
                NSSound.beep()  // needs ⌘ or ⌃ and can't be ⌘X/C/V/A/Z; keep listening
                return true
            }
            endRecording()
            set(shortcut, for: action)
        }
        return true
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
        kVK_F20: "F20",
    ]

    private static func keyName(for event: NSEvent) -> String {
        specialKeys[Int(event.keyCode)]
            // With ⌘ applied, so layouts that switch to QWERTY under ⌘ show what ⌘ actually types.
            ?? event.characters(byApplyingModifiers: .command)?.uppercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
    }
}

extension NSMenuItem {
    /// Shows `shortcut` next to the item (display only; the global hotkey does the work).
    func display(_ shortcut: Shortcut?) {
        guard let shortcut, shortcut.key.count == 1 else { return }
        keyEquivalent = shortcut.key.lowercased()
        keyEquivalentModifierMask = [
            (Shortcut.Modifiers.control, NSEvent.ModifierFlags.control), (.option, .option), (.shift, .shift),
            (.command, .command),
        ]
        .filter { shortcut.modifiers.contains($0.0) }
        .reduce(into: NSEvent.ModifierFlags()) { $0.insert($1.1) }
    }
}
