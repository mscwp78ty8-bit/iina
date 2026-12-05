#!/bin/bash
set -e

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$ROOT/build/Build/Products/Debug/IINA.app"
DEST="/Applications/IINA.app"
LSREG=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister

if [ ! -d "$APP" ]; then
  echo "==> Not built yet, building first ..."
  "$ROOT/build.sh"
fi

pkill -f "$DEST/Contents/MacOS/IINA" 2>/dev/null || true

echo "==> Installing to $DEST"
rm -rf "$DEST"
cp -R "$APP" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

"$LSREG" -f "$DEST" 2>/dev/null || true
killall Dock 2>/dev/null || true

echo "==> Done: $DEST"