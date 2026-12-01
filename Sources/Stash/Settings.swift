import ServiceManagement
import StashCore
import SwiftUI

struct SettingsView: View {
    let clipboard: ClipboardController
    let hotkeys: HotkeyCenter

    @AppStorage(Preferences.Key.historyLimit) private var historyLimit = 200
    @AppStorage(Preferences.Key.autoPaste) private var autoPaste = true
    @AppStorage(Preferences.Key.secretClearSeconds) private var secretClearSeconds = 30
    @AppStorage(Preferences.Key.opPath) private var opPath = ""
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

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
                        Button("Grant…") { Paster.requestTrust() }
                    }
                }
                Stepper(
                    "Keep last \(historyLimit) items", value: $historyLimit, in: Preferences.historyLimitRange,
                    step: 10)
                Stepper(
                    "Clear 1Password secrets after \(secretClearSeconds)s", value: $secretClearSeconds,
                    in: Preferences.secretClearRange, step: 5)
                Toggle("Launch at login", isOn: $launchAtLogin)
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }
            Section("1Password CLI") {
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
        .onChange(of: launchAtLogin) { _, enabled in
            do {
                try enabled ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                loginError = nil
            } catch {
                loginError = error.localizedDescription
            }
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
