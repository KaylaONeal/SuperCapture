# SuperCapture — Mac App Store Metadata (English)

## App Name
SuperCapture: Snip & Pin

## Subtitle (30 chars max)
Screenshot, Pin, OCR & Board

## Promotional Text (170 chars max)
Snap with an instant action bar, pin references above full-screen apps, collaborate live on whiteboards via 4-digit PIN, and run offline OCR. 14-day free trial.

## Keywords (100 chars max)
annotation,mosaic,blur,redact,qr,color picker,loupe,whiteboard,floating,overlay,history,markup,draw

## Primary Category
Productivity

## Secondary Category
Graphics & Design

## Description
SuperCapture turns macOS screenshots into a calm, optical-grade visual workspace. Capture any region or window in Display P3, trigger Pin, OCR, QR, Save, or Copy from a floating action bar directly beneath your selection, annotate without flattening a single layer, and collaborate live on shared whiteboards with nearby Macs over your local network or Peer-to-Peer Wi-Fi.

INSTANT SELECTION ACTION BAR & PIXEL PRECISION
- Region, active window, delayed timer, custom size (px or dip), fixed-ratio, and repeat-last capture powered by Apple ScreenCaptureKit.
- Compact action bar docks right beneath your selection for one-click Pin, Vision OCR, QR decode, Save, Copy, or instant jump into Rectangle, Ellipse, Arrow, Pencil, Mosaic, or Text tools.
- Live pixel magnifier with crosshair, Display P3 color sampler, coordinate readout, and 1-pixel arrow-key nudging across Retina and external displays.
- Refresh any captured region or window in place to pull fresh pixels without redrawing your frame.

LIVE COLLABORATIVE WHITEBOARD (4-DIGIT PIN)
- Open an opaque or transparent Studio Whiteboard and start sharing with a fresh 4-digit PIN.
- Discover nearby Macs automatically over Local Network or Peer-to-Peer Wi-Fi (AWDL) with end-to-end encrypted MultipeerConnectivity — no cloud account or internet upload required.
- Draw together in real time with conflict-free vector sync, live collaborator cursors, and local Undo that never erases another teammate's strokes.

PIN REFERENCES ABOVE EVERY WORKSPACE
- Pin captures, clipboard images, web images, plain text, or editable color cards as non-activating floating panels that stay visible across Spaces and full-screen apps without stealing focus.
- Scroll to resize or adjust opacity, rotate, mirror, crop, convert to grayscale, invert colors, or switch transparent backgrounds.
- Organize pins into named groups, isolate one reference in Solo Mode, or batch-edit with multi-selection.

NON-DESTRUCTIVE VECTOR ANNOTATIONS & HISTORY
- Retained-mode engine keeps every annotation editable, rotatable, and selectable via click or lasso even after stepping back in history.
- Rectangle, rounded rectangle, ellipse, line, polyline, five arrow styles, pencil, marker, dynamic mosaic, Gaussian blur, numbered step counters, zoom magnifier lens, outlined text, and eraser.
- Replay every editing step, search local capture history, and reopen past captures for retained re-editing.

CRAFTED FOR MACOS PRIVACY & SPEED
- Native macOS Tahoe Liquid Glass floating chrome, adaptive Light and Dark surfaces, and a guided drag-to-grant permissions panel.
- On-device Apple Vision OCR (English, Chinese, Japanese) and QR/barcode decoding run 100% offline.
- Lazy pasteboard and file promises, security-scoped auto-save folders, password-manager exclusion, global hotkeys with per-app ignore rules, and native Share Sheet.

PRICING & FREE TRIAL
Start with a 14-day full-featured free trial. Unlock SuperCapture Pro with:
- Pro Yearly: $3.99/year (auto-renewable subscription, includes 14-day free introductory trial for eligible accounts).
- Pro Lifetime: $9.99 one-time purchase (pay once, own Pro forever).

Subscriptions renew automatically unless canceled at least 24 hours before the end of the current period. Manage or cancel anytime in System Settings > Apple Account > Subscriptions.

Terms of Use (Apple Standard EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy Policy: https://kaylaoneal.github.io/SuperCapture/privacy.html

## What's New (1.0.0)
Initial Mac App Store release of SuperCapture: ScreenCaptureKit capture with an instant selection action bar, non-activating floating reference pins, retained-mode vector annotation studio, 4-digit PIN collaborative whiteboard over LAN and Peer-to-Peer Wi-Fi, offline Vision OCR and QR decoding, guided drag-to-grant permissions, and StoreKit 2 Pro plans.

## Marketing URL
https://kaylaoneal.github.io/SuperCapture/

## Support URL
https://kaylaoneal.github.io/SuperCapture/support.html

## Privacy Policy URL
https://kaylaoneal.github.io/SuperCapture/privacy.html

## Source Repository
https://github.com/KaylaONeal/SuperCapture

## App Store Review Notes
1. Permissions & Local Networking: SuperCapture uses ScreenCaptureKit (`SCScreenshotManager`) solely when the user triggers a capture. All OCR and barcode decoding runs locally via Apple Vision; no screenshots or telemetry are sent to external servers. `com.apple.security.network.client` is used for StoreKit 2 transactions, user-initiated remote image URL pinning, and MultipeerConnectivity whiteboard collaboration. `com.apple.security.network.server`, `NSLocalNetworkUsageDescription`, and `NSBonjourServices` (`_scboard._tcp`, `_scboard._udp`) are used exclusively for optional user-initiated 4-digit PIN live whiteboard collaboration between nearby Macs over LAN or Peer-to-Peer Wi-Fi with TLS encryption required.
2. App Sandbox: The Mac App Store build (`io.github.kaylaoneal.SuperCapture`, Team `76F7XS4UG9`) is strictly sandboxed (`com.apple.security.app-sandbox = true`) with zero Accessibility (`AXUIElement`) or `CGEventTap` APIs. Global hotkeys use Carbon registration and `NSWorkspace` frontmost app notifications. Auto-save folders use Security-Scoped Bookmarks (`com.apple.security.files.bookmarks.app-scope`). Launch at Login uses `SMAppService.mainApp`.
3. StoreKit 2: Includes one Auto-Renewable Yearly Subscription (`io.github.kaylaoneal.SuperCapture.yearly`, $3.99/yr with 14-day free introductory offer) and one Non-Consumable Lifetime unlock (`io.github.kaylaoneal.SuperCapture.lifetime`, $9.99), plus Restore Purchases and Apple-native StoreKit 2 Offer Code redemption (`offerCodeRedemption`). No third-party license or promo code bypass exists in the Mac App Store binary.
