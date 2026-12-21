#!/bin/sh
# Development loop: rebuild, copy the app to /Applications, restart the helper, reopen.
#
# Why /Applications: launchd would not start the helper from the user-writable
# build/ folder ("No such process: Contents/MacOS/hotspot-helper"). It does start
# it from a copy in /Applications, so that copy is the one that runs.
#
# Usage: macos/scripts/dev_reinstall.sh [--no-build] [--no-open]
#
# The helper is registered once (Settings -> Install, approve in Login Items).
# After that this script only swaps the binaries and restarts the running job, so
# no re-approval is needed. It asks for your password once, for `sudo launchctl`.
# If the helper was never installed from /Applications, install it in Settings.
set -eu

BUILD=1
OPEN=1
for arg in "$@"; do
  case "$arg" in
    --no-build) BUILD=0 ;;
    --no-open) OPEN=0 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NAME="NetPilot"
BUNDLE_ID="com.machotspotmanager.app"
LABEL="com.machotspotmanager.helper"
SRC="$ROOT/build/macos/Build/Products/Debug/$NAME.app"
DEST="/Applications/$NAME.app"

if [ "$BUILD" = 1 ]; then
  echo "==> Building (flutter build macos --debug)"
  (cd "$ROOT" && flutter build macos --debug)
fi

[ -d "$SRC" ] || { echo "No build at $SRC. Run without --no-build." >&2; exit 1; }
[ -x "$SRC/Contents/MacOS/hotspot-helper" ] || { echo "Helper is not embedded in $SRC" >&2; exit 1; }

echo "==> Quitting the app"
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pgrep -f "$NAME.app/Contents/MacOS/$NAME" >/dev/null 2>&1 || break
  sleep 1
done
if pgrep -f "$NAME.app/Contents/MacOS/$NAME" >/dev/null 2>&1; then
  echo "The app is still running. Quit it and run this again." >&2
  exit 1
fi

echo "==> Copying to $DEST"
# --delete-style replace: remove the old bundle so no stale files linger.
rm -rf "$DEST"
ditto "$SRC" "$DEST"
codesign --verify --deep --strict "$DEST"

echo "==> Restarting the helper (sudo)"
if sudo launchctl print "system/$LABEL" >/dev/null 2>&1; then
  sudo launchctl kickstart -k "system/$LABEL"
  echo "    restarted $LABEL"
else
  echo "    $LABEL is not registered with launchd."
  echo "    Open the app and use Settings -> Install (or Reinstall)."
fi

if [ "$OPEN" = 1 ]; then
  echo "==> Opening $DEST"
  open "$DEST"
fi
echo "Done. Settings -> Background service should show Running with a new pid."
