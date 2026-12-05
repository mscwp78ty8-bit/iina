#!/bin/bash
set -o pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT" || exit 1

APP="build/Build/Products/Debug/IINA.app"

echo "==> Building IINA (Debug) ..."
xcodebuild \
  -project iina.xcodeproj \
  -scheme iina \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  -quiet \
  build "$@"

status=$?
if [ $status -ne 0 ]; then
  echo "==> Build FAILED (exit $status)" >&2
  exit $status
fi

echo "==> Build succeeded: $ROOT/$APP"