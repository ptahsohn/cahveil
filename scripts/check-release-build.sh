#!/bin/bash
# 0.1 release gate (TEST-PLAN §7): "no Release build contains DEBUG skip paths".
# Builds the Release configuration (ad-hoc signed) and fails if any development-only
# switch survives in the app binary, or if the app carries the debugger entitlement.
# Runs in CI on every pull request; run it locally with ./scripts/check-release-build.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [[ ! -d CahVeil.xcodeproj ]]; then xcodegen generate -q; fi
xcodebuild build -project CahVeil.xcodeproj -scheme CahVeil -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build-release \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" -quiet

APP="build-release/Build/Products/Release/CahVeil.app"
BIN="$APP/Contents/MacOS/CahVeil"
[[ -f "$BIN" ]] || { echo "FAIL Release binary not found at $BIN"; exit 1; }

# Names that exist only inside #if DEBUG (BuildFlags.swift, PolicyRuntime trace, CahVeilApp).
FORBIDDEN=(XCTestConfigurationFilePath CVL_TRACE_FILE CVL_OPEN_PANEL)
failed=0
for name in "${FORBIDDEN[@]}"; do
  if strings -a "$BIN" | grep -q "$name"; then
    echo "FAIL Release binary contains debug-only switch: $name"; failed=1
  else
    echo "PASS no $name"
  fi
done

# Debug builds put the code in CahVeil.debug.dylib; a Release app must not ship one.
if [[ -e "$APP/Contents/MacOS/CahVeil.debug.dylib" ]]; then
  echo "FAIL Release app contains CahVeil.debug.dylib"; failed=1
else
  echo "PASS no debug dylib"
fi

if codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "get-task-allow"; then
  echo "FAIL Release app has the get-task-allow (debugger) entitlement"; failed=1
else
  echo "PASS no get-task-allow entitlement"
fi

exit $failed
