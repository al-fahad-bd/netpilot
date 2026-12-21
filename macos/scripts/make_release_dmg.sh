#!/bin/sh
# Builds a release DMG of NetPilot: build/release/NetPilot-<version>.dmg (+ .sha256).
#
# Usage: macos/scripts/make_release_dmg.sh [--no-build]
#
# Signing
#   * A "Developer ID Application" identity for the team in Signing.xcconfig (or
#     SIGN_IDENTITY="Developer ID Application: Name (TEAMID)") gets a distribution
#     signature: every binary is re-signed inside-out with the hardened runtime and a
#     secure timestamp, without the get-task-allow debugging entitlement.
#   * Otherwise the app keeps Xcode's development signature. Such a DMG runs on
#     other Macs only after System Settings -> Privacy & Security -> Open Anyway.
#
# Notarization (Developer ID only)
#   Store credentials once:
#     xcrun notarytool store-credentials netpilot-notary --apple-id you@example.com \
#       --team-id TEAMID --password <app-specific password>
#   then run with NOTARY_PROFILE=netpilot-notary. The DMG is submitted, waited on and
#   stapled, so Gatekeeper accepts it offline.
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NAME="NetPilot"
BUILD=1
[ "${1:-}" = "--no-build" ] && BUILD=0

VERSION="$(sed -n 's/^version: *\([0-9][0-9.]*\).*/\1/p' "$ROOT/pubspec.yaml")"
APP_SRC="$ROOT/build/macos/Build/Products/Release/$NAME.app"
OUT="$ROOT/build/release"
STAGE="$OUT/stage"
DMG="$OUT/$NAME-$VERSION.dmg"

if [ "$BUILD" = 1 ]; then
  echo "==> flutter build macos --release"
  (cd "$ROOT" && flutter build macos --release)
fi
[ -d "$APP_SRC" ] || { echo "No build at $APP_SRC" >&2; exit 1; }

TEAM="$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' "$ROOT/macos/Runner/Configs/Signing.xcconfig" 2>/dev/null || true)"
if [ -z "${SIGN_IDENTITY:-}" ] && [ -n "$TEAM" ]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning \
    | sed -n "s/.*\"\(Developer ID Application: .*($TEAM)\)\".*/\1/p" | head -1)"
fi

rm -rf "$OUT" && mkdir -p "$STAGE"
ditto "$APP_SRC" "$STAGE/$NAME.app"
APP="$STAGE/$NAME.app"

case "${SIGN_IDENTITY:-}" in
  "Developer ID Application:"*)
    MODE=distribution
    echo "==> Signing for distribution: $SIGN_IDENTITY"
    ENT="$OUT/app.entitlements"
    # The app's own entitlements minus get-task-allow (notarization rejects it).
    codesign -d --entitlements :- "$APP_SRC" 2>/dev/null > "$ENT"
    /usr/libexec/PlistBuddy -c "Delete :com.apple.security.get-task-allow" "$ENT" 2>/dev/null || true
    sign() { codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" "$@"; }
    # Inside-out: framework binaries, then frameworks, then the helper, then the app.
    find "$APP/Contents/Frameworks" -type f \( -name "*.dylib" -o -perm -111 \) -print0 2>/dev/null \
      | xargs -0 -I{} sh -c 'file "{}" | grep -q "Mach-O" && echo "{}"' \
      | while read -r f; do sign "$f"; done
    for fw in "$APP"/Contents/Frameworks/*.framework; do [ -d "$fw" ] && sign "$fw"; done
    sign "$APP/Contents/MacOS/hotspot-helper"
    sign --entitlements "$ENT" "$APP"
    ;;
  *)
    MODE=development
    SIGN_IDENTITY="$(codesign -dv --verbose=2 "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
    echo "==> No Developer ID identity: keeping the development signature ($SIGN_IDENTITY)"
    ;;
esac
codesign --verify --deep --strict "$APP"

echo "==> Creating $DMG"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "$NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ \
  -format UDZO -imagekey zlib-level=9 -ov "$DMG"
rm -rf "$STAGE"

if [ "$MODE" = distribution ]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "==> Notarizing (this usually takes a few minutes)"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
  else
    echo "    NOTARY_PROFILE not set: signed but not notarized."
  fi
else
  codesign --force --sign "$SIGN_IDENTITY" "$DMG"
fi
codesign --verify "$DMG"

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
echo "==> Done ($MODE): $DMG"
cat "$DMG.sha256"
