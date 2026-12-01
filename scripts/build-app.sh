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
# macOS ties the Accessibility permission (needed for auto-paste) to the code signature.
# A real certificate keeps it valid across rebuilds; an ad-hoc signature changes on every
# build and silently revokes it. Override with STASH_SIGN_IDENTITY (a name or SHA-1).
identity="${STASH_SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
    | grep -v REVOKED | grep -E '"(Developer ID Application|Apple Development):' | head -1 | awk '{print $2}')}"
if [[ -n "$identity" ]]; then
    codesign --force --sign "$identity" "$app"
else
    echo "warning: no signing certificate found; using ad-hoc signing." >&2
    echo "         Auto-paste permission must be re-granted after every rebuild." >&2
    codesign --force --sign - "$app"
fi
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
