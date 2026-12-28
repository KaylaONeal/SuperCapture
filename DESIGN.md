# SuperCapture — macOS Design System (`DESIGN.md`)

## 1. Product Mode & Native Benchmarks
- **Surface Mode**: `Operate` — optical precision instrument built natively for macOS; scanability, keyboard speed, and native familiarity outrank ornament.
- **Brand Identity (Anchored to App Icon)**: Machined optical slate & glass, electric cobalt viewfinder brackets (`#2E7CF6`), single warm amber indicator LED (`#F59E0B`).
- **Window Archetypes**:
  - **Annotation Studio**: Full-bleed darkroom canvas (`≥75%` stage) + quiet top utility bar (dimensions, scale, gamut, undo/redo, primary export actions) + floating Liquid Glass bottom tool dock & contextual inspector capsule.
  - **Capture Overlay & Loupe**: Full-screen precision reticle, dynamic floating confirm HUD (`↵` / `Esc`), compact pixel loupe, and Liquid Glass bottom control pill.
  - **Capture History (`860×560`, min `680×440`)**: Native 2-pane `NavigationSplitView` (sidebar filters: All / Annotated / Display P3 / Today + search + Grid/List gallery + live detail/action footer).
  - **Pin Groups & Workspace (`700×480`, min `560×400`)**: Native 2-pane `NavigationSplitView` (Groups sidebar with counts & visibility + flat semantic Pin list with crisp dividers + anchored selection batch bar; zero cards-inside-cards).
  - **Settings (`660×480`, min `600×440`)**: Modern macOS System Settings sidebar navigation (`NavigationSplitView` with sidebar list + grouped `Form`, `.formStyle(.grouped)`) instead of a cramped 6-tab bar.
  - **Permissions Guide (`460pt`, non-resizable)**: Live Screen Recording & Edition status sheet using real `NSApp.applicationIconImage` + live Granted/Action Needed badges + Refresh.
  - **SuperCapture Pro Paywall (`500pt`, non-resizable)**: Restrained studio header with app icon, semantic Light/Dark plan cards (`Pro Yearly` vs `Pro Lifetime` with Best Value tag), 2×2 scannable capability grid, unobtrusive collapsible Direct license entry.
- **Native Benchmarks**:
  1. **CleanShot X** — crisp darkroom annotation HUD, zero-scroll export actions, unobtrusive floating pins.
  2. **macOS System Settings / Things / Finder** — quiet semantic chrome, native split views, inactive-window dimming, full keyboard parity.

## 2. Color & Surface Hierarchy
- **Accents (Semantic Roles Only)**:
  - `StudioTheme.cobalt` (`#2E7CF6`) — primary CTA, active tool, active selection.
  - `StudioTheme.amber` (`#F59E0B`) — precision signals (Super-Snip, Solo Mode, loupe crosshair, annotation indicator).
  - `StudioTheme.emerald` (`#10B981`) — granted permission, copied confirmation, active Pro.
  - `StudioTheme.crimson` (`#EF4444`) — destructive actions, validation errors.
- **Utility Window Surfaces (Light & Dark Parity)**:
  - Window canvas: `Color(nsColor: .windowBackgroundColor)`
  - Sidebar / secondary pane: native `NavigationSplitView` sidebar vibrancy
  - Elevated control / grouped row: `Color(nsColor: .controlBackgroundColor)`
  - Media / thumbnail backdrop: `Color(nsColor: .underPageBackgroundColor)`
  - Hairlines: `Color(nsColor: .separatorColor)` (`0.5pt` crisp on Retina)
- **Optical Darkroom Surfaces** (`AnnotationStudio`, `CaptureOverlay`, `MagnifierLoupe`):
  - Canvas stage: `#111419` neutral optical charcoal (preserves P3 screenshot color accuracy).
  - Darkroom hairline: `Color.white.opacity(0.12)`.
- **Inactive Window Rule**: Custom selectable cards and chips observe `@Environment(\.controlActiveState)` and desaturate to neutral tint when `.inactive`.

