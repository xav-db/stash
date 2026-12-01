#!/usr/bin/env bash
# Builds a release Stash.app into ./build. Pass --install to copy it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
bin="$(swift build -c release --show-bin-path)"

app="build/Stash.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Stash" "$app/Contents/MacOS/Stash"
cp Resources/Info.plist "$app/Contents/Info.plist"
# Ad-hoc signature. macOS ties Accessibility permission to it, so after rebuilding you may
# need to toggle Stash off/on in System Settings › Privacy & Security › Accessibility.
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"

if [[ "${1:-}" == "--install" ]]; then
    dest="$HOME/Applications/Stash.app"
    mkdir -p "$HOME/Applications"
    pkill -x Stash || true
    while pgrep -x Stash >/dev/null; do sleep 0.2; done
    rm -rf "$dest"
    cp -R "$app" "$dest"
    open "$dest"
    echo "Installed and launched $dest"
fi
