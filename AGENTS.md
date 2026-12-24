# SuperCapture Agent Instructions

- Project: macOS dual-distribution screenshot, retained-mode annotation, and floating reference workspace (`SuperCaptureMAS` + `SuperCaptureDirect` + `supercapture` CLI).
- Repository: `https://github.com/KaylaONeal/SuperCapture`
- Pages: `https://kaylaoneal.github.io/SuperCapture/`
- Apple Team ID: `76F7XS4UG9` (`hunan bage intelligent technology Co., LTD`)
- Bundle IDs:
  - `SuperCaptureMAS`: `io.github.kaylaoneal.SuperCapture` (App Sandbox enabled, StoreKit 2)
  - `SuperCaptureDirect`: `io.github.kaylaoneal.SuperCapture.direct` (App Sandbox disabled, `AXUIElement` + `CGEventTap` + `supercapture` CLI)
  - `supercapture`: `io.github.kaylaoneal.SuperCapture.cli`
- StoreKit 2 Product IDs:
  - `io.github.kaylaoneal.SuperCapture.yearly` ($3.99/yr, 14-day free introductory trial)
  - `io.github.kaylaoneal.SuperCapture.lifetime` ($9.99 non-consumable)
- Verification gate: run `./scripts/verify_build.sh` after any Swift, entitlement, Info.plist, or project.yml change. Never link `AXUIElement` or `CGEventTapCreate` into `SuperCaptureMAS`.
- Publishing boundary: never run `asc` submission/release or publish paid builds without explicit user confirmation. Keep signing keys in local keychain only.
