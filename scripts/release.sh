#!/usr/bin/env bash
# Builds a notarized, stapled Stash-<version>.dmg in ./build, ready to publish.
#
#   scripts/release.sh 1.0.0
#
# Requires:
#   - a "Developer ID Application" certificate in the keychain
#   - notarization credentials stored once with:
#       xcrun notarytool store-credentials stash-notary \
#         --apple-id <apple-id> --team-id <team-id> --password <app-specific-password>
#     (override the profile name with STASH_NOTARY_PROFILE)
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:?usage: scripts/release.sh <version>}"
profile="${STASH_NOTARY_PROFILE:-stash-notary}"
identity="${STASH_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | grep -v REVOKED \
    | grep '"Developer ID Application:' | head -1 | awk '{print $2}' || true)}"
if [[ -z "$identity" ]]; then
    echo "error: no Developer ID Application certificate found." >&2
    echo "       Create one in Xcode › Settings › Accounts › Manage Certificates." >&2
    exit 1
fi

STASH_VERSION="$version" STASH_SIGN_IDENTITY="$identity" scripts/build-app.sh
app="build/Stash.app"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

notarize() {
    # STASH_NOTARY_KEYCHAIN points at a non-default keychain holding the profile (used by CI).
    xcrun notarytool submit "$1" --keychain-profile "$profile" \
        ${STASH_NOTARY_KEYCHAIN:+--keychain "$STASH_NOTARY_KEYCHAIN"} --wait
}

# 1. Notarize the app itself and staple its ticket, so it opens offline once installed.
ditto -c -k --keepParent "$app" "$work/Stash.zip"
notarize "$work/Stash.zip"
xcrun stapler staple "$app"

# 2. Package it in a DMG with a drag-to-Applications shortcut, then notarize that too.
dmg="build/Stash-$version.dmg"
mkdir "$work/dmg"
cp -R "$app" "$work/dmg/"
ln -s /Applications "$work/dmg/Applications"
rm -f "$dmg"
hdiutil create -volname "Stash" -srcfolder "$work/dmg" -fs APFS -format ULFO -ov "$dmg" >/dev/null
codesign --force --timestamp --sign "$identity" "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"

# 3. Verify exactly what a downloader's Gatekeeper will check.
spctl --assess --type execute --verbose "$app"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
shasum -a 256 "$dmg"
echo "Release ready: $dmg"
