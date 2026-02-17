#!/bin/bash
set -euo pipefail

XCODEBUILD="/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="SpoofGeo"
DMG_NAME="${APP_NAME}.dmg"
BUILD_DIR="${PROJECT_DIR}/build"
DMG_TMP="${BUILD_DIR}/dmg_tmp"

echo "=== Building ${APP_NAME} (Release) ==="
"$XCODEBUILD" -project "${PROJECT_DIR}/SpoofGeo.xcodeproj" \
    -scheme SpoofGeo \
    -configuration Release \
    -derivedDataPath "${BUILD_DIR}/derived" \
    CODE_SIGN_IDENTITY="-" \
    ENABLE_HARDENED_RUNTIME=NO \
    clean build 2>&1 | tail -5

APP_PATH="${BUILD_DIR}/derived/Build/Products/Release/${APP_NAME}.app"

if [ ! -d "$APP_PATH" ]; then
    echo "ERROR: ${APP_NAME}.app not found at ${APP_PATH}"
    exit 1
fi

echo "=== Creating DMG ==="
rm -rf "$DMG_TMP" "${PROJECT_DIR}/${DMG_NAME}"
mkdir -p "$DMG_TMP"
cp -R "$APP_PATH" "$DMG_TMP/"
ln -s /Applications "$DMG_TMP/Applications"

hdiutil create -volname "$APP_NAME" \
    -srcfolder "$DMG_TMP" \
    -ov -format UDZO \
    "${PROJECT_DIR}/${DMG_NAME}"

rm -rf "$DMG_TMP"

echo ""
echo "=== Done ==="
echo "DMG: ${PROJECT_DIR}/${DMG_NAME}"
echo "APP: ${APP_PATH}"
