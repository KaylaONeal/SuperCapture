import AppKit
import CoreGraphics
import SuperCaptureCore
import SwiftUI

public enum CaptureOverlayCompletionAction: Equatable, Sendable {
    case annotate(initialTool: AnnotationToolKind? = nil)
    case pin
    case copy
    case copyAsFile
    case save
    case ocr
    case qr
}

internal extension CaptureOverlayCompletionAction {
    var confirmTitle: String {
        switch self {
        case .annotate: "Annotate"
        case .pin: "Pin"
        case .copy, .copyAsFile: "Copy"
        case .save: "Save"
        case .ocr: "OCR"
        case .qr: "QR"
        }
    }
}

@MainActor
public final class CaptureOverlayController {
    private let renderer: CanvasRenderer
    private let visionAnalyzer: VisionAnalyzer
    private var overlayWindow: FullScreenCaptureOverlayWindow?
    private var overlayViewModel: CaptureOverlayViewModel?
    private var keyMonitor: Any?
    private var studioWindow: NSWindow?
    private var studioWindowDelegate: StudioWindowCloseDelegate?

    public init(renderer: CanvasRenderer, visionAnalyzer: VisionAnalyzer = VisionAnalyzer()) {
        self.renderer = renderer
        self.visionAnalyzer = visionAnalyzer
    }

    public func beginInteractiveCapture(
        frame: CapturedFrame,
        windows: [DetectedElementBounds],
        preferences: AppPreferences,
        channel: DistributionChannel,
        hierarchyLookup: @escaping @MainActor (DisplayPoint) -> [DetectedElementBounds],
        initialMode: CaptureMode,
        initialAspectRatio: AspectRatioConstraint,
        defaultCompletionAction: CaptureOverlayCompletionAction = .copy,
        onPaletteChange: @escaping @MainActor (ColorPalette) -> Void = { _ in },
        onCancel: @escaping @MainActor () -> Void,
        onCompleteAction: @escaping @MainActor (CGImage?, AnnotationDocument, CaptureOverlayCompletionAction) -> Void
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
            visionAnalyzer: visionAnalyzer,
            windows: windows,
            preferences: preferences,
            channel: channel,
            hierarchyLookup: hierarchyLookup,
            initialMode: initialMode,
            initialAspectRatio: initialAspectRatio,
            defaultCompletionAction: defaultCompletionAction,
            onPaletteChange: onPaletteChange,
            onCancel: { [weak self] in
                self?.closeOverlay()
                onCancel()
            },
            onCompleteAction: { [weak self] image, document, action in
                self?.closeOverlay()
                onCompleteAction(image, document, action)
            }
        )

        let initialMouse = Self.localPoint(fromScreenMouse: NSEvent.mouseLocation, in: targetScreen)
        viewModel.updateHover(localPoint: initialMouse)

