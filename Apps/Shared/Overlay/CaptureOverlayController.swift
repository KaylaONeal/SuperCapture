import AppKit
import CoreGraphics
import SuperCaptureCore
import SwiftUI

@MainActor
public final class CaptureOverlayController {
    private let renderer: CanvasRenderer
    private var overlayWindow: FullScreenCaptureOverlayWindow?
    private var overlayViewModel: CaptureOverlayViewModel?
    private var keyMonitor: Any?
    private var studioWindow: NSWindow?
    private var studioWindowDelegate: StudioWindowCloseDelegate?

    public init(renderer: CanvasRenderer) {
        self.renderer = renderer
    }

    public func beginInteractiveCapture(
        frame: CapturedFrame,
        windows: [DetectedElementBounds],
        preferences: AppPreferences,
        channel: DistributionChannel,
        hierarchyLookup: @escaping @MainActor (DisplayPoint) -> [DetectedElementBounds],
        initialMode: CaptureMode,
        initialAspectRatio: AspectRatioConstraint,
        onCancel: @escaping @MainActor () -> Void,
        onCompleteSelection: @escaping @MainActor (CGImage, AnnotationDocument) -> Void
    ) {
        closeOverlay()

        let screen = Self.matchingScreen(for: frame.logicalRect) ?? NSScreen.main ?? NSScreen.screens.first
        guard let targetScreen = screen else {
            onCancel()
            return
        }

        let panel = FullScreenCaptureOverlayWindow(screen: targetScreen)
        let viewModel = CaptureOverlayViewModel(
            frame: frame,
            renderer: renderer,
            windows: windows,
            preferences: preferences,
            channel: channel,
            hierarchyLookup: hierarchyLookup,
            initialMode: initialMode,
            initialAspectRatio: initialAspectRatio,
            onCancel: { [weak self] in
                self?.closeOverlay()
                onCancel()
            },
            onCompleteSelection: { [weak self] image, document in
                self?.closeOverlay()
                onCompleteSelection(image, document)
            }
        )

        let initialMouse = Self.localPoint(fromScreenMouse: NSEvent.mouseLocation, in: targetScreen)
        viewModel.updateHover(localPoint: initialMouse)

        let hostingView = NSHostingView(rootView: CaptureOverlayCanvasView(viewModel: viewModel))
        hostingView.frame = NSRect(origin: .zero, size: targetScreen.frame.size)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

        panel.onKeyDownEvent = { [weak panel, weak viewModel] event in
            guard let panel, let viewModel else { return false }
            return Self.routeOverlayKeyEvent(event, in: panel, viewModel: viewModel)
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak panel, weak viewModel] event in
            guard let panel, let viewModel, event.window === panel else {
                return event
            }
            if Self.routeOverlayKeyEvent(event, in: panel, viewModel: viewModel) {
                return nil
            }
            return event
        }

        overlayViewModel = viewModel
        overlayWindow = panel

        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    public func openAnnotationStudioWindow(
        baseImage: CGImage?,
        document: AnnotationDocument,
        palette: Binding<ColorPalette>,
        sendToAppBundleIDs: [String],
        actions: AnnotationActions
    ) {
        closeAnnotationStudio()

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let desiredWidth = max(840, min(visibleFrame.width * 0.92, document.logicalSize.width + 96))
        let desiredHeight = max(560, min(visibleFrame.height * 0.90, document.logicalSize.height + 176))
        let originX = visibleFrame.midX - desiredWidth / 2
        let originY = visibleFrame.midY - desiredHeight / 2
        let contentRect = NSRect(x: originX, y: originY, width: desiredWidth, height: desiredHeight)

        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(red: 0.067, green: 0.078, blue: 0.102, alpha: 1.0)
        window.minSize = NSSize(width: 720, height: 480)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let delegate = StudioWindowCloseDelegate { [weak self] in
            self?.studioWindow = nil
            self?.studioWindowDelegate = nil
            actions.onClose()
        }
        window.delegate = delegate

        let studioView = AnnotationStudioView(
            baseImage: baseImage,
            initialDocument: document,
            palette: palette,
            sendToAppBundleIDs: sendToAppBundleIDs,
            actions: actions,
            renderer: renderer
        )
        let hostingView = NSHostingView(rootView: studioView)
        hostingView.frame = NSRect(origin: .zero, size: contentRect.size)
        hostingView.autoresizingMask = [.width, .height]
        window.contentView = hostingView

        studioWindowDelegate = delegate
        studioWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    public func closeOverlay() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        overlayWindow?.onKeyDownEvent = nil
        overlayWindow?.orderOut(nil)
        overlayWindow?.close()
        overlayWindow = nil
        overlayViewModel = nil
    }

    public func closeAnnotationStudio() {
        studioWindowDelegate?.suppressCallback = true
        studioWindow?.delegate = nil
        studioWindow?.orderOut(nil)
        studioWindow?.close()
        studioWindow = nil
        studioWindowDelegate = nil
    }

    private static func routeOverlayKeyEvent(
        _ event: NSEvent,
        in panel: FullScreenCaptureOverlayWindow,
        viewModel: CaptureOverlayViewModel
    ) -> Bool {
        if panel.firstResponder is NSTextView {
            if event.keyCode == 53 {
                panel.makeFirstResponder(nil)
                return true
            }
            return false
        }
        return viewModel.handleKeyDown(event)
    }