## 3. Material & Liquid Glass Rules (macOS 14–27)
- **Floating Chrome (macOS 26+ `.glassEffect` + `GlassEffectContainer`, macOS 14–15 `.hudWindow` / `.ultraThinMaterial` fallback)**:
  - Annotation Studio bottom tool dock, contextual tool inspector, history replay bar, inline text popover.
  - Capture Overlay confirm chip and bottom control pill.
  - Floating Pin hover pill chrome.
- **Solid Content Surfaces (NEVER Glass)**:
  - Settings grouped forms, History grid/list rows, Pin Group list rows, Permissions list, Paywall plan cards, Color/Text pin interiors.

## 4. Typography, Spacing & Concentricity
- **Font**: SF Pro (`system`), SF Mono for dimensions, coordinates, zoom %, hex codes, and shortcut keycaps.
- **Desktop Scale**:
  - Window / Sheet Heading: `16–18pt Semibold` (Paywall hero `20pt Bold`)
  - Section Header: `11–12pt Semibold .secondary`
  - Primary Label / Body: `13pt Regular` (`12.5pt Semibold` for list titles)
  - Secondary / Caption / Footer: `11pt Regular .secondary`
- **Numeric Rule**: Every dimension (`1280 × 720`), zoom %, opacity %, price, step counter, and timestamp uses `.monospacedDigit()` + `.lineLimit(1)`.
- **Spacing Rhythm**: `4 / 8 / 12 / 16 / 20pt`. Use `.controlSize(.small)` in floating HUDs and inspectors; `.controlSize(.regular)` in Settings and dialogs; `.controlSize(.large)` only on Paywall primary CTA.
- **Concentric Radii**: `outerRadius = innerRadius + padding` (e.g., `14pt` HUD dock with `6pt` padding → `8pt` tool buttons; `12pt` card with `4pt` inset → `8pt` inner media).

## 5. Desktop Ergonomics & Input Standards
- **Accessory App Main Menu**: Install standard `Edit` (`⌘Z`, `⇧⌘Z`, `⌘X`, `⌘C`, `⌘V`, `⌘A`) and `Window` (`⌘W`, `⌘M`) main menu so every TextField and utility window behaves like a first-class Mac app despite `LSUIElement = true`.
- **Window Persistence**: Utility windows persist frame via `setFrameAutosaveName`, open at tailored sizes, and respect `Esc` / `⌘W`.
- **Annotation Studio Shortcuts**: `V` Select, `L` Lasso, `R` Rect, `U` Rounded Rect, `O` Ellipse, `I` Line, `P` Polyline, `A` Arrow, `D` Pencil, `H` Marker, `M` Mosaic, `B` Blur, `T` Text, `N` Counter, `G` Magnify, `E` Eraser; `⌘C` Copy, `⇧⌘C` Copy as File, `⌘S` Save, `⌘P` Pin, `⌘Z`/`⇧⌘Z` Undo/Redo, `⌫` Delete selection, `Esc` cancel/close.
- **Tooltips**: 100% of icon-only controls carry `.help("Action (Shortcut)")`.
- **Motion Budget**: `100–160ms` `.snappy` / `.easeOut`; no decorative entrance choreography.

## 6. Project Ban List (Zero Tolerance)
- NO cards nested inside cards (`PinGroupManagerView` must use flat grouped rows inside split view, never boxes inside boxes).
- NO overflowing 22-button horizontal scroll toolbar hiding primary Copy/Save/Pin actions.
- NO Liquid Glass behind scrollable lists or glass stacked on glass.
- NO white-only swatch borders that vanish in Light Mode (`ColorPaletteBar` must adapt to appearance).
- NO `0`-count annotation badge noise on unannotated history captures.
- NO static/blind permission screen without live status verification (while keeping `AXUIElement`/`CGEventTapCreate` strictly out of `SuperCaptureMAS`).
- NO hardcoded `520×420` window size shared across unrelated utility windows.
- NO emoji standing in for SF Symbols, and NO unstyled `NSMenu` items without clear section headers & symbols.
