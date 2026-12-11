#!/bin/bash
# Builds a Release CahVaultLock.app (ad-hoc signed) and packages it into a
# drag-to-Applications DMG. Local/development distribution only: not notarized.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# Use full Xcode even if xcode-select points at the Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
command -v xcodegen >/dev/null 2>&1 || { echo "Install XcodeGen: brew install xcodegen" >&2; exit 1; }
xcodebuild -version >/dev/null 2>&1 || { echo "Install Xcode first." >&2; exit 1; }

NAME="CahVaultLock"
VERSION="${1:-0.1.0}"
BUILD_DIR="$ROOT/build"
STAGING="$BUILD_DIR/dmg-staging"
APP="$BUILD_DIR/Build/Products/Release/$NAME.app"
DMG="$ROOT/dist/$NAME-${VERSION}.dmg"

xcodegen generate
xcodebuild -project "$NAME.xcodeproj" -scheme "$NAME" -configuration Release \
  -derivedDataPath "$BUILD_DIR" \
  MARKETING_VERSION="$VERSION" \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" \
  build
[[ -d "$APP" ]] || { echo "App bundle not found: $APP" >&2; exit 1; }
codesign --verify --deep --strict "$APP"

rm -rf "$STAGING" && mkdir -p "$STAGING" "$ROOT/dist"
ditto "$APP" "$STAGING/$NAME.app"
ln -s /Applications "$STAGING/Applications"
rm -f "$DMG"
hdiutil create -volname "$NAME $VERSION" -srcfolder "$STAGING" -fs HFS+ -ov -format UDZO "$DMG"
hdiutil verify "$DMG"
echo "Created $DMG (ad-hoc signed, not notarized; local testing only)."
