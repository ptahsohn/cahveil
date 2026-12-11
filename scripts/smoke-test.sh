#!/bin/bash
# Automated lock smoke checks (no keystrokes needed): B-04, B-06, B-07, F-01, F-01.8.
# Uses TextEdit as the protected app through a launch-argument override, so your
# real CahVaultLock settings are never read or changed. Your screen will show the
# lock card for a few seconds; do not type while it runs.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
xcodegen generate -q
xcodebuild -project CahVaultLock.xcodeproj -scheme CahVaultLock -derivedDataPath build \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" build -quiet
TMP="$(mktemp -d)"
swiftc -O Tests/Smoke/LockSmokeTest.swift -o "$TMP/smoke"
"$TMP/smoke" "$ROOT/build/Build/Products/Debug/CahVaultLock.app/Contents/MacOS/CahVaultLock" "$TMP/trace.txt"
echo "Engine trace: $TMP/trace.txt"
