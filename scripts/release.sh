#!/usr/bin/env bash
# Builds a notarized, stapled Stash-<version>.dmg in ./build, ready to publish.
#
#   scripts/release.sh 1.0.0
#
# Resuming after an interruption (e.g. the network dropped while Apple was still checking):
#   STASH_RESUME_SUBMISSION=<notary submission id> scripts/release.sh 1.0.0
# reuses the already-built build/Stash.app and waits on that submission instead of
# rebuilding and submitting again.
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

# Notarization can take a while; don't let the Mac sleep (and drop the network) meanwhile.
caffeinate -i -w $$ &

app="build/Stash.app"
if [[ -n "${STASH_RESUME_SUBMISSION:-}" ]]; then
    built_version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")"
    [[ "$built_version" == "$version" ]] || { echo "error: $app is $built_version, not $version" >&2; exit 1; }
    # Capture first: with pipefail, `grep -q` exiting early would fail codesign with SIGPIPE.
    signature="$(codesign -dvv "$app" 2>&1)"
    [[ "$signature" == *$'\n'"Authority=Developer ID Application:"* ]] \
        || { echo "error: $app is not Developer ID signed" >&2; exit 1; }
    echo "Resuming with existing $app and submission $STASH_RESUME_SUBMISSION"
else
    STASH_VERSION="$version" STASH_SIGN_IDENTITY="$identity" scripts/build-app.sh
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# STASH_NOTARY_KEYCHAIN points at a non-default keychain holding the profile (used by CI).
notary_auth=(--keychain-profile "$profile" ${STASH_NOTARY_KEYCHAIN:+--keychain "$STASH_NOTARY_KEYCHAIN"})

json_field() { plutil -extract "$1" raw -o - - 2>/dev/null || true; }

# Polls a submission until Apple decides. Network errors (sleep, Wi-Fi changes) are retried
# for up to 30 minutes in a row instead of aborting a long first-time review.
wait_for_notary() {
    local id="$1" status failures=0
    while :; do
        status="$(xcrun notarytool info "$id" "${notary_auth[@]}" --output-format json 2>/dev/null \
            | json_field status)"
        case "$status" in
            "In Progress") failures=0 ;;
            "") ((++failures > 60)) && { echo "error: can't reach Apple's notary service" >&2; return 1; } ;;
            *) echo "$status"; return 0 ;;
        esac
        sleep 30
    done
}

# Submits (or, with a submission id, resumes) and waits. On anything but Accepted, prints
# Apple's log, which lists exactly what was rejected, and fails.
notarize() {
    local file="$1" id="${2:-}" status
    if [[ -z "$id" ]]; then
        id="$(xcrun notarytool submit "$file" "${notary_auth[@]}" --output-format json | json_field id)"
        [[ -n "$id" ]] || { echo "error: notarization submission failed" >&2; exit 1; }
    fi
    echo "notarizing $(basename "$file"): submission $id"
    status="$(wait_for_notary "$id")" || exit 1
    echo "notarization of $(basename "$file"): $status"
    if [[ "$status" != "Accepted" ]]; then
        xcrun notarytool log "$id" "${notary_auth[@]}" >&2 || true
        exit 1
    fi
}

# 1. Notarize the app itself and staple its ticket, so it opens offline once installed.
ditto -c -k --keepParent "$app" "$work/Stash.zip"
notarize "$work/Stash.zip" "${STASH_RESUME_SUBMISSION:-}"
xcrun stapler staple "$app"

# 2. Package it in a DMG with a drag-to-Applications shortcut, then notarize that too.
dmg="build/Stash-$version.dmg"
mkdir "$work/dmg"
cp -R "$app" "$work/dmg/"
ln -s /Applications "$work/dmg/Applications"
rm -f "$dmg"
# hdiutil intermittently fails with "Resource busy" while the system scans fresh files.
for attempt in 1 2 3 4 5; do
    hdiutil create -volname "Stash" -srcfolder "$work/dmg" -fs APFS -format ULFO -ov "$dmg" >/dev/null && break
    [[ $attempt == 5 ]] && { echo "error: hdiutil create failed" >&2; exit 1; }
    sleep $((attempt * 3))
done
codesign --force --timestamp --sign "$identity" "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"

# 3. Verify exactly what a downloader's Gatekeeper will check.
spctl --assess --type execute --verbose "$app"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
sha="$(shasum -a 256 "$dmg" | awk '{print $1}')"

# The Homebrew cask for this exact build; copy to xav-db/homebrew-tap as Casks/stash.rb.
sed -e "s/^  version \".*\"/  version \"$version\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sha\"/" \
    packaging/homebrew/stash.rb >build/stash.rb
grep -q "$sha" build/stash.rb || { echo "error: failed to fill in build/stash.rb" >&2; exit 1; }

echo "Release ready: $dmg"
echo "  sha256: $sha"
echo "  cask:   build/stash.rb"