        let hostingView = NSHostingView(rootView: CaptureOverlayCanvasView(viewModel: viewModel))
        hostingView.frame = NSRect(origin: .zero, size: targetScreen.frame.size)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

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
        initialTool: AnnotationToolKind = .arrow,
        collaborationSession: WhiteboardCollaborationSession? = nil,
        palette: Binding<ColorPalette>,
        sendToAppBundleIDs: [String],
        actions: AnnotationActions
    ) {
        closeAnnotationStudio()

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let desiredWidth = max(880, min(visibleFrame.width * 0.92, document.logicalSize.width + 112))
        let desiredHeight = max(580, min(visibleFrame.height * 0.90, document.logicalSize.height + 196))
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
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(red: 0.067, green: 0.078, blue: 0.098, alpha: 1.0)
        window.minSize = NSSize(width: 780, height: 500)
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
            initialTool: initialTool,
            collaborationSession: collaborationSession,
            palette: palette,
            sendToAppBundleIDs: sendToAppBundleIDs,
            actions: actions,
            renderer: renderer,
            visionAnalyzer: visionAnalyzer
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
            if let inputClient = panel.firstResponder as? NSTextInputClient, inputClient.hasMarkedText() {
                return false
            }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if event.keyCode == 53 {
                if viewModel.textDraft != nil {
                    viewModel.cancelTextDraft()
                }
                panel.makeFirstResponder(nil)
                return true
            }
            if viewModel.textDraft != nil,
               (event.keyCode == 36 || event.keyCode == 76),
               flags == .command {
                viewModel.commitTextDraft()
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
    case annotating
    case ignoringOutside
}

@MainActor
private final class CaptureOverlayViewModel: ObservableObject {
    let frame: CapturedFrame
    let renderer: CanvasRenderer
    let visionAnalyzer: VisionAnalyzer
    let windows: [DetectedElementBounds]
    let preferences: AppPreferences
    let channel: DistributionChannel
    let hierarchyLookup: @MainActor (DisplayPoint) -> [DetectedElementBounds]
    let defaultCompletionAction: CaptureOverlayCompletionAction
    let onPaletteChange: @MainActor (ColorPalette) -> Void
    let onCancel: @MainActor () -> Void
    let onCompleteAction: @MainActor (CGImage?, AnnotationDocument, CaptureOverlayCompletionAction) -> Void

    @Published var sessionState: CaptureSessionState
    @Published var magnifierConfig: MagnifierConfig
    @Published var sampledColor: ManagedColor = .studioObsidian
    @Published var customSizeInput: String = ""
    @Published var customSizeInvalid: Bool = false
    @Published var interactionMode: OverlayInteractionMode = .selecting
    @Published var dragMode: OverlayDragMode = .none
    @Published var palette: ColorPalette
    @Published var inlineStyleState = InlineAnnotationStyleState()
    @Published var inlineGestureState: InlineAnnotationGestureState = .idle
    @Published var selectedNodeIDs: Set<UUID> = []
    @Published var textDraft: InlineTextDraftState?
    @Published var renderedInlineImage: CGImage?
    @Published private(set) var inlineEditor: DocumentEditor?
    @Published var isShiftPressedDuringDrag: Bool = false
    @Published var isAutoRedacting: Bool = false
    @Published var autoRedactStatus: String?

    private var croppedBaseImage: CGImage?
    private var lastHierarchyPoint: DisplayPoint?
    private var lastTabCyclePoint: DisplayPoint?
    private var preDragSelectionSnapshot: SelectionState?
    private var lastTapTime: Date = .distantPast
    private var lastTapPoint: DisplayPoint = .zero
    private var lastMoveRenderDelta: DisplayPoint = .zero

    init(
        frame: CapturedFrame,
        renderer: CanvasRenderer,
        visionAnalyzer: VisionAnalyzer,
        windows: [DetectedElementBounds],
        preferences: AppPreferences,
        channel: DistributionChannel,
        hierarchyLookup: @escaping @MainActor (DisplayPoint) -> [DetectedElementBounds],
        initialMode: CaptureMode,
        initialAspectRatio: AspectRatioConstraint,
        defaultCompletionAction: CaptureOverlayCompletionAction,
        onPaletteChange: @escaping @MainActor (ColorPalette) -> Void,
        onCancel: @escaping @MainActor () -> Void,
        onCompleteAction: @escaping @MainActor (CGImage?, AnnotationDocument, CaptureOverlayCompletionAction) -> Void
    ) {
        self.frame = frame
        self.renderer = renderer
        self.visionAnalyzer = visionAnalyzer
        self.windows = windows
        self.preferences = preferences
        self.channel = channel
        self.hierarchyLookup = hierarchyLookup
        self.defaultCompletionAction = defaultCompletionAction
        self.onPaletteChange = onPaletteChange
        self.onCancel = onCancel
        self.onCompleteAction = onCompleteAction
        self.magnifierConfig = preferences.magnifier
        self.palette = preferences.palette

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

    var hasLockedManualSelection: Bool {
        interactionMode != .selecting
    }

    var activeAnnotationTool: AnnotationToolKind? {
        if case let .annotating(tool) = interactionMode {
            return tool
        }
        return nil
    }

    var hasInlineEdits: Bool {
        !(inlineEditor?.document.nodes.isEmpty ?? true)
    }

    var inlineEditCount: Int {
        inlineEditor?.document.nodes.count ?? 0
    }

    var canInlineUndo: Bool {
        inlineEditor?.canUndo ?? false
    }

    var canInlineRedo: Bool {
        inlineEditor?.canRedo ?? false
    }

    var nextCounterNumber: Int {
        inlineEditor?.nextCounterNumber() ?? 1
    }

    var singleSelectedNode: AnnotationNode? {
        guard selectedNodeIDs.count == 1,
              let id = selectedNodeIDs.first else {
            return nil
        }
        return inlineEditor?.document.nodes.first(where: { $0.id == id })
    }

    var isSelectionGeometryDragging: Bool {
        switch dragMode {
        case .creating, .moving, .resizing:
            true
        case .none, .annotating, .ignoringOutside:
            false
        }
    }

    var canShowQuickActionBar: Bool {
        hasLockedManualSelection && !selection.rect.isEmpty && !isSelectionGeometryDragging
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
        if let autoRedactStatus {
            return autoRedactStatus
        }
        if let activeTool = activeAnnotationTool,
           let descriptor = InlineAnnotationToolDescriptor.allTools.first(where: { $0.tool == activeTool }) {
            let count = inlineEditCount
            if count > 0 {
                return "\(descriptor.label) · \(count) \(count == 1 ? "edit" : "edits")"
            }
            return descriptor.label
        }
        if inlineEditCount > 0 {
            let count = inlineEditCount
            return "\(count) \(count == 1 ? "edit" : "edits")"
        }
        guard let target = selection.activeTarget else { return nil }
        let label = target.title.isEmpty ? target.kind.rawValue.capitalized : target.title
        if selection.targetChain.count > 1 && DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel) {
            return "\(label)  \(selection.targetChainIndex + 1)/\(selection.targetChain.count)  Tab"
        }
        return label
    }

    func updatePalette(_ updated: ColorPalette) {
        guard updated != palette else { return }
        palette = updated
        onPaletteChange(updated)
    }

    func toggleAnnotationTool(_ tool: AnnotationToolKind) {
        commitTextDraft()
        if activeAnnotationTool == tool {
            interactionMode = .adjustingSelection
            inlineGestureState = .idle
            selectedNodeIDs.removeAll()
            return
        }
        selectAnnotationTool(tool)
    }

    func selectAnnotationTool(_ tool: AnnotationToolKind) {
        guard hasLockedManualSelection, !selection.rect.isEmpty else { return }
        commitTextDraft()
        ensureInlineEditorReady()
        interactionMode = .annotating(tool)
        inlineGestureState = .idle
        if tool != .select {
            selectedNodeIDs.removeAll()
        }
    }

    func performInlineUndo() {
        commitTextDraft()
        guard var editor = inlineEditor, editor.undo() else { return }
        inlineEditor = editor
        selectedNodeIDs.removeAll()
        inlineGestureState = .idle
        rerenderInlineImage()
    }

    func performInlineRedo() {
        commitTextDraft()
        guard var editor = inlineEditor, editor.redo() else { return }
        inlineEditor = editor
        selectedNodeIDs.removeAll()
        inlineGestureState = .idle
        rerenderInlineImage()
    }

    func deleteSelectedNodes() {
        guard !selectedNodeIDs.isEmpty, var editor = inlineEditor else { return }
        let ids = selectedNodeIDs
        selectedNodeIDs.removeAll()
        inlineGestureState = .idle
        if editor.removeNodes(ids: ids) > 0 {
            inlineEditor = editor
            rerenderInlineImage()
        }
    }

    func applyColorToSelectedNodes(_ color: ManagedColor) {
        guard !selectedNodeIDs.isEmpty, var editor = inlineEditor else { return }
        if editor.recolorNodes(ids: selectedNodeIDs, color: color) {
            inlineEditor = editor
            rerenderInlineImage()
        }
    }

    func runSmartAutoRedact() {
        guard !isAutoRedacting, hasLockedManualSelection, !selection.rect.isEmpty else { return }
        commitTextDraft()
        ensureInlineEditorReady()
        guard let base = croppedBaseImage else { return }
        let logicalSize = inlineEditor?.document.logicalSize ?? selection.rect.size
        isAutoRedacting = true
        autoRedactStatus = "Scanning for PII & keys…"
        let analyzer = visionAnalyzer
        Task { [weak self] in
            let regions = (try? await analyzer.detectSensitiveRegions(in: base)) ?? []
            guard let self else { return }
            self.isAutoRedacting = false
            guard var editor = self.inlineEditor else { return }
            guard !regions.isEmpty else {
                self.autoRedactStatus = "No sensitive text found"
                return
            }
            let nodes = SmartRedactor.makeRedactionNodes(from: regions, canvasLogicalSize: logicalSize, style: .mosaic, mosaicBlockSize: 12)
            for node in nodes {
                _ = editor.addNode(node)
            }
            self.inlineEditor = editor
            self.autoRedactStatus = "Redacted \(nodes.count) \(nodes.count == 1 ? "item" : "items")"
            self.rerenderInlineImage()
        }
    }

    func openInlineTextEditor(at docPoint: DisplayPoint) {
        textDraft = InlineTextDraftState(
            editingNodeID: nil,
            origin: docPoint,
            content: "",
            fontSize: inlineStyleState.textFontSize,
            isBold: inlineStyleState.textIsBold,
            useBackgroundFill: inlineStyleState.textUseBackground,
            backgroundColor: inlineStyleState.textBackgroundColor
        )
    }

    func openInlineTextEditor(for node: AnnotationNode) {
        guard case let .text(origin, content, style, _) = node.geometry else { return }
        var updatedPalette = palette
        updatedPalette.setColor(style.textColor, for: .text)
        updatePalette(updatedPalette)
        inlineStyleState.textFontSize = style.fontSize
        inlineStyleState.textIsBold = style.isBold
        inlineStyleState.textUseBackground = style.fillBackground != nil
        if let fill = style.fillBackground {
            inlineStyleState.textBackgroundColor = fill
        }
        textDraft = InlineTextDraftState(
            editingNodeID: node.id,
            origin: origin,
            content: content,
            fontSize: style.fontSize,
            isBold: style.isBold,
            useBackgroundFill: style.fillBackground != nil,
            backgroundColor: style.fillBackground ?? inlineStyleState.textBackgroundColor
        )
    }

    func syncTextDraftFromStyleState() {
        guard var draft = textDraft else { return }
        draft.fontSize = inlineStyleState.textFontSize
        draft.isBold = inlineStyleState.textIsBold
        draft.useBackgroundFill = inlineStyleState.textUseBackground
        draft.backgroundColor = inlineStyleState.textBackgroundColor
        textDraft = draft
    }

    func syncStyleStateFromTextDraft(fontSize: Double, isBold: Bool, useFill: Bool, background: ManagedColor) {
        inlineStyleState.textFontSize = fontSize
        inlineStyleState.textIsBold = isBold
        inlineStyleState.textUseBackground = useFill
        inlineStyleState.textBackgroundColor = background
    }

    func cancelTextDraft() {
        textDraft = nil
    }

    func commitTextDraft() {
        guard let draft = textDraft else { return }
        textDraft = nil
        let trimmed = draft.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        ensureInlineEditorReady()
        guard var editor = inlineEditor else { return }

        let style = TextStyleSpec(
            fontSize: draft.fontSize,
            isBold: draft.isBold,
            textColor: palette.color(for: .text),
            fillBackground: draft.useBackgroundFill ? draft.backgroundColor : nil
        )
        let measured = InlineAnnotationToolDescriptor.measureTextSize(content: draft.content, style: style)
        let geometry = AnnotationGeometry.text(
            origin: draft.origin,
            content: draft.content,
            style: style,
            measuredSize: measured
        )

        if let editingID = draft.editingNodeID,
           var existing = editor.document.nodes.first(where: { $0.id == editingID }) {
            existing.geometry = geometry
            _ = editor.updateNode(existing)
        } else {
            _ = editor.addNode(AnnotationNode(geometry: geometry))
        }
        inlineEditor = editor
        rerenderInlineImage()
    }

    func localToDocumentPoint(_ localPoint: DisplayPoint) -> DisplayPoint {
        let rect = localSelectionRect
        return DisplayPoint(x: localPoint.x - rect.minX, y: localPoint.y - rect.minY)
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
        isShiftPressedDuringDrag = NSEvent.modifierFlags.contains(.shift)

        if dragMode == .none {
            if hasLockedManualSelection, let handle = hitTestResizeHandle(localPoint: startLocal) {
                commitTextDraft()
                dragMode = .resizing(handle: handle, initialRect: selection.rect)
            } else if let tool = activeAnnotationTool {
                if localSelectionRect.contains(startLocal.cgPoint) {
                    if textDraft != nil {
                        commitTextDraft()
                    }
                    dragMode = .annotating
                    beginInlineAnnotationDrag(tool: tool, startLocal: startLocal, currentLocal: currentLocal)
                } else {
                    commitTextDraft()
                    dragMode = .ignoringOutside
                }
            } else if hasLockedManualSelection && selection.rect.contains(startGlobal) {
                dragMode = .moving(startPoint: startGlobal, initialRect: selection.rect)
            } else if hasLockedManualSelection && hasInlineEdits {
                dragMode = .ignoringOutside
            } else {
                preDragSelectionSnapshot = selection
                resetInlineEditingState()
                interactionMode = .selecting
                dragMode = .creating(anchor: startGlobal)
                _ = try? CaptureSessionReducer.reduce(&sessionState, action: .beginDrag(startGlobal))
            }
        }

        switch dragMode {
        case .creating:
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .updateDrag(currentGlobal))

        case let .moving(origin, initialRect):
            let previousRect = selection.rect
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
            if moved != previousRect {
                if var editor = inlineEditor {
                    InlineCaptureRebase.rebase(&editor, from: previousRect, to: moved)
                    inlineEditor = editor
                    refreshCroppedBaseAndInlineRender()
                } else {
                    croppedBaseImage = nil
                }
            }

        case let .resizing(handle, initialRect):
            let previousRect = selection.rect
            let resized = computeResizedRect(handle: handle, initialRect: initialRect, current: currentGlobal)
            guard !resized.isEmpty else { return }
            mutateSelection { sel in
                sel.rect = resized
                sel.cursorPoint = currentGlobal
                sel.activeTarget = nil
            }
            if resized != previousRect {
                if var editor = inlineEditor {
                    InlineCaptureRebase.rebase(&editor, from: previousRect, to: resized)
                    inlineEditor = editor
                    refreshCroppedBaseAndInlineRender()
                } else {
                    croppedBaseImage = nil
                }
            }

        case .annotating:
            updateInlineAnnotationDrag(currentLocal: currentLocal)

        case .ignoringOutside, .none:
            break
        }

        if activeAnnotationTool == nil {
            refreshSampledColor(at: currentGlobal)
        }
    }

    func handleDragEnded(startLocal: DisplayPoint, currentLocal: DisplayPoint) {
        let travel = hypot(currentLocal.x - startLocal.x, currentLocal.y - startLocal.y)
        let currentGlobal = localToGlobal(currentLocal)
        let now = Date()
        let isDoubleClick = travel < 4
            && now.timeIntervalSince(lastTapTime) < 0.34
            && hypot(currentLocal.x - lastTapPoint.x, currentLocal.y - lastTapPoint.y) < 10
        if travel < 4 {
            lastTapTime = now
            lastTapPoint = currentLocal
        } else {
            lastTapTime = .distantPast
        }

        let finishedMode = dragMode
        let savedSnapshot = preDragSelectionSnapshot
        dragMode = .none
        preDragSelectionSnapshot = nil
        isShiftPressedDuringDrag = NSEvent.modifierFlags.contains(.shift)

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
                        interactionMode = .adjustingSelection
                    }
                }
            } else if !selection.rect.isEmpty {
                interactionMode = .adjustingSelection
            }

        case .moving:
            if travel < 4 && isDoubleClick {
                confirmSelection()
            }

        case .resizing:
            if !selection.rect.isEmpty && interactionMode == .selecting {
                interactionMode = .adjustingSelection
            }

        case .annotating:
            endInlineAnnotationDrag(currentLocal: currentLocal, travel: travel, isDoubleClick: isDoubleClick)

        case .ignoringOutside:
            break

        case .none:
            if isDoubleClick && !selection.rect.isEmpty && activeAnnotationTool == nil {
                confirmSelection()
            }
        }
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let shift = flags.contains(.shift)
        let step = shift ? 10 : 1

        switch event.keyCode {
        case 53:
            if textDraft != nil {
                cancelTextDraft()
                return true
            }
            if !selectedNodeIDs.isEmpty {
                selectedNodeIDs.removeAll()
                return true
            }
            if activeAnnotationTool != nil {
                interactionMode = .adjustingSelection
                inlineGestureState = .idle
                return true
            }
            onCancel()
            return true
        case 36, 76:
            if flags == .command, textDraft != nil {
                commitTextDraft()
                return true
            }
            if !flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option) {
                confirmSelection()
                return true
            }
            return false
        case 49:
            if activeAnnotationTool == nil && textDraft == nil && flags.isEmpty {
                confirmSelection()
                return true
            }
            return false
        case 51, 117:
            if textDraft == nil && !selectedNodeIDs.isEmpty {
                deleteSelectedNodes()
                return true
            }
            return false
        case 48:
            if !hasLockedManualSelection {
                cycleHierarchy(reverse: shift)
                return true
            }
            return false
        case 123:
            handleArrowNudge(dx: -step, dy: 0)
            return true
        case 124:
            handleArrowNudge(dx: step, dy: 0)
            return true
        case 125:
            handleArrowNudge(dx: 0, dy: step)
            return true
        case 126:
            handleArrowNudge(dx: 0, dy: -step)
            return true
        default:
            break
        }

        if flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option) {
            guard let key = event.charactersIgnoringModifiers?.lowercased() else {
                return false
            }
            if key == "z" {
                if shift {
                    performInlineRedo()
                } else {
                    performInlineUndo()
                }
                return true
            }
            guard hasLockedManualSelection && !selection.rect.isEmpty else {
                return false
            }
            switch key {
            case "e" where !shift:
                confirmSelection(action: .annotate(initialTool: nil))
                return true
            case "p" where !shift:
                confirmSelection(action: .pin)
                return true
            case "c":
                confirmSelection(action: shift ? .copyAsFile : .copy)
                return true
            case "s" where !shift:
                confirmSelection(action: .save)
                return true
            case "o" where !shift:
                confirmSelection(action: .ocr)
                return true
            default:
                return false
            }
        }

        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
            return false
        }

        guard let key = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }

        if hasLockedManualSelection {
            if let tool = InlineAnnotationToolDescriptor.tool(forKey: key) {
                selectAnnotationTool(tool)
                return true
            }
            if activeAnnotationTool == nil {
                switch key {
                case "u":
                    toggleUnit()
                    return true
                case "s" where !hasInlineEdits:
                    toggleSuperSnip()
                    return true
                default:
                    return false
                }
            }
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

    private func handleArrowNudge(dx: Int, dy: Int) {
        if !selectedNodeIDs.isEmpty, var editor = inlineEditor {
            if editor.moveNodes(ids: selectedNodeIDs, dx: Double(dx), dy: Double(dy)) {
                inlineEditor = editor
                rerenderInlineImage()
            }
            return
        }
        guard activeAnnotationTool == nil else { return }
        nudge(dxPixels: dx, dyPixels: dy)
    }

    func nudge(dxPixels: Int, dyPixels: Int) {
        if hasLockedManualSelection && !selection.rect.isEmpty && dragMode == .none {
            let previousRect = selection.rect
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
            if selection.rect != previousRect {
                if var editor = inlineEditor {
                    InlineCaptureRebase.rebase(&editor, from: previousRect, to: selection.rect)
                    inlineEditor = editor
                    refreshCroppedBaseAndInlineRender()
                } else {
                    croppedBaseImage = nil
                }
            }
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
            interactionMode = .selecting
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
            resetInlineEditingState()
            interactionMode = .selecting
            refreshHierarchyTargetsIfNeeded(at: selection.cursorPoint, force: true)
            _ = try? CaptureSessionReducer.reduce(&sessionState, action: .hover(selection.cursorPoint))
        }
    }

    func setAspectRatio(_ ratio: AspectRatioConstraint) {
        let previousRect = selection.rect
        _ = try? CaptureSessionReducer.reduce(&sessionState, action: .setAspectRatio(ratio))
        if selection.rect != previousRect, !selection.rect.isEmpty, var editor = inlineEditor {
            InlineCaptureRebase.rebase(&editor, from: previousRect, to: selection.rect)
            inlineEditor = editor
            refreshCroppedBaseAndInlineRender()
        }
    }

    func applyCustomSize() {
        let trimmed = customSizeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            customSizeInvalid = false
            return
        }
        let previousRect = selection.rect
        do {
            _ = try CaptureSessionReducer.reduce(&sessionState, action: .applyCustomSize(trimmed))
            customSizeInvalid = false
            if interactionMode == .selecting {
                interactionMode = .adjustingSelection
            }
            if selection.rect != previousRect, !selection.rect.isEmpty, var editor = inlineEditor {
                InlineCaptureRebase.rebase(&editor, from: previousRect, to: selection.rect)
                inlineEditor = editor
                refreshCroppedBaseAndInlineRender()
            } else {
                croppedBaseImage = nil
            }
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
        onCompleteAction(nil, document, .annotate(initialTool: nil))
    }

    func confirmSelection(action: CaptureOverlayCompletionAction? = nil) {
        commitTextDraft()
        let rect = selection.rect
        guard !rect.isEmpty, let cropped = cropFrameImage(for: rect) else {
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
            nodes: inlineEditor?.document.nodes ?? [],
            presentation: presentation
        )
        _ = try? CaptureSessionReducer.reduce(&sessionState, action: .confirmSelection())
        onCompleteAction(cropped, document, action ?? defaultCompletionAction)
    }

    private func beginInlineAnnotationDrag(tool: AnnotationToolKind, startLocal: DisplayPoint, currentLocal: DisplayPoint) {
        ensureInlineEditorReady()
        let startDoc = localToDocumentPoint(startLocal)
        let currentDoc = localToDocumentPoint(currentLocal)
        lastMoveRenderDelta = .zero

        switch tool {
        case .select:
            let shift = NSEvent.modifierFlags.contains(.shift)
            if let editor = inlineEditor, let hitID = editor.hitTest(point: startDoc, tolerance: 8.0) {
                if shift {
                    if selectedNodeIDs.contains(hitID) {
                        selectedNodeIDs.remove(hitID)
                    } else {
                        selectedNodeIDs.insert(hitID)
                    }
                } else if !selectedNodeIDs.contains(hitID) {
                    selectedNodeIDs = [hitID]
                }
                if !selectedNodeIDs.isEmpty {
                    inlineGestureState = .movingSelection(ids: selectedNodeIDs, originPoint: startDoc, delta: .zero)
                } else {
                    inlineGestureState = .idle
                }
            } else {
                if !shift {
                    selectedNodeIDs.removeAll()
                }
                inlineGestureState = .idle
            }

        case .text, .counter:
            inlineGestureState = .idle

        case .pencil:
            inlineGestureState = .drawingFreehand(points: [startDoc])

        case .marker, .mosaic, .blur, .eraser:
            if inlineStyleState.brushShape(for: tool) == .freehand {
                inlineGestureState = .drawingFreehand(points: [startDoc])
            } else {
                inlineGestureState = .drawingShape(start: startDoc, current: currentDoc)
            }

        case .rectangle, .ellipse, .arrow, .spotlight:
            inlineGestureState = .drawingShape(start: startDoc, current: currentDoc)

        default:
            inlineGestureState = .idle
        }
    }

    private func updateInlineAnnotationDrag(currentLocal: DisplayPoint) {
        let docPoint = localToDocumentPoint(currentLocal)
        switch inlineGestureState {
        case let .movingSelection(ids, originPoint, _):
            let delta = DisplayPoint(x: docPoint.x - originPoint.x, y: docPoint.y - originPoint.y)
            inlineGestureState = .movingSelection(ids: ids, originPoint: originPoint, delta: delta)
            if hypot(delta.x - lastMoveRenderDelta.x, delta.y - lastMoveRenderDelta.y) >= 1.0 {
                lastMoveRenderDelta = delta
                rerenderInlineImage()
            }

        case let .drawingShape(start, _):
            inlineGestureState = .drawingShape(start: start, current: docPoint)

        case var .drawingFreehand(points):
            if let last = points.last, hypot(docPoint.x - last.x, docPoint.y - last.y) >= 1.5 {
                points.append(docPoint)
                inlineGestureState = .drawingFreehand(points: points)
            }

        case .idle:
            break
        }
    }

    private func endInlineAnnotationDrag(currentLocal: DisplayPoint, travel: Double, isDoubleClick: Bool) {
        guard let tool = activeAnnotationTool else {
            inlineGestureState = .idle
            return
        }
        let docPoint = localToDocumentPoint(currentLocal)

        switch tool {
        case .text:
            inlineGestureState = .idle
            openInlineTextEditor(at: docPoint)
            return

        case .counter:
            inlineGestureState = .idle
            ensureInlineEditorReady()
            guard var editor = inlineEditor else { return }
            let fillColor = palette.color(for: .counter)
            let radius = max(12.0, 9.0 + inlineStyleState.activeStrokeWidth * 0.65)
            let node = AnnotationNode(geometry: .counter(
                center: docPoint,
                number: editor.nextCounterNumber(),
                radius: radius,
                fillColor: fillColor,
                textColor: InlineAnnotationToolDescriptor.contrastingTextColor(for: fillColor)
            ))
            _ = editor.addNode(node)
            inlineEditor = editor
            rerenderInlineImage()
            return

        case .select:
            if travel < 4 && isDoubleClick,
               let single = singleSelectedNode,
               case .text = single.geometry {
                inlineGestureState = .idle
                openInlineTextEditor(for: single)
                return
            }

        default:
            break
        }

        let finishedGesture = inlineGestureState
        inlineGestureState = .idle
        lastMoveRenderDelta = .zero

        switch finishedGesture {
        case let .movingSelection(ids, _, delta):
            if abs(delta.x) > 0.25 || abs(delta.y) > 0.25, var editor = inlineEditor {
                _ = editor.moveNodes(ids: ids, dx: delta.x, dy: delta.y)
                inlineEditor = editor
            }
            rerenderInlineImage()

        case let .drawingShape(start, current):
            if let node = inlineStyleState.makeDraftShapeNode(
                tool: tool,
                start: start,
                current: current,
                palette: palette,
                shiftHeld: isShiftPressedDuringDrag
            ), var editor = inlineEditor {
                _ = editor.addNode(node)
                inlineEditor = editor
                rerenderInlineImage()
            }

        case let .drawingFreehand(points):
            if let node = inlineStyleState.makeDraftFreehandNode(
                tool: tool,
                points: points,
                palette: palette
            ), var editor = inlineEditor {
                _ = editor.addNode(node)
                inlineEditor = editor
                rerenderInlineImage()
            }

        case .idle:
            break
        }
    }

    private func cropFrameImage(for rect: PointRect) -> CGImage? {
        let pixelRect = DisplayCoordinateSpace.toPixelRect(
            rect,
            relativeTo: frame.logicalRect.origin,
            scale: frame.scaleFactor
        )
        let imageBounds = CGRect(x: 0, y: 0, width: frame.image.width, height: frame.image.height)
        let clampedCrop = pixelRect.cgRect.intersection(imageBounds).integral
        guard !clampedCrop.isEmpty else { return nil }
        return frame.image.cropping(to: clampedCrop)
    }

    private func ensureInlineEditorReady() {
        let rect = selection.rect
        guard !rect.isEmpty else { return }
        if croppedBaseImage == nil {
            croppedBaseImage = cropFrameImage(for: rect)
        }
        if inlineEditor == nil {
            let logicalSize: DisplaySize
            if let cropped = croppedBaseImage {
                logicalSize = DisplayCoordinateSpace.toDisplaySize(
                    PixelSize(width: cropped.width, height: cropped.height),
                    scale: frame.scaleFactor
                )
            } else {
                logicalSize = rect.size
            }
            let doc = AnnotationDocument(
                logicalSize: logicalSize,
                scaleFactor: frame.scaleFactor,
                colorGamut: frame.colorGamut,
                sourceMetadata: CaptureSourceMetadata(
                    captureKind: selection.activeTarget?.kind ?? .region,
                    sourceRect: rect
                ),
                presentation: CanvasPresentation()
            )
            inlineEditor = DocumentEditor(document: doc)
        }
    }

    private func refreshCroppedBaseAndInlineRender() {
        croppedBaseImage = cropFrameImage(for: selection.rect)
        rerenderInlineImage()
    }

    private func rerenderInlineImage() {
        guard let editor = inlineEditor, !editor.document.nodes.isEmpty else {
            renderedInlineImage = nil
            return
        }
        if croppedBaseImage == nil {
            croppedBaseImage = cropFrameImage(for: selection.rect)
        }
        guard let base = croppedBaseImage else {
            renderedInlineImage = nil
            return
        }
        var doc = editor.document
        if case let .movingSelection(ids, _, delta) = inlineGestureState,
           delta.x != 0 || delta.y != 0 {
            for index in doc.nodes.indices where ids.contains(doc.nodes[index].id) {
                doc.nodes[index].geometry = doc.nodes[index].geometry.translated(dx: delta.x, dy: delta.y)
            }
        }
        renderedInlineImage = try? renderer.render(baseImage: base, document: doc, forExport: false)
    }

    private func resetInlineEditingState() {
        croppedBaseImage = nil
        inlineEditor = nil
        renderedInlineImage = nil
        inlineGestureState = .idle
        selectedNodeIDs.removeAll()
        textDraft = nil
        autoRedactStatus = nil
        lastMoveRenderDelta = .zero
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
        let tolerance: CGFloat = activeAnnotationTool == nil ? 10 : 6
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
    @State private var measuredActionBarSize: CGSize = CaptureSelectionActionBarView.defaultBarSize
    @State private var measuredOptionsBarSize: CGSize = CaptureInlineOptionsBarView.defaultBarSize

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
        let isInlineAnnotating = viewModel.activeAnnotationTool != nil

        ZStack {
            Image(decorative: viewModel.frame.image, scale: CGFloat(viewModel.frame.scaleFactor.rawValue))
                .interpolation(.none)
                .resizable()
                .frame(width: canvasSize.width, height: canvasSize.height)

            if let rendered = viewModel.renderedInlineImage, !selectionRect.isEmpty {
                Image(decorative: rendered, scale: CGFloat(viewModel.frame.scaleFactor.rawValue))
                    .interpolation(.none)
                    .resizable()
                    .frame(width: selectionRect.width, height: selectionRect.height)
                    .clipped()
                    .position(x: selectionRect.midX, y: selectionRect.midY)
                    .allowsHitTesting(false)
            }

            if isInlineAnnotating, !selectionRect.isEmpty {
                InlineAnnotationLiveOverlayCanvas(
                    document: viewModel.inlineEditor?.document,
                    activeTool: viewModel.activeAnnotationTool,
                    gestureState: viewModel.inlineGestureState,
                    selectedNodeIDs: viewModel.selectedNodeIDs,
                    styleState: viewModel.inlineStyleState,
                    palette: viewModel.palette,
                    shiftHeld: viewModel.isShiftPressedDuringDrag
                )
                .frame(width: selectionRect.width, height: selectionRect.height)
                .clipped()
                .position(x: selectionRect.midX, y: selectionRect.midY)
                .allowsHitTesting(false)
            }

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

            let toolbarLayout = CaptureInlineToolbarLayout.compute(
                selectionRect: PointRect(selectionRect),
                primaryBarSize: DisplaySize(measuredActionBarSize),
                optionsBarSize: isInlineAnnotating ? DisplaySize(measuredOptionsBarSize) : nil,
                canvasSize: DisplaySize(canvasSize),
                stackSpacing: 6,
                reservedBottomHeight: isInlineAnnotating ? 16 : 88
            )

            if let draft = viewModel.textDraft, !selectionRect.isEmpty {
                inlineTextEditor(draft: draft, selectionRect: selectionRect, canvasSize: canvasSize)
            }

            if !selectionRect.isEmpty {
                selectionHeaderBadge(
                    for: selectionRect,
                    canvasSize: canvasSize,
                    accent: accentColor,
                    avoidTopEdge: viewModel.canShowQuickActionBar && toolbarLayout.placement == .aboveSelection
                )
                .allowsHitTesting(false)
            }

            if viewModel.canShowQuickActionBar {
                selectionToolbarStack(layout: toolbarLayout)
            }

            if !viewModel.magnifierConfig.isHidden && !isInlineAnnotating {
                loupeView(canvasSize: canvasSize)
                    .allowsHitTesting(false)
            }

            if !isInlineAnnotating {
                VStack {
                    Spacer()
                    bottomControlPill
                        .padding(.bottom, 28)
                }
                .frame(width: canvasSize.width, height: canvasSize.height)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .environment(\.colorScheme, .dark)
    }

    private func inlineTextEditor(
        draft: InlineTextDraftState,
        selectionRect: CGRect,
        canvasSize: CGSize
    ) -> some View {
        let cardWidth: CGFloat = 268
        let cardHeight: CGFloat = draft.useBackgroundFill ? 174 : 150
        let anchorX = selectionRect.minX + CGFloat(draft.origin.x)
        let anchorY = selectionRect.minY + CGFloat(draft.origin.y)
        let posX = min(
            max(anchorX + cardWidth / 2, cardWidth / 2 + 12),
            max(cardWidth / 2 + 12, canvasSize.width - cardWidth / 2 - 12)
        )
        let posY = min(
            max(anchorY + cardHeight / 2 + 10, cardHeight / 2 + 12),
            max(cardHeight / 2 + 12, canvasSize.height - cardHeight / 2 - 12)
        )

        return InlineCaptureTextEditorView(
            draft: Binding(
                get: { viewModel.textDraft ?? draft },
                set: { viewModel.textDraft = $0 }
            ),
            onStyleChanged: { fontSize, isBold, useFill, background in
                viewModel.syncStyleStateFromTextDraft(
                    fontSize: fontSize,
                    isBold: isBold,
                    useFill: useFill,
                    background: background
                )
            },
            onCancel: {
                viewModel.cancelTextDraft()
            },
            onCommit: {
                viewModel.commitTextDraft()
            }
        )
        .position(x: posX, y: posY)
    }

    private func selectionHeaderBadge(
        for rect: CGRect,
        canvasSize: CGSize,
        accent: Color,
        avoidTopEdge: Bool
    ) -> some View {
        let badgeY = (!avoidTopEdge && rect.minY > 34)
            ? rect.minY - 18
            : min(rect.minY + 18, canvasSize.height - 20)
        let badgeX = min(max(rect.minX + 108, 114), max(114, canvasSize.width - 140))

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
                    .foregroundStyle(
                        (accent == StudioTheme.amber || viewModel.activeAnnotationTool != nil)
                            ? StudioTheme.amber
                            : Color.white.opacity(0.78)
                    )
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

    private func selectionToolbarStack(layout: CaptureInlineToolbarLayoutResult) -> some View {
        let paletteBinding = Binding<ColorPalette>(
            get: { viewModel.palette },
            set: { viewModel.updatePalette($0) }
        )

        return StudioGlassGroup(spacing: 6) {
            ZStack {
                CaptureSelectionActionBarView(
                    activeTool: viewModel.activeAnnotationTool,
                    canUndo: viewModel.canInlineUndo,
                    canRedo: viewModel.canInlineRedo,
                    isAutoRedacting: viewModel.isAutoRedacting,
                    defaultAction: viewModel.defaultCompletionAction,
                    onToggleTool: { tool in
                        viewModel.toggleAnnotationTool(tool)
                    },
                    onAutoRedact: {
                        viewModel.runSmartAutoRedact()
                    },
                    onUndo: {
                        viewModel.performInlineUndo()
                    },
                    onRedo: {
                        viewModel.performInlineRedo()
                    },
                    onSelectAction: { action in
                        viewModel.confirmSelection(action: action)
                    },
                    onCancel: {
                        viewModel.onCancel()
                    }
                )
                .onPreferenceChange(CaptureActionBarSizePreferenceKey.self) { newSize in
                    if abs(newSize.width - measuredActionBarSize.width) > 0.5
                        || abs(newSize.height - measuredActionBarSize.height) > 0.5 {
                        measuredActionBarSize = newSize
                    }
                }
                .position(x: layout.primaryCenter.x, y: layout.primaryCenter.y)

                if let activeTool = viewModel.activeAnnotationTool,
                   let optionsCenter = layout.optionsCenter {
                    CaptureInlineOptionsBarView(
                        activeTool: activeTool,
                        styleState: $viewModel.inlineStyleState,
                        palette: paletteBinding,
                        selectedNodeIDs: viewModel.selectedNodeIDs,
                        singleSelectedNode: viewModel.singleSelectedNode,
                        totalEditCount: viewModel.inlineEditCount,
                        nextCounterNumber: viewModel.nextCounterNumber,
                        onRecolorSelection: { color in
                            viewModel.applyColorToSelectedNodes(color)
                        },
                        onEditSelectedText: { node in
                            viewModel.openInlineTextEditor(for: node)
                        },
                        onDeleteSelection: {
                            viewModel.deleteSelectedNodes()
                        },
                        onSyncTextDraftStyle: {
                            viewModel.syncTextDraftFromStyleState()
                        }
                    )
                    .onPreferenceChange(CaptureInlineOptionsBarSizePreferenceKey.self) { newSize in
                        if abs(newSize.width - measuredOptionsBarSize.width) > 0.5
                            || abs(newSize.height - measuredOptionsBarSize.height) > 0.5 {
                            measuredOptionsBarSize = newSize
                        }
                    }
                    .position(x: optionsCenter.x, y: optionsCenter.y)
                }
            }
        }
    }

    private func loupeView(canvasSize: CGSize) -> some View {
        let cursor = viewModel.localCursorPoint
        let loupeW: CGFloat = 148
        let loupeH: CGFloat = 176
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
        StudioGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    TextField("800x600", text: $viewModel.customSizeInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(width: 78)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    viewModel.customSizeInvalid ? StudioTheme.crimson : Color.white.opacity(0.18),
                                    lineWidth: 0.75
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
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Apply Custom Size (Return)")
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
                        .help("Aspect Ratio: \(label)")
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
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Toggle Physical Pixels / Logical Points (U)")

                Button {
                    viewModel.toggleSuperSnip()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "scope")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Super")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(viewModel.selection.isSuperSnipActive ? StudioTheme.obsidianSurface : .white.opacity(0.86))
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
                        .frame(width: 26, height: 24)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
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
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Open Blank Studio Whiteboard")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .studioFloatingChrome(cornerRadius: StudioTheme.hudCornerRadius, darkroomBacked: true)
            .shadow(color: .black.opacity(0.46), radius: 18, y: 8)
        }
    }

    private var pillDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 18)
    }
}

#if DEBUG
public struct CaptureOverlayBarAuditPreview: View {
    private let defaultAction: CaptureOverlayCompletionAction
    @State private var measuredActionBarSize: CGSize = CaptureSelectionActionBarView.defaultBarSize

    public init(defaultAction: CaptureOverlayCompletionAction = .copy) {
        self.defaultAction = defaultAction
    }

    public var body: some View {
        GeometryReader { proxy in
            let canvasSize = proxy.size
            let selectionWidth = min(max(canvasSize.width * 0.65, 580), max(580, canvasSize.width - 120))
            let selectionHeight = min(max(canvasSize.height * 0.50, 260), max(260, canvasSize.height - 210))
            let selectionRect = CGRect(
                x: ((canvasSize.width - selectionWidth) / 2).rounded(),
                y: max(64, ((canvasSize.height - selectionHeight) / 2 - 24).rounded()),
                width: selectionWidth.rounded(),
                height: selectionHeight.rounded()
            )
            let layout = CaptureActionBarLayout.compute(
                selectionRect: PointRect(selectionRect),
                barSize: DisplaySize(measuredActionBarSize),
                canvasSize: DisplaySize(canvasSize)
            )

            ZStack {
                sampleDesktopBackdrop(size: canvasSize)

                Canvas { context, size in
                    let fullRect = CGRect(origin: .zero, size: size)
                    var dimPath = Path()
                    dimPath.addRect(fullRect)
                    dimPath.addRect(selectionRect)
                    context.fill(dimPath, with: .color(Color.black.opacity(0.46)), style: FillStyle(eoFill: true))

                    context.stroke(Path(selectionRect), with: .color(StudioTheme.cobalt), lineWidth: 1.75)
                    context.stroke(
                        Path(selectionRect.insetBy(dx: 1.5, dy: 1.5)),
                        with: .color(Color.white.opacity(0.42)),
                        lineWidth: 0.75
                    )

                    let handlePoints: [CGPoint] = [
                        CGPoint(x: selectionRect.minX, y: selectionRect.minY),
                        CGPoint(x: selectionRect.midX, y: selectionRect.minY),
                        CGPoint(x: selectionRect.maxX, y: selectionRect.minY),
                        CGPoint(x: selectionRect.maxX, y: selectionRect.midY),
                        CGPoint(x: selectionRect.maxX, y: selectionRect.maxY),
                        CGPoint(x: selectionRect.midX, y: selectionRect.maxY),
                        CGPoint(x: selectionRect.minX, y: selectionRect.maxY),
                        CGPoint(x: selectionRect.minX, y: selectionRect.midY)
                    ]
                    for pt in handlePoints {
                        let handleBox = CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)
                        context.fill(Path(handleBox), with: .color(.white))
                        context.stroke(Path(handleBox), with: .color(StudioTheme.cobalt), lineWidth: 1.25)
                    }
                }
                .frame(width: canvasSize.width, height: canvasSize.height)

                HStack(spacing: 8) {
                    Text("\(Int(selectionRect.width * 2)) × \(Int(selectionRect.height * 2)) px")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("Xcode · CaptureOverlayController.swift")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(StudioTheme.obsidianSurface.opacity(0.92), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(StudioTheme.cobalt.opacity(0.6), lineWidth: 1)
                )
                .position(
                    x: min(max(selectionRect.minX + 150, 148), max(148, canvasSize.width - 150)),
                    y: max(22, selectionRect.minY - 18)
                )

                StudioGlassGroup(spacing: 6) {
                    CaptureSelectionActionBarView(
                        activeTool: nil,
                        canUndo: false,
                        canRedo: false,
                        defaultAction: defaultAction,
                        onToggleTool: { _ in },
                        onUndo: {},
                        onRedo: {},
                        onSelectAction: { _ in },
                        onCancel: {}
                    )
                    .onPreferenceChange(CaptureActionBarSizePreferenceKey.self) { newSize in
                        if abs(newSize.width - measuredActionBarSize.width) > 0.5
                            || abs(newSize.height - measuredActionBarSize.height) > 0.5 {
                            measuredActionBarSize = newSize
                        }
                    }
                    .position(x: layout.center.x, y: layout.center.y)
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
        }
        .background(StudioTheme.obsidianSurface)
    }

    private func sampleDesktopBackdrop(size: CGSize) -> some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.11, blue: 0.17),
                    Color(red: 0.05, green: 0.07, blue: 0.11)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Circle().fill(StudioTheme.crimson.opacity(0.85)).frame(width: 10, height: 10)
                    Circle().fill(StudioTheme.amber.opacity(0.85)).frame(width: 10, height: 10)
                    Circle().fill(StudioTheme.emerald.opacity(0.85)).frame(width: 10, height: 10)
                    Spacer()
                    Text("SuperCapture — Optical Reference Workspace")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.62))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.05))

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        RoundedRectangle(cornerRadius: 4).fill(StudioTheme.cobalt.opacity(0.65)).frame(width: 120, height: 10)
                        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.20)).frame(width: 150, height: 8)
                        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.14)).frame(width: 132, height: 8)
                        RoundedRectangle(cornerRadius: 4).fill(StudioTheme.emerald.opacity(0.45)).frame(width: 108, height: 8)
                        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.14)).frame(width: 142, height: 8)
                        Spacer()
                    }
                    .padding(14)
                    .frame(width: 190)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(StudioTheme.cobalt.opacity(0.24))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(StudioTheme.cobalt.opacity(0.55), lineWidth: 1))
                                .frame(height: 82)
                            RoundedRectangle(cornerRadius: 8)
                                .fill(StudioTheme.amber.opacity(0.20))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(StudioTheme.amber.opacity(0.50), lineWidth: 1))
                                .frame(height: 82)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.32)).frame(width: 260, height: 9)
                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.18)).frame(width: 340, height: 8)
                            RoundedRectangle(cornerRadius: 4).fill(StudioTheme.cobalt.opacity(0.45)).frame(width: 290, height: 8)
                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.16)).frame(width: 310, height: 8)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
            .frame(width: max(640, size.width - 110), height: max(360, size.height - 96))
            .background(Color(red: 0.10, green: 0.12, blue: 0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
        }
        .frame(width: size.width, height: size.height)
    }
}
#endif
