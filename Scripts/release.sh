#!/usr/bin/env bash
# Builds, signs, notarises and staples a distributable Closent.app.
#
# One-time setup:
#   1. Create a "Developer ID Application" certificate:
#        Xcode > Settings > Accounts > (team) > Manage Certificates > +
#   2. Store notarisation credentials in the keychain:
#        xcrun notarytool store-credentials "closent" \
#            --apple-id you@example.com --team-id YOURTEAMID
#      (the password prompt wants an app-specific password from appleid.apple.com)
#
# Then just:  ./Scripts/release.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/Closent.app"
KEYCHAIN_PROFILE="${NOTARY_PROFILE:-closent}"

# --- Find the signing identity -------------------------------------------------
# Only a Developer ID Application cert works for distribution outside the App Store.
if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    IDENTITY="$CODESIGN_IDENTITY"
else
    IDENTITY="$(security find-identity -v -p codesigning \
        | grep "Developer ID Application" \
        | head -1 \
        | sed -E 's/.*"(.*)".*/\1/')"
fi

if [[ -z "$IDENTITY" ]]; then
    echo "error: no 'Developer ID Application' certificate found in the keychain." >&2
    echo "       Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application" >&2
    exit 1
fi

TEAM_ID="$(sed -E 's/.*\(([A-Z0-9]+)\)$/\1/' <<<"$IDENTITY")"
echo "==> Identity: $IDENTITY"
echo "==> Team ID:  $TEAM_ID"

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT/Resources/Info.plist")"
ZIP="$DIST/Closent-$VERSION.zip"

# --- Build ---------------------------------------------------------------------
CODESIGN_IDENTITY="$IDENTITY" "$ROOT/Scripts/build-app.sh" --universal

# --- Re-sign properly for distribution -----------------------------------------
# --timestamp and --options runtime are both required by the notary service.
echo "==> Signing for distribution"
codesign --force --timestamp --options runtime \
    --sign "$IDENTITY" \
    "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"

# --- Notarise ------------------------------------------------------------------
echo "==> Zipping for submission"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Submitting to the notary service (this takes a few minutes)"
if ! xcrun notarytool submit "$ZIP" --keychain-profile "$KEYCHAIN_PROFILE" --wait; then
    echo "error: notarisation failed. For the full log:" >&2
    echo "       xcrun notarytool log <submission-id> --keychain-profile $KEYCHAIN_PROFILE" >&2
    exit 1
fi

# --- Staple --------------------------------------------------------------------
# Stapling embeds the ticket so the app validates even on a machine that's offline.
echo "==> Stapling"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

# The submitted zip predates the staple, so rebuild it for actual distribution.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

# --- Verify the way Gatekeeper will --------------------------------------------
echo "==> Gatekeeper assessment"
spctl --assess --type execute --verbose=4 "$APP"

echo
echo "==> Ready to ship: $ZIP"
