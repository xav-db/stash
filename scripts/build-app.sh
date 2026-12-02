#!/usr/bin/env bash
# Builds a universal (Apple silicon + Intel) release Stash.app into ./build.
#
#   scripts/build-app.sh             build and sign
#   scripts/build-app.sh --install   also install to /Applications (or $STASH_INSTALL_DIR) and launch
#
# Environment:
#   STASH_VERSION        marketing version to stamp (e.g. 1.2.0); default from Info.plist
#   STASH_SIGN_IDENTITY  signing identity (name or SHA-1); default: Developer ID Application,
#                        then Apple Development, then ad-hoc
set -euo pipefail
cd "$(dirname "$0")/.."

archs=(--arch arm64 --arch x86_64)
swift build -c release "${archs[@]}"
bin="$(swift build -c release "${archs[@]}" --show-bin-path)"

app="build/Stash.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Stash" "$app/Contents/MacOS/Stash"
cp Resources/Info.plist "$app/Contents/Info.plist"

# Liquid Glass icon (Assets.car) plus a classic .icns fallback, from the Icon Composer document.
partial="$(mktemp -d)"
trap 'rm -rf "$partial"' EXIT
# actool reports errors on stdout, so keep its output and show it if compilation fails.
# (A stale `ibtoold` helper whose working directory was deleted causes "currentDirectoryPath
# is unexpectedly nil"; `killall ibtoold` and rerun.)
if ! xcrun actool Resources/Stash.icon --compile "$app/Contents/Resources" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon Stash \
    --output-partial-info-plist "$partial/partial.plist" >"$partial/actool.log" 2>&1; then
    cat "$partial/actool.log" >&2
    exit 1
fi

if [[ -n "${STASH_VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $STASH_VERSION" "$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $STASH_VERSION" "$app/Contents/Info.plist"
fi

# macOS ties the Accessibility permission (needed for auto-paste) to the code signature.
# A real certificate keeps it valid across rebuilds; an ad-hoc signature changes on every
# build and silently revokes it.
find_identity() {
    # No match is a normal outcome, not an error.
    security find-identity -v -p codesigning | grep -v REVOKED | grep "\"$1:" | head -1 | awk '{print $2}' || true
}
identity="${STASH_SIGN_IDENTITY:-$(find_identity "Developer ID Application")}"
identity="${identity:-$(find_identity "Apple Development")}"
if [[ -n "$identity" ]]; then
    # Hardened runtime + secure timestamp: required for notarization, harmless otherwise.
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
else
    echo "warning: no signing certificate found; using ad-hoc signing." >&2
    echo "         Auto-paste permission must be re-granted after every rebuild." >&2
    codesign --force --options runtime --sign - "$app"
fi
codesign --verify --strict "$app"
echo "Built $app ($(lipo -archs "$app/Contents/MacOS/Stash"))"

if [[ "${1:-}" == "--install" ]]; then
    dest="${STASH_INSTALL_DIR:-/Applications}/Stash.app"
    mkdir -p "$(dirname "$dest")"
    pkill -x Stash || true
    while pgrep -x Stash >/dev/null; do sleep 0.2; done
    rm -rf "$dest"
    cp -R "$app" "$dest"
    open "$dest"
    echo "Installed and launched $dest"
fi