    private static func matchingScreen(for logicalRect: PointRect) -> NSScreen? {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else {
            return NSScreen.main
        }
        return NSScreen.screens.min { lhs, rhs in
            let lhsCG = CGRect(
                x: lhs.frame.origin.x,
                y: primaryHeight - (lhs.frame.origin.y + lhs.frame.height),
                width: lhs.frame.width,
                height: lhs.frame.height
            )
            let rhsCG = CGRect(
                x: rhs.frame.origin.x,
                y: primaryHeight - (rhs.frame.origin.y + rhs.frame.height),
                width: rhs.frame.width,
                height: rhs.frame.height
            )
            let lhsScore = abs(lhsCG.origin.x - logicalRect.origin.x) + abs(lhsCG.origin.y - logicalRect.origin.y)
                + abs(lhsCG.width - logicalRect.size.width) + abs(lhsCG.height - logicalRect.size.height)
            let rhsScore = abs(rhsCG.origin.x - logicalRect.origin.x) + abs(rhsCG.origin.y - logicalRect.origin.y)
                + abs(rhsCG.width - logicalRect.size.width) + abs(rhsCG.height - logicalRect.size.height)
            return lhsScore < rhsScore
        }
    }

    private static func localPoint(fromScreenMouse mouseLocation: NSPoint, in screen: NSScreen) -> DisplayPoint {
        let localX = min(max(mouseLocation.x - screen.frame.origin.x, 0), screen.frame.width)
        let localY = min(max(screen.frame.maxY - mouseLocation.y, 0), screen.frame.height)
        return DisplayPoint(x: Double(localX), y: Double(localY))
    }
}

@MainActor
private final class StudioWindowCloseDelegate: NSObject, NSWindowDelegate {
    var suppressCallback = false
    private let onClosed: @MainActor () -> Void

    init(onClosed: @escaping @MainActor () -> Void) {
        self.onClosed = onClosed
    }

    func windowWillClose(_ notification: Notification) {
        guard !suppressCallback else { return }
        onClosed()
    }
}

private enum OverlayResizeHandle: CaseIterable, Equatable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left
}

private enum OverlayDragMode: Equatable {
    case none
    case creating(anchor: DisplayPoint)
    case moving(startPoint: DisplayPoint, initialRect: PointRect)
    case resizing(handle: OverlayResizeHandle, initialRect: PointRect)
}

@MainActor
private final class CaptureOverlayViewModel: ObservableObject {
    let frame: CapturedFrame
    let renderer: CanvasRenderer
    let windows: [DetectedElementBounds]
    let preferences: AppPreferences
    let channel: DistributionChannel
    let hierarchyLookup: @MainActor (DisplayPoint) -> [DetectedElementBounds]
    let onCancel: @MainActor () -> Void
    let onCompleteSelection: @MainActor (CGImage, AnnotationDocument) -> Void

    @Published var sessionState: CaptureSessionState
    @Published var magnifierConfig: MagnifierConfig
    @Published var sampledColor: ManagedColor = .studioObsidian
    @Published var customSizeInput: String = ""
    @Published var customSizeInvalid: Bool = false
    @Published var hasLockedManualSelection: Bool = false
    @Published var dragMode: OverlayDragMode = .none

    private var lastHierarchyPoint: DisplayPoint?
    private var lastTabCyclePoint: DisplayPoint?
    private var preDragSelectionSnapshot: SelectionState?
    private var lastTapTime: Date = .distantPast
    private var lastTapPoint: DisplayPoint = .zero

    init(
        frame: CapturedFrame,
        renderer: CanvasRenderer,
        windows: [DetectedElementBounds],
        preferences: AppPreferences,
        channel: DistributionChannel,
        hierarchyLookup: @escaping @MainActor (DisplayPoint) -> [DetectedElementBounds],
        initialMode: CaptureMode,
        initialAspectRatio: AspectRatioConstraint,
        onCancel: @escaping @MainActor () -> Void,
        onCompleteSelection: @escaping @MainActor (CGImage, AnnotationDocument) -> Void
    ) {
        self.frame = frame
        self.renderer = renderer
        self.windows = windows
        self.preferences = preferences
        self.channel = channel
        self.hierarchyLookup = hierarchyLookup
        self.onCancel = onCancel
        self.onCompleteSelection = onCompleteSelection
        self.magnifierConfig = preferences.magnifier

        let display = DisplayDescriptor(
            id: 0,
            logicalFrame: frame.logicalRect,
            scaleFactor: frame.scaleFactor,
            colorSpaceName: frame.colorGamut == .displayP3 ? "Display P3" : "sRGB",
            isPrimary: true
        )
        let windowTargets = Self.makeWindowTargets(from: windows)
        var state = CaptureSessionState(
            display: display,
            channel: channel,
            preferredUnit: preferences.preferredUnit,
            detectedTargets: windowTargets
        )
        let effectiveMode: CaptureMode = initialMode == .superSnip ? .superSnip : .region
        let config = CaptureConfig(
            mode: effectiveMode,
            delaySeconds: 0,
            includeCursor: preferences.autoSave.defaultIncludeCursor,
            preferredUnit: preferences.preferredUnit,
            aspectRatio: initialAspectRatio,
            displayID: 0
        )
        _ = try? CaptureSessionReducer.reduce(&state, action: .start(config))
        self.sessionState = state
    }

