#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== 1. Running SuperCaptureCore Swift 6 tests ==="
(cd Packages/SuperCaptureCore && swift test)

echo "=== 2. Generating dual-target Xcode project via xcodegen ==="
xcodegen generate --spec project.yml

echo "=== 3. Building SuperCaptureMAS (App Sandbox = YES) ==="
xcodebuild -project SuperCapture.xcodeproj \
  -scheme SuperCaptureMAS \
  -configuration Debug \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=YES \
  build | tail -n 25

echo "=== 4. Building SuperCaptureDirect + supercapture CLI (App Sandbox = NO) ==="
xcodebuild -project SuperCapture.xcodeproj \
  -scheme SuperCaptureDirect \
  -configuration Debug \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=YES \
  build | tail -n 25

MAS_APP="build/DerivedData/Build/Products/Debug/SuperCapture.app"
DIRECT_APP="build/DerivedData/Build/Products/Debug/SuperCapture Direct.app"
CLI_BIN="$DIRECT_APP/Contents/MacOS/supercapture"

echo "=== 5. Auditing entitlements & symbol isolation ==="
codesign -d --entitlements - --xml "$MAS_APP" 2>&1 | tee build/mas-entitlements.xml
grep -q "<key>com.apple.security.app-sandbox</key><true/>" build/mas-entitlements.xml
grep -q "<key>com.apple.security.files.user-selected.read-write</key><true/>" build/mas-entitlements.xml
grep -q "<key>com.apple.security.files.bookmarks.app-scope</key><true/>" build/mas-entitlements.xml
grep -q "<key>com.apple.security.network.client</key><true/>" build/mas-entitlements.xml

codesign -d --entitlements - --xml "$DIRECT_APP" 2>&1 | tee build/direct-entitlements.xml
if grep -q "<key>com.apple.security.app-sandbox</key><true/>" build/direct-entitlements.xml; then
  echo "FAIL: Direct build unexpectedly enables App Sandbox!"
  exit 1
fi
grep -q "<key>com.apple.security.automation.apple-events</key><true/>" build/direct-entitlements.xml

echo "Checking MAS binary does NOT link private/forbidden AXUIElement or CGEventTap symbols:"
if nm -u "$MAS_APP/Contents/MacOS/SuperCapture" | grep -E "AXUIElement|CGEventTapCreate"; then
  echo "FAIL: MAS binary links AXUIElement or CGEventTapCreate!"
  exit 1
else
  echo "PASS: MAS binary has zero AXUIElement/CGEventTapCreate imports."
fi

echo "Checking MAS binary does NOT contain embedded CLI:"
if ls -1 "$MAS_APP/Contents/MacOS" | grep -Fx "supercapture"; then
  echo "FAIL: MAS bundle unexpectedly embeds CLI binary!"
  exit 1
else
  echo "PASS: MAS bundle excludes CLI binary."
fi

echo "Checking Direct bundle embeds working supercapture CLI:"
test -x "$CLI_BIN"
"$CLI_BIN" --version
"$CLI_BIN" --help | head -n 5

echo "=== 6. Smoke-launching both apps in self-test mode ==="
"$MAS_APP/Contents/MacOS/SuperCapture" --self-test
"$DIRECT_APP/Contents/MacOS/SuperCapture Direct" --self-test

echo "=== ALL BUILD, ENTITLEMENT, SYMBOL & SMOKE GATES PASSED ==="
