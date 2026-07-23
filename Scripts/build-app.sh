#!/usr/bin/env bash
# Builds Closent.app into dist/. Needs the Swift toolchain from Xcode or the
# Command Line Tools. No Xcode project required.
#
#   ./Scripts/build-app.sh              debug-ish release build for this machine
#   ./Scripts/build-app.sh --universal  arm64 + x86_64, for distribution
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/dist/Closent.app"

ARCH_FLAGS=()
if [[ "${1:-}" == "--universal" ]]; then
    ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

# ${ARR[@]+"${ARR[@]}"} rather than "${ARR[@]}", because macOS ships bash 3.2 where an
# array trips `set -u`.
echo "==> Building"
swift build -c release --package-path "$ROOT" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_PATH="$(swift build -c release --package-path "$ROOT" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH/Closent" "$APP/Contents/MacOS/Closent"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature. Enough for local use; replace with a Developer ID identity
# (and notarisation) before handing the app to anyone else, otherwise Gatekeeper
# makes them right-click -> Open, and SMAppService login items won't register.
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
echo "==> Signing with identity: $SIGN_IDENTITY"
codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP"

echo "==> Done: $APP"
echo "    open \"$APP\""
