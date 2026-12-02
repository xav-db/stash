<p align="center">
  <img src="docs/icon.png" width="128" alt="Stash icon">
</p>

<h1 align="center">Stash</h1>

<p align="center">A keyboard-driven clipboard manager for macOS, with pins and 1Password built in.</p>

---

- **Clipboard history**: search everything you've copied and paste it back into the app you were in.
- **Pins**: keep meeting links, profile URLs and snippets forever, with optional names.
- **1Password**: paste passwords, usernames, one-time codes or *any* field (API keys, connection strings, SSH keys) without leaving the keyboard. After a password, the item's one-time code is ready for the 2FA prompt.
- **Secure by default**: passwords from 1Password and other managers never enter history, are kept off Universal Clipboard and are cleared automatically. History lives in memory only.
- **Hidden secrets**: anything that looks like an API key, token, password, private key or card number, and any pin whose name says so ("Wi-Fi password"), shows as dots. Pasting or revealing it asks for Touch ID.

## Install

**Download:** grab `Stash-<version>.dmg` from [Releases](https://github.com/xav-db/stash/releases), open it and drag Stash to Applications.

**Homebrew:**

```sh
brew install --cask xav-db/tap/stash
```

Requires macOS 26 (Tahoe) or later.

### First launch

1. Stash lives in the menu bar (clipboard icon); there is no Dock icon.
2. To paste straight into apps, allow Stash in **System Settings › Privacy & Security › Accessibility** (Stash asks the first time). Without it, items are copied and you press ⌘V yourself.
3. For 1Password: install the CLI (`brew install 1password-cli`) and enable **1Password › Settings › Developer › Integrate with 1Password CLI**.

## Keyboard

| Shortcut | Action |
| --- | --- |
| ⌥⌘V | Clipboard history |
| ⌥⌘P | 1Password |
| ⌥⇧⌘S | Pin what's on the clipboard |

All three can be changed in Settings.

**Clipboard history:** ⏎ paste · ⇧⏎ copy only · ⌘1–9 quick pick · ⌘P pin/unpin · ⌘R name a pin · ⌘L mark/unmark secret · ⌘I reveal a secret · ⌥⌘↑↓ reorder pins · ⌘⌫ delete · esc close

**1Password:** ⏎ password · ⌘U username · ⌘O one-time code · ⇥ all fields (↑↓ ⏎) · ⇧ copy only · ⌘R refresh

## Privacy

- **Stash never connects to the internet.** It has no networking code, analytics, crash reporting or auto-updater, and no third-party dependencies.
- What Stash copies or pastes stays on this Mac: it's kept off Universal Clipboard, so it never reaches your other Apple devices.
- History is kept in memory only and is gone when Stash quits.
- Pins are stored in `~/Library/Application Support/Stash/pins.json`, readable only by you; the values of secret pins are in your Keychain instead.
- Copies marked as secret (`org.nspasteboard.ConcealedType`) and copies made in password managers are never recorded.
- Secrets Stash detects stay hidden on screen. Pasting, revealing or unmarking one asks for Touch ID (or your password); by default once every 5 minutes, re-armed when the screen locks. They leave history after 10 minutes and are cleared from the clipboard after pasting. Detection runs on your Mac only. Pinned secrets are kept in your macOS Keychain, not in the pins file.
- 1Password access goes through the official `op` CLI (which talks to 1Password's own servers, as the 1Password app does) and 1Password's own Touch ID / unlock prompt. Stash only runs an `op` signed by 1Password. Stash never sees your 1Password credentials, reads one field at a time, and never writes secrets to disk.

## Build from source

```sh
swift test                         # unit tests
scripts/build-app.sh --install     # universal build into ~/Applications
scripts/release.sh 1.0.0           # notarized DMG (needs a Developer ID certificate)
```

Requires Xcode 26. `Sources/StashCore` holds the tested core logic; `Sources/Stash` is the AppKit/SwiftUI app.
