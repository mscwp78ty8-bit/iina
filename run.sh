#!/bin/bash
set -e

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$ROOT/build/Build/Products/Debug/IINA.app"
INSTALLED="/Applications/IINA.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"

if [ ! -d "$APP" ]; then
  echo "==> Not built yet, building first ..."
  "$ROOT/build.sh"
fi

echo "==> Closing running IINA instances ..."
pkill -f "IINA.app/Contents/MacOS/IINA" 2>/dev/null || true
sleep 1

echo "==> Installing to $INSTALLED (replacing the existing app)"
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"

# 只让 LaunchServices 认识 /Applications 里的这一份，避免出现第二个 Dock 图标
if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
  "$LSREGISTER" -f "$INSTALLED" >/dev/null 2>&1 || true
fi

echo "==> Launching: $INSTALLED"
if [ $# -gt 0 ]; then
  open "$INSTALLED" --args "$@"
else
  open "$INSTALLED"
fi