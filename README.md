# SuperCapture

SuperCapture is a macOS desktop overlay, screen capture, retained-mode annotation, and floating reference workspace built in Swift 6 for macOS 14 and later.

- Website: https://kaylaoneal.github.io/SuperCapture/
- Support: https://kaylaoneal.github.io/SuperCapture/support.html
- Privacy Policy: https://kaylaoneal.github.io/SuperCapture/privacy.html
- Repository: https://github.com/KaylaONeal/SuperCapture

## Editions

The project compiles two separate macOS application bundles from one shared `SuperCaptureCore` Swift package and `Apps/Shared` UI layer (`DEVELOPMENT_TEAM = 76F7XS4UG9`):

| Target | Bundle ID | App Sandbox | Capabilities | Monetization |
| --- | --- | --- | --- | --- |
| `SuperCaptureMAS` | `io.github.kaylaoneal.SuperCapture` | Enabled | ScreenCaptureKit region and window capture, Carbon global hotkeys, per-app hotkey ignore, Security-Scoped Bookmarks auto-save, Vision OCR/QR, retained-mode annotations, non-activating floating pin panels | StoreKit 2 (`14-day trial`, `$3.99/yr`, `$9.99` lifetime) |
| `SuperCaptureDirect` | `io.github.kaylaoneal.SuperCapture.direct` | Disabled | All MAS features plus `AXUIElement` hierarchy UI element inspection, `CGEventTap` hot corners, and embedded `supercapture` CLI IPC server | 14-day trial and direct license key |

## Architecture

- `Packages/SuperCaptureCore`: Pure Swift 6 domain models, branded logical/pixel geometry (`DisplayCoordinateSpace`), Display P3/sRGB `ManagedColor` and sharable JSON `ColorPalette`, `DocumentEditor` retained-mode scene graph and history replay, `CanvasRenderer` CoreGraphics/CoreImage pipeline (ROI-scoped mosaic/blur, Spotlight focus, Backdrop Beautifier, Retina DPI metadata), `VisionAnalyzer` OCR/QR engine & `SmartRedactor` (local PII/key auto-redaction), `CollaborativeWhiteboardState` LWW-CRDT + `WhiteboardPINGate`, `CaptureSessionReducer`, `PinWorkspaceReducer` (groups, multi-select, Solo Mode restore), `CaptureHistoryStore`, `HotkeyRouter`, `WebImageParser`, `CLICommandParser`, and `EntitlementEvaluator`/`StoreKit2EntitlementService`.
- `Apps/Shared`: AppKit `NonActivatingOverlayPanel` and `FullScreenCaptureOverlayWindow`, `ScreenCaptureEngine`, `CarbonHotkeyManager`, `PasteboardService` (lazy UTI data provider and `NSFilePromiseProvider`), `SecurityScopedSaveService`, Progressive Disclosure `AnnotationStudioView`, `PinnedWindowController`, `PinGroupManagerView`, `HistoryBrowserView`, `SettingsView`, `PaywallView`, and `PermissionsGuideView`.
- `Apps/MAS`: `MASCapabilityProvider` and sandboxed entitlements (zero `AXUIElement` or `CGEventTapCreate` imports).
- `Apps/Direct`: `DirectCapabilityProvider` (`AXUIElement` hierarchy inspector, `CGEventTap` hot corners, `0600` Unix socket CLI server) and non-sandboxed entitlements.
- `CLI/SuperCaptureCLI`: `supercapture` command-line binary embedded in `SuperCapture Direct.app/Contents/MacOS/supercapture`.
- `docs`: Static bilingual GitHub Pages site (`index.html`, `support.html`, `privacy.html`).

## Build and verify

Run the full automated verification gate (Swift 6 unit tests with `-warnings-as-errors`, XcodeGen project generation, both Debug Xcode builds, strict code signature verification, `Info.plist` and `PrivacyInfo.xcprivacy` checks, XML entitlement assertions, `nm -u` symbol isolation check on MAS, CLI verification, live `--self-test` execution of both bundles, and live `0600` CLI Unix-socket round-trip):

```bash
./scripts/verify_build.sh
```

Run a signed Release build of `SuperCaptureDirect` using the local Developer ID Application certificate (`76F7XS4UG9`):

```bash
xcodebuild -project SuperCapture.xcodeproj -scheme SuperCaptureDirect -configuration Release -derivedDataPath build/DerivedDataRelease build
```

## Regenerate visual assets

```bash
swift scripts/generate_app_icon.swift
swift scripts/generate_store_screenshots.swift
```

Store listing copy lives in `AppStore/Copy/metadata_en.md` and `AppStore/Copy/metadata_zh.md`. StoreKit 2 local testing configuration lives in `Resources/SuperCapture.storekit`.
