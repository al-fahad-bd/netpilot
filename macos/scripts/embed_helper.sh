#!/bin/sh
# Xcode build phase "Embed privileged helper" (Runner target).
#
# Builds the hotspot-helper SwiftPM product for every architecture Xcode is
# building, embeds it with its launchd plist, and signs it with the identity Xcode
# uses for the app (ad-hoc "-" in development). Xcode signs the app bundle after
# this phase, sealing the helper inside it.
set -eu

PKG="$SRCROOT/../native"
APP="$TARGET_BUILD_DIR/$WRAPPER_NAME"
SCRATCH="$PROJECT_TEMP_DIR/hotspot-helper-build"
case "$CONFIGURATION" in
  Debug) SWIFT_CONFIG=debug ;;
  *) SWIFT_CONFIG=release ;;
esac

# Xcode's environment (SDKROOT, ARCHS, deployment targets, ...) leaks into and
# confuses SwiftPM, so it runs with a minimal one.
swiftpm() {
  env -i PATH="/usr/bin:/bin:/usr/sbin:/sbin" HOME="$HOME" DEVELOPER_DIR="$DEVELOPER_DIR" \
    /usr/bin/xcrun swift build --package-path "$PKG" --scratch-path "$SCRATCH" \
    -c "$SWIFT_CONFIG" --product hotspot-helper "$@"
}

BINARIES=""
for ARCH in $ARCHS; do
  TRIPLE="$ARCH-apple-macosx$MACOSX_DEPLOYMENT_TARGET"
  echo "Building hotspot-helper for $TRIPLE ($SWIFT_CONFIG)"
  swiftpm --triple "$TRIPLE"
  BINARIES="$BINARIES $(swiftpm --triple "$TRIPLE" --show-bin-path)/hotspot-helper"
done

install -d "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchDaemons"
# shellcheck disable=SC2086
/usr/bin/lipo -create $BINARIES -output "$APP/Contents/MacOS/hotspot-helper"
chmod 0755 "$APP/Contents/MacOS/hotspot-helper"
install -m 0644 "$SRCROOT/Runner/LaunchDaemons/com.machotspotmanager.helper.plist" \
  "$APP/Contents/Library/LaunchDaemons/com.machotspotmanager.helper.plist"

IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:-}"
[ -n "$IDENTITY" ] || IDENTITY="-"
/usr/bin/codesign --force --options runtime --timestamp=none \
  --identifier com.machotspotmanager.helper --sign "$IDENTITY" \
  "$APP/Contents/MacOS/hotspot-helper"
echo "Embedded hotspot-helper signed with identity: $IDENTITY"
