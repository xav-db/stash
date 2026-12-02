import ServiceManagement
import StashCore
import SwiftUI

struct SettingsView: View {
    let clipboard: ClipboardController
    let hotkeys: HotkeyCenter
    let gate: SecretGate

    @AppStorage(Preferences.Key.historyLimit) private var historyLimit = 200
    @AppStorage(Preferences.Key.autoPaste) private var autoPaste = true
    @AppStorage(Preferences.Key.secretClearSeconds) private var secretClearSeconds = 30
    @AppStorage(Preferences.Key.opPath) private var opPath = ""
    @AppStorage(Preferences.Key.copyCodeAfterPassword) private var copyCodeAfterPassword = true
    @AppStorage(Preferences.Key.secretUnlock) private var secretUnlock = Preferences.SecretUnlock.fiveMinutes
    /// SMAppService is the source of truth; bumped after each change to re-read its status.
    @State private var loginRevision = 0
    @State private var loginError: String?
    @State private var secretUnlockError: String?

    var body: some View {
        Form {
            Section("Shortcuts") {
                ForEach(HotkeyAction.allCases, id: \.self) { action in
                    ShortcutRow(action: action, hotkeys: hotkeys)
                }
            }
            Section("Behaviour") {
                Toggle("Paste into the previous app after choosing", isOn: $autoPaste)
                if autoPaste && !Paster.isTrusted {
                    HStack {
                        Text("Needs Accessibility permission.").foregroundStyle(.secondary)
                        Button("Open Settings…") {
                            Paster.requestTrust()
                            Paster.openAccessibilitySettings()
                        }
                    }
                }
                Stepper(
                    "Keep last \(historyLimit) items", value: $historyLimit, in: Preferences.historyLimitRange,
                    step: 10)
                Toggle("Launch at login", isOn: launchAtLogin)
                if loginStatus == .requiresApproval {
                    HStack {
                        Text("Approve Stash in Login Items.").foregroundStyle(.secondary)
                        Button("Open…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Secrets") {
                Picker("Ask for Touch ID to paste or reveal", selection: secretUnlockSetting) {
                    ForEach(Preferences.SecretUnlock.allCases) { Text($0.title).tag($0) }
                }
                if let secretUnlockError {
                    Text(secretUnlockError).font(.caption).foregroundStyle(.red)
                }
                Stepper(
                    "Clear pasted secrets after \(secretClearSeconds)s", value: $secretClearSeconds,
                    in: Preferences.secretClearRange, step: 5)
                Text(
                    "Keys, tokens and passwords are hidden in history and pins, as are pins whose name says secret (\u{201C}Wi-Fi password\u{201D}). ⌘L marks or unmarks one; ⌘I reveals it. Secrets leave history after 10 minutes. Pinned secrets are hidden in Stash but stored in the pins file like other pins."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Section("1Password") {
                Toggle("After pasting a password, copy its one-time code", isOn: $copyCodeAfterPassword)
                TextField(
                    "op path", text: $opPath,
                    prompt: Text(OnePasswordClient.locate()?.path ?? "not found — brew install 1password-cli"))
                Text("Requires 1Password › Settings › Developer › Integrate with 1Password CLI.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text(
                    "History is kept in memory only. Pins are stored in ~/Library/Application Support/Stash/pins.json (owner-only). Copies flagged as passwords by 1Password and other managers are never recorded."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: historyLimit) { clipboard.applyPreferences() }
        .onDisappear { hotkeys.cancelRecording() }
        .onAppear { loginRevision += 1 }
        // Approval happens in System Settings; re-read when the user comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            loginRevision += 1
        }
    }

    /// Weakening the check (fewer prompts) needs authentication itself, so someone at an unlocked
    /// Mac can't switch it off here to get at the secrets. (Software already running as you can
    /// change preferences directly; this guards against a person at the keyboard.)
    private var secretUnlockSetting: Binding<Preferences.SecretUnlock> {
        Binding {
            secretUnlock
        } set: { newValue in
            let order: [Preferences.SecretUnlock] = [.everyTime, .fiveMinutes, .never]
            guard order.firstIndex(of: newValue)! > order.firstIndex(of: secretUnlock)! else {
                secretUnlock = newValue
                return
            }
            let before = secretUnlock
            Task {
                switch await gate.authorize("change when Stash asks for Touch ID", always: true) {
                // Skip if the setting changed while the prompt was up (e.g. to something stricter).
                case .allowed where secretUnlock == before:
                    secretUnlock = newValue
                    secretUnlockError = nil
                case .allowed, .denied: break
                case .unavailable(let message): secretUnlockError = message
                }
            }
        }
    }

    private var loginStatus: SMAppService.Status {
        _ = loginRevision
        return SMAppService.mainApp.status
    }

    private var launchAtLogin: Binding<Bool> {
        Binding {
            [.enabled, .requiresApproval].contains(loginStatus)
        } set: { enabled in
            do {
                try enabled ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                loginError = nil
            } catch {
                loginError = error.localizedDescription
            }
            loginRevision += 1
        }
    }
}

private struct ShortcutRow: View {
    let action: HotkeyAction
    let hotkeys: HotkeyCenter

    var body: some View {
        let _ = hotkeys.revision
        let shortcut = hotkeys.shortcut(for: action)
        let isRecording = hotkeys.recording == action
        LabeledContent(action.title) {
            HStack(spacing: 6) {
                if hotkeys.failures.contains(action) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help("Couldn't register: another app is probably using this shortcut.")
                }
                Button {
                    isRecording ? hotkeys.cancelRecording() : hotkeys.beginRecording(action)
                } label: {
                    Text(isRecording ? "Type shortcut…" : shortcut?.displayString ?? "None")
                        .frame(minWidth: 110)
                }
                .help(isRecording ? "Esc cancels, ⌫ removes the shortcut" : "Click to record a new shortcut")
                Button {
                    hotkeys.reset(action)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .disabled(shortcut == action.defaultShortcut)
                .help("Reset to \(action.defaultShortcut.displayString)")
            }
        }
    }
}
