# SuperCapture — Mac App Store Metadata (English)

## App Name
SuperCapture: Snip & Pin

## Subtitle (30 chars max)
macOS Screenshot, OCR & Loupe

## Promotional Text (170 chars max)
Pin screenshots over full-screen Spaces, edit annotations non-destructively, and extract text or QR codes offline in Display P3. 14-day free trial included.

## Keywords (100 chars max)
annotation,mosaic,blur,redact,qr,color picker,magnifier,whiteboard,floating,overlay,screen,history

## Primary Category
Productivity

## Secondary Category
Graphics & Design

## Description
SuperCapture turns screenshots into an effortless visual workspace on macOS. Capture any region or window with native Display P3 color accuracy, annotate without flattening a single layer, and pin images, text, or live color cards above every Space and full-screen app without stealing focus.

CAPTURE WITH PIXEL PRECISION
- Region, active window, delayed timer, custom size (px or dip), fixed-ratio, and repeat-last capture.
- Hardware-accelerated ScreenCaptureKit pipeline preserving window shadows, rounded corners, Display P3 color profiles, and optional cursor inclusion.
- Live pixel magnifier with crosshair, coordinate readout, customizable loupe style, and 1-pixel arrow-key nudging across Retina and external monitors.
- Instant on-device OCR text extraction (English, Chinese, Japanese) and QR/barcode decoding powered by Apple Vision.
- Refresh any captured region or window in place to pull the latest pixels without redrawing your frame.

PIN REFERENCES ABOVE EVERY WORKSPACE
- Pin captures, clipboard images, web images, plain text, or editable color cards as non-activating floating panels that follow you across Spaces and full-screen apps.
- Scroll to resize or adjust opacity, rotate, mirror, crop, convert to grayscale, invert colors, or switch transparent-image backgrounds (checkerboard, solid, transparent).
- Collapse pins into fixed-size or free-size thumbnails, organize them into named image groups, isolate one reference in Solo Mode, or batch-edit with multi-selection.

NON-DESTRUCTIVE ANNOTATIONS & WHITEBOARD
- Retained-mode vector engine keeps every shape editable, rotatable, and selectable via click or free-select lasso even after you step back in history.
- Rectangle, rounded rectangle, ellipse, line, polyline, five arrow styles (including bidirectional), pencil, marker pen, dynamic mosaic, Gaussian blur, numbered step badges, zoom magnifier lens, text with custom fill and outline, and eraser.
- Eight pen sizes, solid or dashed strokes, rectangle/ellipse/freehand blur and marker brushes, per-tool remembered colors, drag-to-reorder swatches, scroll-wheel swatch opacity, and JSON-sharable palettes.
- Dedicated opaque and transparent Whiteboard modes for quick explanations and live visual markup.
- Replay every editing step from your local capture history and reopen past captures for re-editing.

BUILT FOR MACOS PRIVACY & SPEED
- Lazy pasteboard and file promises let you paste into Figma, Slack, or Notes and drop real files into Finder without cluttering your disk.
- Auto-save and quick-save to any folder you authorize, with automatic history retention limits and password-manager exclusion.
- Native macOS Share Sheet, direct send-to-app actions, customizable menu bar mouse actions, global hotkeys with per-app ignore rules, and automatic Light/Dark appearance.

PRICING & FREE TRIAL
Start with a 14-day full-featured free trial. After the trial, unlock SuperCapture Pro with:
- Pro Yearly: $3.99/year (auto-renewable subscription, includes 14-day free introductory trial for eligible accounts).
- Pro Lifetime: $9.99 one-time purchase (pay once, keep Pro forever).

Subscriptions renew automatically unless canceled at least 24 hours before the end of the current period. Manage or cancel anytime in System Settings > Apple Account > Subscriptions.

Terms of Use (Apple Standard EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy Policy: https://kaylaoneal.github.io/SuperCapture/privacy.html

## What's New (1.0.0)
Initial release of SuperCapture for macOS: ScreenCaptureKit capture pipeline, non-activating floating reference panels, retained-mode annotation studio, Vision OCR and QR decoding, capture history replay, and StoreKit 2 Pro plans.

## Marketing URL
https://kaylaoneal.github.io/SuperCapture/

## Support URL
https://kaylaoneal.github.io/SuperCapture/support.html

## Privacy Policy URL
https://kaylaoneal.github.io/SuperCapture/privacy.html

## Source Repository
https://github.com/KaylaONeal/SuperCapture

## App Store Review Notes
1. Permissions & Network: SuperCapture uses ScreenCaptureKit (`SCScreenshotManager`) solely when the user triggers a capture. All OCR and barcode decoding runs locally via Apple Vision; no screen captures or telemetry are uploaded. The `com.apple.security.network.client` entitlement is used only for StoreKit 2 transactions and downloading remote image URLs that the user explicitly pastes or drags from a webpage to pin.
2. App Sandbox: The Mac App Store build (`io.github.kaylaoneal.SuperCapture`, Team `76F7XS4UG9`) is strictly sandboxed (`com.apple.security.app-sandbox = true`). It uses Carbon global hotkey registration (no Accessibility permission required) and `NSWorkspace` frontmost app notifications to pause hotkeys in user-excluded apps. Auto-save folders use Security-Scoped Bookmarks (`com.apple.security.files.bookmarks.app-scope`).
3. StoreKit 2: Includes one Auto-Renewable Yearly Subscription (`io.github.kaylaoneal.SuperCapture.yearly`, $3.99/yr with 14-day free introductory offer) and one Non-Consumable Lifetime unlock (`io.github.kaylaoneal.SuperCapture.lifetime`, $9.99), plus Restore Purchases and a subscription-management warning if a subscriber upgrades to Lifetime.