    var selection: SelectionState {
        if case let .selecting(sel) = sessionState.phase {
            return sel
        }
        return SelectionState(unit: preferences.preferredUnit)
    }

    var localSelectionRect: CGRect {
        globalToLocal(selection.rect)
    }

    var localCursorPoint: CGPoint {
        globalToLocal(selection.cursorPoint)
    }

    var cursorPixelPoint: PixelPoint {
        pixelPoint(forGlobal: selection.cursorPoint)
    }

    var activeDimensionLabel: String? {
        guard !selection.rect.isEmpty else { return nil }
        return selection.formattedDimensions(scale: frame.scaleFactor)
    }

    var activeTargetBadge: String? {
        guard let target = selection.activeTarget else { return nil }
        let label = target.title.isEmpty ? target.kind.rawValue.capitalized : target.title
        if selection.targetChain.count > 1 && DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel) {
            return "\(label)  \(selection.targetChainIndex + 1)/\(selection.targetChain.count)  Tab"
        }
        return label
    }

    func localToGlobal(_ localPoint: DisplayPoint) -> DisplayPoint {
        DisplayPoint(
            x: frame.logicalRect.origin.x + localPoint.x,
            y: frame.logicalRect.origin.y + localPoint.y
        )
    }

    func globalToLocal(_ globalPoint: DisplayPoint) -> CGPoint {
        CGPoint(
            x: globalPoint.x - frame.logicalRect.origin.x,
            y: globalPoint.y - frame.logicalRect.origin.y
        )
    }

    func globalToLocal(_ globalRect: PointRect) -> CGRect {
        CGRect(
            x: globalRect.origin.x - frame.logicalRect.origin.x,
            y: globalRect.origin.y - frame.logicalRect.origin.y,
            width: globalRect.size.width,
            height: globalRect.size.height
        )
    }

    func pixelPoint(forGlobal globalPoint: DisplayPoint) -> PixelPoint {
        let localX = globalPoint.x - frame.logicalRect.origin.x
        let localY = globalPoint.y - frame.logicalRect.origin.y
        let pxX = Int((localX * frame.scaleFactor.rawValue).rounded(.down))
        let pxY = Int((localY * frame.scaleFactor.rawValue).rounded(.down))
        return PixelPoint(
            x: min(max(pxX, 0), max(0, frame.image.width - 1)),
            y: min(max(pxY, 0), max(0, frame.image.height - 1))
        )
    }

    func updateHover(localPoint: DisplayPoint) {
        let globalPoint = localToGlobal(localPoint)
        if !hasLockedManualSelection && dragMode == .none {
            if let tabPoint = lastTabCyclePoint,
               hypot(globalPoint.x - tabPoint.x, globalPoint.y - tabPoint.y) < 4.0 {
                updateCursorPointOnly(globalPoint)
                refreshSampledColor(at: globalPoint)
                return
            }
            lastTabCyclePoint = nil
            refreshHierarchyTargetsIfNeeded(at: globalPoint, force: false)
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .hover(globalPoint))
            mutateSelection { sel in
                if let hovered = sel.activeTarget {
                    sel.rect = DisplayCoordinateSpace.clamped(hovered.frame, to: frame.logicalRect)
                } else {
                    sel.rect = .zero
                }
            }
        } else {
            updateCursorPointOnly(globalPoint)
        }
        refreshSampledColor(at: globalPoint)
    }

    func handleDragChanged(startLocal: DisplayPoint, currentLocal: DisplayPoint) {
        let startGlobal = localToGlobal(startLocal)
        let currentGlobal = localToGlobal(currentLocal)

        if dragMode == .none {
            if hasLockedManualSelection, let handle = hitTestResizeHandle(localPoint: startLocal) {
                dragMode = .resizing(handle: handle, initialRect: selection.rect)
            } else if hasLockedManualSelection && selection.rect.contains(startGlobal) {
                dragMode = .moving(startPoint: startGlobal, initialRect: selection.rect)
            } else {
                preDragSelectionSnapshot = selection
                dragMode = .creating(anchor: startGlobal)
                _ = try? CaptureSessionReducer.reduce(&sessionState, action: .beginDrag(startGlobal))
            }
        }

        switch dragMode {
        case .creating:
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .updateDrag(currentGlobal))

        case let .moving(origin, initialRect):
            let dx = currentGlobal.x - origin.x
            let dy = currentGlobal.y - origin.y
            let bounds = frame.logicalRect
            let clampedX = min(max(initialRect.origin.x + dx, bounds.minX), max(bounds.minX, bounds.maxX - initialRect.size.width))
            let clampedY = min(max(initialRect.origin.y + dy, bounds.minY), max(bounds.minY, bounds.maxY - initialRect.size.height))
            let moved = DisplayCoordinateSpace.pixelAligned(
                PointRect(origin: DisplayPoint(x: clampedX, y: clampedY), size: initialRect.size),
                scale: frame.scaleFactor
            )
            mutateSelection { sel in
                sel.rect = moved
                sel.cursorPoint = currentGlobal
                sel.activeTarget = nil
            }

        case let .resizing(handle, initialRect):
            let resized = computeResizedRect(handle: handle, initialRect: initialRect, current: currentGlobal)
            mutateSelection { sel in
                sel.rect = resized
                sel.cursorPoint = currentGlobal
                sel.activeTarget = nil
            }

        case .none:
            break
        }

        refreshSampledColor(at: currentGlobal)
    }

    func handleDragEnded(startLocal: DisplayPoint, currentLocal: DisplayPoint) {
        let travel = hypot(currentLocal.x - startLocal.x, currentLocal.y - startLocal.y)
        let currentGlobal = localToGlobal(currentLocal)
        let now = Date()
        let isDoubleClick = now.timeIntervalSince(lastTapTime) < 0.34
            && hypot(currentLocal.x - lastTapPoint.x, currentLocal.y - lastTapPoint.y) < 10
        lastTapTime = now
        lastTapPoint = currentLocal

        let finishedMode = dragMode
        let savedSnapshot = preDragSelectionSnapshot
        dragMode = .none
        preDragSelectionSnapshot = nil

        switch finishedMode {
        case .creating:
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .endDrag)
            if travel < 4 {
                if let savedSnapshot, !savedSnapshot.rect.isEmpty {
                    mutateSelection { sel in
                        sel.rect = savedSnapshot.rect
                        sel.activeTarget = savedSnapshot.activeTarget
                        sel.targetChain = savedSnapshot.targetChain
                        sel.targetChainIndex = savedSnapshot.targetChainIndex
                        sel.cursorPoint = currentGlobal
                    }
                } else {
                    refreshHierarchyTargetsIfNeeded(at: currentGlobal, force: true)
                    _ = try? CaptureSessionReducer.reduce(&sessionState, action: .hover(currentGlobal))
                    mutateSelection { sel in
                        if let hovered = sel.activeTarget {
                            sel.rect = DisplayCoordinateSpace.clamped(hovered.frame, to: frame.logicalRect)
                        }
                    }
                }
                if !selection.rect.isEmpty {
                    if isDoubleClick {
                        confirmSelection()
                    } else {
                        hasLockedManualSelection = true
                    }
                }
            } else if !selection.rect.isEmpty {
                hasLockedManualSelection = true
            }

        case .moving:
            if travel < 4 && isDoubleClick {
                confirmSelection()
            }

        case .resizing:
            if !selection.rect.isEmpty {
                hasLockedManualSelection = true
            }

        case .none:
            if isDoubleClick && !selection.rect.isEmpty {
                confirmSelection()
            }
        }
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        let shift = event.modifierFlags.contains(.shift)
        let step = shift ? 10 : 1

        switch event.keyCode {
        case 53:
            onCancel()
            return true
        case 36, 76, 49:
            confirmSelection()
            return true
        case 48:
            cycleHierarchy(reverse: shift)
            return true
        case 123:
            nudge(dxPixels: -step, dyPixels: 0)
            return true
        case 124:
            nudge(dxPixels: step, dyPixels: 0)
            return true
        case 125:
            nudge(dxPixels: 0, dyPixels: step)
            return true
        case 126:
            nudge(dxPixels: 0, dyPixels: -step)
            return true
        default:
            break
        }

        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) {
            return false
        }

        guard let key = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        switch key {
        case "u":
            toggleUnit()
            return true
        case "m":
            toggleMagnifier()
            return true
        case "s":
            toggleSuperSnip()
            return true
        default:
            return false
        }
    }

    func nudge(dxPixels: Int, dyPixels: Int) {
        if hasLockedManualSelection && !selection.rect.isEmpty && dragMode == .none {
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .nudgeSelection(dxPixels: dxPixels, dyPixels: dyPixels))
            let nudgedCursor = DisplayCoordinateSpace.nudge(
                selection.cursorPoint,
                dxPixels: dxPixels,
                dyPixels: dyPixels,
                scale: frame.scaleFactor
            )
            let clamped = clampPoint(nudgedCursor)
            updateCursorPointOnly(clamped)
            refreshSampledColor(at: clamped)
        } else {
            let currentCursor = selection.cursorPoint
            let nudged = clampPoint(DisplayCoordinateSpace.nudge(
                currentCursor,
                dxPixels: dxPixels,
                dyPixels: dyPixels,
                scale: frame.scaleFactor
            ))
            refreshHierarchyTargetsIfNeeded(at: nudged, force: false)
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .nudgeCursor(dxPixels: dxPixels, dyPixels: dyPixels))
            refreshSampledColor(at: selection.cursorPoint)
        }
    }

    func cycleHierarchy(reverse: Bool) {
        refreshHierarchyTargetsIfNeeded(at: selection.cursorPoint, force: true)
        if selection.targetChain.isEmpty {
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .hover(selection.cursorPoint))
        }
        _ = try? CaptureSessionReducer.reduce(&sessionState, action: .cycleTarget(step: reverse ? -1 : 1))
        lastTabCyclePoint = selection.cursorPoint
        if !selection.rect.isEmpty {
            hasLockedManualSelection = false
        }
    }

    func toggleUnit() {
        _ = try? CaptureSessionReducer.reduce(&sessionState, action: .toggleUnit)
    }

    func toggleMagnifier() {
        magnifierConfig.isHidden.toggle()
    }

    func toggleSuperSnip() {
        _ = try? CaptureSessionReducer.reduce(&sessionState, action: .toggleSuperSnip)
        if selection.isSuperSnipActive {
            hasLockedManualSelection = false
            refreshHierarchyTargetsIfNeeded(at: selection.cursorPoint, force: true)
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .hover(selection.cursorPoint))
        }
    }

    func setAspectRatio(_ ratio: AspectRatioConstraint) {
        _ = try? CaptureSessionReducer.reduce(&sessionState, action: .setAspectRatio(ratio))
    }

    func applyCustomSize() {
        let trimmed = customSizeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            customSizeInvalid = false
            return
        }
        do {
            _ = try CaptureSessionReducer.reduce(&sessionState, action: .applyCustomSize(trimmed))
            customSizeInvalid = false
            hasLockedManualSelection = true
            NSApp.keyWindow?.makeFirstResponder(nil)
        } catch {
            customSizeInvalid = true
        }
    }

    func openWhiteboard() {
        let size = selection.rect.isEmpty
            ? DisplaySize(width: 960, height: 640)
            : selection.rect.size
        let metadata = CaptureSourceMetadata(
            captureKind: .whiteboard,
            sourceRect: PointRect(origin: .zero, size: size),
            includedCursor: false
        )
        let presentation = CanvasPresentation(
            cornerRadius: preferences.autoSave.defaultCornerRadius,
            shadow: ShadowSpec(isEnabled: preferences.autoSave.defaultIncludeShadow),
            whiteboardMode: .opaque(.studioAlabaster),
            alphaBackground: .solid(.studioAlabaster)
        )
        let document = AnnotationDocument(
            logicalSize: size,
            scaleFactor: frame.scaleFactor,
            colorGamut: frame.colorGamut,
            sourceMetadata: metadata,
            presentation: presentation
        )
        guard let image = try? renderer.render(baseImage: nil, document: document, forExport: false) else {
            return
        }
        onCompleteSelection(image, document)
    }

    func confirmSelection() {
        let rect = selection.rect
        guard !rect.isEmpty else { return }

        let pixelRect = DisplayCoordinateSpace.toPixelRect(
            rect,
            relativeTo: frame.logicalRect.origin,
            scale: frame.scaleFactor
        )
        let imageBounds = CGRect(x: 0, y: 0, width: frame.image.width, height: frame.image.height)
        let clampedCrop = pixelRect.cgRect.intersection(imageBounds).integral
        guard !clampedCrop.isEmpty, let cropped = frame.image.cropping(to: clampedCrop) else {
            return
        }

        let target = selection.activeTarget
        let metadata = CaptureSourceMetadata(
            captureKind: target?.kind ?? .region,
            windowID: target?.windowID ?? frame.windowID,
            windowTitle: target?.title ?? frame.windowTitle,
            ownerBundleID: target?.ownerBundleID ?? frame.ownerBundleID,
            sourceRect: rect,
            includedCursor: preferences.autoSave.defaultIncludeCursor
        )
        let presentation = CanvasPresentation(
            cornerRadius: preferences.autoSave.defaultCornerRadius,
            shadow: ShadowSpec(isEnabled: preferences.autoSave.defaultIncludeShadow)
        )
        let document = AnnotationDocument(
            logicalSize: DisplayCoordinateSpace.toDisplaySize(
                PixelSize(width: cropped.width, height: cropped.height),
                scale: frame.scaleFactor
            ),
            scaleFactor: frame.scaleFactor,
            colorGamut: frame.colorGamut,
            sourceMetadata: metadata,
            presentation: presentation
        )
        _ = try? CaptureSessionReducer.reduce(&sessionState, action: .confirmSelection())
        onCompleteSelection(cropped, document)
    }

    private func refreshHierarchyTargetsIfNeeded(at globalPoint: DisplayPoint, force: Bool) {
        guard DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel) else {
            return
        }
        if !force, let last = lastHierarchyPoint, hypot(globalPoint.x - last.x, globalPoint.y - last.y) < 2.0 {
            return
        }
        lastHierarchyPoint = globalPoint

        let rawElements = hierarchyLookup(globalPoint).filter { $0.frame.contains(globalPoint) }
        var targets = Self.makeWindowTargets(from: windows)

        guard !rawElements.isEmpty else {
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .updateDetectedTargets(targets))
            return
        }

        let sortedElements = deduplicateBounds(rawElements).sorted { lhs, rhs in
            let lhsArea = lhs.frame.size.width * lhs.frame.size.height
            let rhsArea = rhs.frame.size.width * rhs.frame.size.height
            return lhsArea > rhsArea
        }

        let nestedElementTree = Self.buildNestedTargetChain(from: sortedElements)
        if let containingWindowIndex = targets.firstIndex(where: { $0.frame.contains(globalPoint) }) {
            let win = targets[containingWindowIndex]
            let children = nestedElementTree.map { child -> [DetectedTarget] in
                if Self.framesApproximatelyEqual(win.frame, child.frame) {
                    return child.hierarchy
                }
                return [child]
            } ?? []
            targets[containingWindowIndex] = DetectedTarget(
                id: win.id,
                kind: win.kind,
                title: win.title,
                ownerBundleID: win.ownerBundleID,
                windowID: win.windowID,
                frame: win.frame,
                hierarchy: children
            )
        } else if let nestedElementTree {
            targets.insert(nestedElementTree, at: 0)
        }

        _ = try? CaptureSessionReducer.reduce(&sessionState, action: .updateDetectedTargets(targets))
    }

    private func deduplicateBounds(_ elements: [DetectedElementBounds]) -> [DetectedElementBounds] {
        var unique: [DetectedElementBounds] = []
        for elem in elements {
            if !unique.contains(where: { Self.framesApproximatelyEqual($0.frame, elem.frame) }) {
                unique.append(elem)
            }
        }
        return unique
    }

    private static func framesApproximatelyEqual(_ lhs: PointRect, _ rhs: PointRect) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) < 2.0
            && abs(lhs.origin.y - rhs.origin.y) < 2.0
            && abs(lhs.size.width - rhs.size.width) < 2.0
            && abs(lhs.size.height - rhs.size.height) < 2.0
    }

    private static func makeWindowTargets(from windows: [DetectedElementBounds]) -> [DetectedTarget] {
        windows.enumerated().map { index, elem in
            DetectedTarget(
                id: "window-\(elem.windowID ?? UInt32(index))-\(index)",
                kind: .window,
                title: elem.title ?? elem.role,
                ownerBundleID: elem.ownerBundleID,
                windowID: elem.windowID,
                frame: elem.frame
            )
        }
    }

    private static func buildNestedTargetChain(from elements: [DetectedElementBounds]) -> DetectedTarget? {
        guard !elements.isEmpty else { return nil }
        var current: DetectedTarget?
        for (offset, elem) in elements.enumerated().reversed() {
            let label = [elem.role, elem.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let target = DetectedTarget(
                id: "ax-\(offset)-\(Int(elem.frame.minX))-\(Int(elem.frame.minY))",
                kind: .element,
                title: label.isEmpty ? elem.role : label,
                ownerBundleID: elem.ownerBundleID,
                windowID: elem.windowID,
                frame: elem.frame,
                hierarchy: current.map { [$0] } ?? []
            )
            current = target
        }
        return current
    }

    private func hitTestResizeHandle(localPoint: DisplayPoint) -> OverlayResizeHandle? {
        let rect = localSelectionRect
        guard !rect.isEmpty else { return nil }
        let tolerance: CGFloat = 10
        for handle in OverlayResizeHandle.allCases {
            let center = handlePosition(handle, in: rect)
            if hypot(CGFloat(localPoint.x) - center.x, CGFloat(localPoint.y) - center.y) <= tolerance {
                return handle
            }
        }
        return nil
    }

    func handlePosition(_ handle: OverlayResizeHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    private func computeResizedRect(handle: OverlayResizeHandle, initialRect: PointRect, current: DisplayPoint) -> PointRect {
        let bounds = frame.logicalRect
        let clamped = clampPoint(current)
        var minX = initialRect.minX
        var maxX = initialRect.maxX
        var minY = initialRect.minY
        var maxY = initialRect.maxY

        switch handle {
        case .topLeft:
            minX = clamped.x
            minY = clamped.y
        case .top:
            minY = clamped.y
        case .topRight:
            maxX = clamped.x
            minY = clamped.y
        case .right:
            maxX = clamped.x
        case .bottomRight:
            maxX = clamped.x
            maxY = clamped.y
        case .bottom:
            maxY = clamped.y
        case .bottomLeft:
            minX = clamped.x
            maxY = clamped.y
        case .left:
            minX = clamped.x
        }

        let raw: PointRect
        if selection.aspectRatio.ratio != nil {
            let anchor: DisplayPoint
            switch handle {
            case .topLeft: anchor = DisplayPoint(x: initialRect.maxX, y: initialRect.maxY)
            case .topRight: anchor = DisplayPoint(x: initialRect.minX, y: initialRect.maxY)
            case .bottomRight: anchor = DisplayPoint(x: initialRect.minX, y: initialRect.minY)
            case .bottomLeft: anchor = DisplayPoint(x: initialRect.maxX, y: initialRect.minY)
            default:
                anchor = DisplayPoint(x: minX, y: minY)
            }
            if handle == .topLeft || handle == .topRight || handle == .bottomRight || handle == .bottomLeft {
                raw = DisplayCoordinateSpace.constrainedRect(anchor: anchor, current: clamped, constraint: selection.aspectRatio)
            } else {
                raw = PointRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
        } else {
            raw = PointRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }

        return DisplayCoordinateSpace.pixelAligned(
            DisplayCoordinateSpace.clamped(raw, to: bounds),
            scale: frame.scaleFactor
        )
    }

    private func clampPoint(_ point: DisplayPoint) -> DisplayPoint {
        DisplayPoint(
            x: min(max(point.x, frame.logicalRect.minX), frame.logicalRect.maxX),
            y: min(max(point.y, frame.logicalRect.minY), frame.logicalRect.maxY)
        )
    }

    private func updateCursorPointOnly(_ globalPoint: DisplayPoint) {
        mutateSelection { sel in
            sel.cursorPoint = globalPoint
        }
    }

    private func mutateSelection(_ transform: (inout SelectionState) -> Void) {
        guard case var .selecting(sel) = sessionState.phase else { return }
        transform(&sel)
        sessionState.phase = .selecting(sel)
    }

    private func refreshSampledColor(at globalPoint: DisplayPoint) {
        let px = pixelPoint(forGlobal: globalPoint)
        if let sampled = renderer.samplePixelColor(in: frame.image, at: px, gamut: frame.colorGamut) {
            sampledColor = sampled
        }
    }
}

private struct CaptureOverlayCanvasView: View {
    @ObservedObject var viewModel: CaptureOverlayViewModel

    private let aspectOptions: [(String, AspectRatioConstraint)] = [
        ("Free", .free),
        ("1:1", .square),
        ("16:9", .widescreen16x9),
        ("16:10", .macDisplay16x10),
        ("4:3", .classic4x3)
    ]

    var body: some View {
        let canvasSize = viewModel.frame.logicalRect.size.cgSize
        let selectionRect = viewModel.localSelectionRect
        let accentColor = viewModel.selection.isSuperSnipActive ? StudioTheme.amber : StudioTheme.cobalt

        ZStack {
            Image(decorative: viewModel.frame.image, scale: CGFloat(viewModel.frame.scaleFactor.rawValue))
                .interpolation(.none)
                .resizable()
                .frame(width: canvasSize.width, height: canvasSize.height)

            Canvas { context, size in
                let fullRect = CGRect(origin: .zero, size: size)
                var dimPath = Path()
                dimPath.addRect(fullRect)
                if !selectionRect.isEmpty {
                    dimPath.addRect(selectionRect)
                }
                context.fill(dimPath, with: .color(Color.black.opacity(0.46)), style: FillStyle(eoFill: true))

                if !selectionRect.isEmpty {
                    let outerStroke = Path(selectionRect)
                    context.stroke(outerStroke, with: .color(accentColor), lineWidth: 1.75)

                    if selectionRect.width > 12 && selectionRect.height > 12 {
                        let innerStroke = Path(selectionRect.insetBy(dx: 1.5, dy: 1.5))
                        context.stroke(innerStroke, with: .color(Color.white.opacity(0.42)), lineWidth: 0.75)
                    }

                    if viewModel.selection.isDragging && selectionRect.width > 64 && selectionRect.height > 64 {
                        var grid = Path()
                        for fraction in [1.0 / 3.0, 2.0 / 3.0] {
                            let gx = selectionRect.minX + selectionRect.width * fraction
                            grid.move(to: CGPoint(x: gx, y: selectionRect.minY))
                            grid.addLine(to: CGPoint(x: gx, y: selectionRect.maxY))
                            let gy = selectionRect.minY + selectionRect.height * fraction
                            grid.move(to: CGPoint(x: selectionRect.minX, y: gy))
                            grid.addLine(to: CGPoint(x: selectionRect.maxX, y: gy))
                        }
                        context.stroke(grid, with: .color(Color.white.opacity(0.24)), lineWidth: 0.75)
                    }

                    if viewModel.hasLockedManualSelection {
                        for handle in OverlayResizeHandle.allCases {
                            let pt = viewModel.handlePosition(handle, in: selectionRect)
                            let handleBox = CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)
                            context.fill(Path(handleBox), with: .color(.white))
                            context.stroke(Path(handleBox), with: .color(accentColor), lineWidth: 1.25)
                        }
                    }
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case let .active(location) = phase {
                    viewModel.updateHover(localPoint: DisplayPoint(location))
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        viewModel.handleDragChanged(
                            startLocal: DisplayPoint(value.startLocation),
                            currentLocal: DisplayPoint(value.location)
                        )
                    }
                    .onEnded { value in
                        viewModel.handleDragEnded(
                            startLocal: DisplayPoint(value.startLocation),
                            currentLocal: DisplayPoint(value.location)
                        )
                    }
            )

            if !selectionRect.isEmpty {
                selectionHeaderBadge(for: selectionRect, canvasSize: canvasSize, accent: accentColor)
                    .allowsHitTesting(false)
            }

            if viewModel.hasLockedManualSelection && !selectionRect.isEmpty && viewModel.dragMode == .none {
                selectionConfirmChip(for: selectionRect, canvasSize: canvasSize)
            }

            if !viewModel.magnifierConfig.isHidden {
                loupeView(canvasSize: canvasSize)
                    .allowsHitTesting(false)
            }

            VStack {
                Spacer()
                bottomControlPill
                    .padding(.bottom, 28)
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private func selectionHeaderBadge(for rect: CGRect, canvasSize: CGSize, accent: Color) -> some View {
        let badgeY = rect.minY > 34 ? rect.minY - 18 : min(rect.minY + 18, canvasSize.height - 20)
        let badgeX = min(max(rect.minX + 96, 108), max(108, canvasSize.width - 140))

        return HStack(spacing: 8) {
            if let dim = viewModel.activeDimensionLabel {
                Text(dim)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            if let targetBadge = viewModel.activeTargetBadge {
                Text(targetBadge)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(accent == StudioTheme.amber ? StudioTheme.amber : Color.white.opacity(0.78))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(StudioTheme.obsidianSurface.opacity(0.92), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(accent.opacity(0.6), lineWidth: 1)
        )
        .position(x: badgeX, y: badgeY)
    }

    private func selectionConfirmChip(for rect: CGRect, canvasSize: CGSize) -> some View {
        let chipY = rect.maxY + 26 < canvasSize.height - 84 ? rect.maxY + 22 : max(28, rect.maxY - 22)
        let chipX = min(max(rect.maxX - 72, 92), canvasSize.width - 92)

        return HStack(spacing: 6) {
            Button {
                viewModel.confirmSelection()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                    Text("Annotate")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(StudioTheme.cobalt, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                viewModel.onCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.86))
                    .frame(width: 24, height: 24)
                    .background(StudioTheme.obsidianElevated.opacity(0.92), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(4)
        .background(
            VisualEffectGlass(material: .hudWindow, blendingMode: .withinWindow, cornerRadius: 10)
                .overlay(StudioTheme.obsidianSurface.opacity(0.84))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudioTheme.obsidianStroke, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
        .position(x: chipX, y: chipY)
    }

    private func loupeView(canvasSize: CGSize) -> some View {
        let cursor = viewModel.localCursorPoint
        let loupeW: CGFloat = 132
        let loupeH: CGFloat = 156
        let offset: CGFloat = 22
        let flipLeft = cursor.x + offset + loupeW > canvasSize.width - 12
        let flipUp = cursor.y + offset + loupeH > canvasSize.height - 96
        let posX = flipLeft ? cursor.x - offset - loupeW / 2 : cursor.x + offset + loupeW / 2
        let posY = flipUp ? cursor.y - offset - loupeH / 2 : cursor.y + offset + loupeH / 2

        return MagnifierLoupeView(
            sourceImage: viewModel.frame.image,
            cursorPixel: viewModel.cursorPixelPoint,
            sampledColor: viewModel.sampledColor,
            config: viewModel.magnifierConfig,
            unit: viewModel.selection.unit,
            selectionSizeLabel: viewModel.activeDimensionLabel
        )
        .position(
            x: min(max(posX, loupeW / 2 + 8), canvasSize.width - loupeW / 2 - 8),
            y: min(max(posY, loupeH / 2 + 8), canvasSize.height - loupeH / 2 - 8)
        )
    }

    private var bottomControlPill: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                TextField("800x600", text: $viewModel.customSizeInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 78)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                viewModel.customSizeInvalid ? StudioTheme.crimson : Color.white.opacity(0.18),
                                lineWidth: 1
                            )
                    )
                    .onSubmit {
                        viewModel.applyCustomSize()
                    }
                    .onChange(of: viewModel.customSizeInput) { _, _ in
                        if viewModel.customSizeInvalid {
                            viewModel.customSizeInvalid = false
                        }
                    }

                Button {
                    viewModel.applyCustomSize()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Apply Custom Size")
            }

            pillDivider

            HStack(spacing: 3) {
                ForEach(aspectOptions, id: \.0) { label, constraint in
                    let isSelected = viewModel.selection.aspectRatio == constraint
                    Button {
                        viewModel.setAspectRatio(constraint)
                    } label: {
                        Text(label)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.76))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? StudioTheme.cobalt : Color.white.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            pillDivider

            Button {
                viewModel.toggleUnit()
            } label: {
                Text(viewModel.selection.unit.shortLabel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 34)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Toggle Physical Pixels / Logical Points (U)")

            Button {
                viewModel.toggleSuperSnip()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 11))
                    Text("Super")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(viewModel.selection.isSuperSnipActive ? .black : .white.opacity(0.84))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(viewModel.selection.isSuperSnipActive ? StudioTheme.amber : Color.white.opacity(0.08))
                )
            }
            .buttonStyle(.plain)
            .help("Toggle Super-Snip Precision Target Detection (S)")

            Button {
                viewModel.toggleMagnifier()
            } label: {
                Image(systemName: viewModel.magnifierConfig.isHidden ? "eye.slash" : "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(viewModel.magnifierConfig.isHidden ? .white.opacity(0.55) : .white)
                    .frame(width: 24, height: 22)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Hide / Show Magnifier Loupe (M)")

            pillDivider

            Button {
                viewModel.openWhiteboard()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "rectangle.and.pencil.and.ellipsis")
                        .font(.system(size: 11))
                    Text("Whiteboard")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Open Blank Studio Whiteboard")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            VisualEffectGlass(material: .hudWindow, blendingMode: .withinWindow, cornerRadius: StudioTheme.hudCornerRadius)
                .overlay(StudioTheme.obsidianElevated.opacity(0.84))
                .clipShape(RoundedRectangle(cornerRadius: StudioTheme.hudCornerRadius, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: StudioTheme.hudCornerRadius, style: .continuous)
                .strokeBorder(StudioTheme.obsidianStroke, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
    }

    private var pillDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 18)
    }
}
