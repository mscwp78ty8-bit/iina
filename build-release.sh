#!/bin/bash
set -o pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT" || exit 1

DERIVED="build-release"
APP="$DERIVED/Build/Products/Release/IINA.app"
OUTPUT="$ROOT/build"

VERSION="$(awk -F' = ' '/^MARKETING_VERSION/{print $2}' Configs/Deployment.xcconfig)"
BUILD_NUMBER="$(awk -F' = ' '/^CURRENT_PROJECT_VERSION/{print $2}' Configs/Deployment.xcconfig)"
if [ -z "$VERSION" ]; then
  echo "==> Cannot read MARKETING_VERSION from Configs/Deployment.xcconfig" >&2
  exit 1
fi

NAME="IINA-$VERSION-universal"

echo "==> Building IINA $VERSION ($BUILD_NUMBER) Release universal ..."
xcodebuild \
  -project iina.xcodeproj \
  -scheme iina \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  -derivedDataPath "$DERIVED" \
  -quiet \
  build "$@"

status=$?
if [ $status -ne 0 ]; then
  echo "==> Build FAILED (exit $status)" >&2
  exit $status
fi

echo "==> Verifying architectures ..."
ARCHS_INFO="$(lipo -info "$APP/Contents/MacOS/IINA")"
echo "    $ARCHS_INFO"
case "$ARCHS_INFO" in
  *arm64*x86_64* | *x86_64*arm64*) ;;
  *)
    echo "==> Not a universal binary, aborting" >&2
    exit 1
    ;;
esac

echo "==> Verifying code signature ..."
if ! codesign --verify --deep --strict "$APP"; then
  echo "==> Code signature verification FAILED" >&2
  exit 1
fi
echo "    signature OK"

echo "==> Packaging ..."
mkdir -p "$OUTPUT"
rm -f "$OUTPUT/$NAME.zip" "$OUTPUT/$NAME.dmg"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUTPUT/$NAME.zip" || exit 1
hdiutil create -volname "IINA" -srcfolder "$APP" -ov -format UDZO "$OUTPUT/$NAME.dmg" >/dev/null || exit 1

echo "==> Verifying packages ..."
unzip -t "$OUTPUT/$NAME.zip" >/dev/null || { echo "==> zip is broken" >&2; exit 1; }
echo "    zip OK"
hdiutil verify "$OUTPUT/$NAME.dmg" >/dev/null || { echo "==> dmg is broken" >&2; exit 1; }
echo "    dmg OK"

echo "==> Done"
ls -lh "$OUTPUT/$NAME.zip" "$OUTPUT/$NAME.dmg" | awk '{print "    " $9 "  " $5}'