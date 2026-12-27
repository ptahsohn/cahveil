#!/bin/bash
# Builds a Release CahVeil.app (ad-hoc signed) and packages it into a
# styled DMG (double-click CahVeil to install). Local/development distribution only: not notarized.
# Once the update key exists (scripts/update-key.swift), it also writes the DMG's signature
# (.dmg.sig). Upload both files to the release, or CahVeil will not install it in the app.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# Use full Xcode even if xcode-select points at the Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
command -v xcodegen >/dev/null 2>&1 || { echo "Install XcodeGen: brew install xcodegen" >&2; exit 1; }
xcodebuild -version >/dev/null 2>&1 || { echo "Install Xcode first." >&2; exit 1; }

NAME="CahVeil"
VERSION="${1:-0.1.1}"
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

mkdir -p "$ROOT/dist"
rm -f "$DMG"
# Styled window (Resources/dmg/background*.png, scripts/dmg-settings.py) via dmgbuild,
# pinned in scripts/dmg-requirements.txt and kept in a project-local venv.
VENV="$ROOT/.venv-dmg"
if [[ ! -x "$VENV/bin/dmgbuild" ]]; then
  python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q -r "$ROOT/scripts/dmg-requirements.txt"
fi
"$VENV/bin/dmgbuild" -s "$ROOT/scripts/dmg-settings.py" \
  -D app="$APP" -D background="$ROOT/Resources/dmg/background.png" \
  "$NAME $VERSION" "$DMG"
hdiutil verify "$DMG"
rm -f "$DMG.sig"
if grep -q 'publicKey = ""' "$ROOT/Sources/CahVeil/Updates/UpdateKey.swift"; then
  echo "No update key yet, so no signature: users download this release in the browser."
else
  swift "$ROOT/scripts/update-key.swift" sign "$DMG"
fi
echo "Created $DMG (ad-hoc signed, not notarized; local testing only)."
