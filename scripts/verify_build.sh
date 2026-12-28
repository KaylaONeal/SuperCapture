#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== 1. Running SuperCaptureCore Swift 6 tests (-warnings-as-errors) ==="
(cd Packages/SuperCaptureCore && swift test -Xswiftc -warnings-as-errors)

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

echo "=== 5. Auditing entitlements, Info.plist, PrivacyInfo, code signature & symbol isolation ==="
codesign --verify --deep --strict "$MAS_APP"
codesign --verify --deep --strict "$DIRECT_APP"

test -f "$MAS_APP/Contents/Resources/PrivacyInfo.xcprivacy"
test -f "$DIRECT_APP/Contents/Resources/PrivacyInfo.xcprivacy"
test ! -e "$MAS_APP/Contents/Resources/SuperCapture.storekit"
test ! -e "$DIRECT_APP/Contents/Resources/SuperCapture.storekit"

/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$MAS_APP/Contents/Info.plist" | grep -Fx "io.github.kaylaoneal.SuperCapture"
/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$DIRECT_APP/Contents/Info.plist" | grep -Fx "io.github.kaylaoneal.SuperCapture.direct"
/usr/libexec/PlistBuddy -c "Print :LSUIElement" "$MAS_APP/Contents/Info.plist" | grep -q "true"
/usr/libexec/PlistBuddy -c "Print :LSApplicationCategoryType" "$MAS_APP/Contents/Info.plist" | grep -q "public.app-category.productivity"
/usr/libexec/PlistBuddy -c "Print :NSScreenCaptureUsageDescription" "$MAS_APP/Contents/Info.plist" | grep -q "SuperCapture"
/usr/libexec/PlistBuddy -c "Print :NSLocalNetworkUsageDescription" "$MAS_APP/Contents/Info.plist" | grep -q "SuperCapture"
/usr/libexec/PlistBuddy -c "Print :NSBonjourServices:0" "$MAS_APP/Contents/Info.plist" | grep -Fx "_scboard._tcp"

/usr/libexec/PlistBuddy -c "Print :LSUIElement" "$DIRECT_APP/Contents/Info.plist" | grep -q "true"
/usr/libexec/PlistBuddy -c "Print :NSLocalNetworkUsageDescription" "$DIRECT_APP/Contents/Info.plist" | grep -q "SuperCapture"
/usr/libexec/PlistBuddy -c "Print :NSBonjourServices:0" "$DIRECT_APP/Contents/Info.plist" | grep -Fx "_scboard._tcp"
/usr/libexec/PlistBuddy -c "Print :NSAccessibilityUsageDescription" "$DIRECT_APP/Contents/Info.plist" | grep -q "SuperCapture"
/usr/libexec/PlistBuddy -c "Print :NSAppleEventsUsageDescription" "$DIRECT_APP/Contents/Info.plist" | grep -q "SuperCapture"

codesign -d --entitlements - --xml "$MAS_APP" 2>&1 | tee build/mas-entitlements.xml
grep -q "<key>com.apple.security.app-sandbox</key><true/>" build/mas-entitlements.xml
grep -q "<key>com.apple.security.files.user-selected.read-write</key><true/>" build/mas-entitlements.xml
grep -q "<key>com.apple.security.files.bookmarks.app-scope</key><true/>" build/mas-entitlements.xml
grep -q "<key>com.apple.security.network.client</key><true/>" build/mas-entitlements.xml
grep -q "<key>com.apple.security.network.server</key><true/>" build/mas-entitlements.xml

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

echo "=== 7. Live Direct CLI Unix-socket IPC round-trip ==="
SOCK_PATH="/tmp/supercapture-$(id -u).sock"
rm -f "$SOCK_PATH"
"$DIRECT_APP/Contents/MacOS/SuperCapture Direct" >/tmp/sc-direct-ipc.log 2>&1 &
DIRECT_PID=$!
trap 'kill "$DIRECT_PID" 2>/dev/null || true; wait "$DIRECT_PID" 2>/dev/null || true; rm -f "$SOCK_PATH" /tmp/sc-direct-ipc.log' EXIT
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  [ -S "$SOCK_PATH" ] && break
  sleep 0.2
done
test -S "$SOCK_PATH"
SOCK_PERMS="$(stat -f '%Lp' "$SOCK_PATH")"
test "$SOCK_PERMS" = "600"
IPC_OUT="$("$CLI_BIN" --history)"
echo "CLI reply: $IPC_OUT"
test "$IPC_OUT" = "OK: history opened"
kill -0 "$DIRECT_PID"
kill "$DIRECT_PID" 2>/dev/null || true
wait "$DIRECT_PID" 2>/dev/null || true
trap - EXIT
rm -f "$SOCK_PATH" /tmp/sc-direct-ipc.log

echo "=== ALL BUILD, ENTITLEMENT, INFO.PLIST, SYMBOL, SELF-TEST & LIVE CLI IPC GATES PASSED ==="
