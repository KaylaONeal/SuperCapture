import AppKit
import CoreGraphics
import CoreText
import SuperCaptureCore
import SwiftUI

public struct AnnotationActions: Sendable {
    public let onPin: @MainActor (AnnotationDocument, CGImage?) -> Void
    public let onCopy: @MainActor (AnnotationDocument, CGImage?) -> Void
    public let onCopyAsFile: @MainActor (AnnotationDocument, CGImage?) -> Void
    public let onSave: @MainActor (AnnotationDocument, CGImage?) -> Void
    public let onQuickSave: @MainActor (AnnotationDocument, CGImage?) -> Void
    public let onShare: @MainActor (AnnotationDocument, CGImage?, NSView) -> Void
    public let onSendToApp: @MainActor (AnnotationDocument, CGImage?, String) -> Void
    public let onExtractOCR: @MainActor (AnnotationDocument, CGImage?) -> Void
    public let onDecodeQR: @MainActor (AnnotationDocument, CGImage?) -> Void
    public let onRefreshSource: @MainActor (AnnotationDocument) -> Void
    public let onClose: @MainActor () -> Void

    public init(
        onPin: @escaping @MainActor (AnnotationDocument, CGImage?) -> Void,
        onCopy: @escaping @MainActor (AnnotationDocument, CGImage?) -> Void,
        onCopyAsFile: @escaping @MainActor (AnnotationDocument, CGImage?) -> Void,
        onSave: @escaping @MainActor (AnnotationDocument, CGImage?) -> Void,
        onQuickSave: @escaping @MainActor (AnnotationDocument, CGImage?) -> Void,
        onShare: @escaping @MainActor (AnnotationDocument, CGImage?, NSView) -> Void,
        onSendToApp: @escaping @MainActor (AnnotationDocument, CGImage?, String) -> Void,
        onExtractOCR: @escaping @MainActor (AnnotationDocument, CGImage?) -> Void,
        onDecodeQR: @escaping @MainActor (AnnotationDocument, CGImage?) -> Void,
        onRefreshSource: @escaping @MainActor (AnnotationDocument) -> Void,
        onClose: @escaping @MainActor () -> Void
    ) {
        self.onPin = onPin
        self.onCopy = onCopy
        self.onCopyAsFile = onCopyAsFile
        self.onSave = onSave
        self.onQuickSave = onQuickSave
        self.onShare = onShare
        self.onSendToApp = onSendToApp
        self.onExtractOCR = onExtractOCR
        self.onDecodeQR = onDecodeQR
        self.onRefreshSource = onRefreshSource
        self.onClose = onClose
    }
}

private enum CanvasGestureState: Equatable {
    case idle
    case drawingShape(start: DisplayPoint, current: DisplayPoint)
    case drawingFreehand(points: [DisplayPoint])
    case drawingLineStrip(points: [DisplayPoint], previewPoint: DisplayPoint?)
    case movingSelection(ids: Set<UUID>, originPoint: DisplayPoint, delta: DisplayPoint)
    case rotatingSelection(id: UUID, center: DisplayPoint, startAngle: Double, initialRadians: Double, currentRadians: Double)
    case lassoSelecting(points: [DisplayPoint])
}

private struct TextDraftState: Equatable {
    var editingNodeID: UUID?
    var origin: DisplayPoint
    var content: String
    var fontSize: Double
    var isBold: Bool
    var useBackgroundFill: Bool
    var backgroundColor: ManagedColor
    var useOutline: Bool
    var outlineColor: ManagedColor
    var outlineWidth: Double
}

private struct CanvasViewportMetrics {
    let renderedViewSize: CGSize
    let displayScale: CGFloat
    let contentOffsetX: Double
    let contentOffsetY: Double
    let cropOrigin: DisplayPoint

    static func compute(containerSize: CGSize, document: AnnotationDocument, renderedImage: CGImage?, zoomMultiplier: Double = 1.0) -> CanvasViewportMetrics {
        let scale = document.scaleFactor.rawValue
        let shadowPad = document.presentation.shadow.isEnabled ? document.presentation.shadow.padding : 0
        let backdrop = document.presentation.backdrop
        let backdropPad = backdrop.isEnabled ? backdrop.padding : 0
        let chromeTop = (backdrop.isEnabled && backdrop.showWindowChrome) ? 28.0 : 0
        let offsetX = shadowPad + backdropPad
        let offsetY = shadowPad + backdropPad + chromeTop
        let cropOrigin: DisplayPoint
        let contentLogical: DisplaySize
        if let crop = document.presentation.cropRect {
            cropOrigin = DisplayPoint(x: Double(crop.origin.x) / scale, y: Double(crop.origin.y) / scale)
            contentLogical = DisplayCoordinateSpace.toDisplaySize(crop.size, scale: document.scaleFactor)
        } else {
            cropOrigin = .zero
            contentLogical = document.logicalSize
        }

        let totalLogicalWidth: Double
        let totalLogicalHeight: Double
        if let renderedImage {
            totalLogicalWidth = max(1, Double(renderedImage.width) / scale)
            totalLogicalHeight = max(1, Double(renderedImage.height) / scale)
        } else {
            totalLogicalWidth = max(1, contentLogical.width + offsetX * 2)
            totalLogicalHeight = max(1, contentLogical.height + (shadowPad + backdropPad) * 2 + chromeTop)
        }

        let availW = max(120, containerSize.width - 48)
        let availH = max(120, containerSize.height - 48)
        let fitScale = min(1.0, min(availW / totalLogicalWidth, availH / totalLogicalHeight)) * max(0.5, min(zoomMultiplier, 4.0))
        let viewW = CGFloat(totalLogicalWidth * fitScale)
        let viewH = CGFloat(totalLogicalHeight * fitScale)

        return CanvasViewportMetrics(
            renderedViewSize: CGSize(width: viewW, height: viewH),
            displayScale: CGFloat(fitScale),
            contentOffsetX: offsetX,
            contentOffsetY: offsetY,
            cropOrigin: cropOrigin
        )
    }

    func toDocumentPoint(_ viewPoint: CGPoint) -> DisplayPoint {
        let invScale = Double(max(displayScale, 0.0001))
        return DisplayPoint(
            x: Double(viewPoint.x) / invScale - contentOffsetX + cropOrigin.x,
            y: Double(viewPoint.y) / invScale - contentOffsetY + cropOrigin.y
        )
    }

    func toViewPoint(_ docPoint: DisplayPoint) -> CGPoint {
        CGPoint(
            x: CGFloat(docPoint.x - cropOrigin.x + contentOffsetX) * displayScale,
            y: CGFloat(docPoint.y - cropOrigin.y + contentOffsetY) * displayScale
        )
    }

    func toViewRect(_ docRect: PointRect) -> CGRect {
        let origin = toViewPoint(docRect.origin)
        return CGRect(
            x: origin.x,
            y: origin.y,
            width: CGFloat(docRect.size.width) * displayScale,
            height: CGFloat(docRect.size.height) * displayScale
        )
    }
}

private struct ToolDescriptor: Identifiable {
    let tool: AnnotationToolKind
    let symbol: String
    let label: String
    let key: String

    var id: AnnotationToolKind { tool }
    var helpText: String { "\(label) (\(key))" }

    static let selectionTools: [ToolDescriptor] = [
        ToolDescriptor(tool: .select, symbol: "cursorarrow", label: "Select & Transform", key: "V"),
        ToolDescriptor(tool: .freeSelect, symbol: "lasso", label: "Freehand Lasso Select", key: "L")
    ]

    static let vectorTools: [ToolDescriptor] = [
        ToolDescriptor(tool: .rectangle, symbol: "rectangle", label: "Rectangle", key: "R"),
        ToolDescriptor(tool: .roundedRectangle, symbol: "app", label: "Rounded Rectangle", key: "U"),
        ToolDescriptor(tool: .ellipse, symbol: "circle", label: "Ellipse", key: "O"),
        ToolDescriptor(tool: .line, symbol: "line.diagonal", label: "Line", key: "I"),
        ToolDescriptor(tool: .lineStrip, symbol: "point.topleft.down.to.point.bottomright.curvepath", label: "Polyline Strip", key: "P"),
        ToolDescriptor(tool: .arrow, symbol: "arrow.up.right", label: "Arrow", key: "A"),
        ToolDescriptor(tool: .pencil, symbol: "pencil.tip", label: "Pencil", key: "D")
    ]

    static let studioTools: [ToolDescriptor] = [
        ToolDescriptor(tool: .marker, symbol: "highlighter", label: "Highlighter Marker", key: "H"),
        ToolDescriptor(tool: .mosaic, symbol: "checkerboard.rectangle", label: "Mosaic Redact", key: "M"),
        ToolDescriptor(tool: .blur, symbol: "aqi.medium", label: "Gaussian Blur", key: "B"),
        ToolDescriptor(tool: .spotlight, symbol: "flashlight.on.fill", label: "Spotlight Focus", key: "F"),
        ToolDescriptor(tool: .text, symbol: "textformat", label: "Text", key: "T"),
        ToolDescriptor(tool: .counter, symbol: "1.circle", label: "Step Counter", key: "N"),
        ToolDescriptor(tool: .magnify, symbol: "plus.magnifyingglass", label: "Magnify Loupe", key: "G"),
        ToolDescriptor(tool: .eraser, symbol: "eraser", label: "Eraser", key: "E")
    ]

    static let allTools: [ToolDescriptor] = selectionTools + vectorTools + studioTools
}

@MainActor
private final class WeakNSViewBox {
    weak var view: NSView?
}

private struct ShareAnchorRepresentable: NSViewRepresentable {
    let box: WeakNSViewBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}

public struct AnnotationStudioView: View {
    public let baseImage: CGImage?
    public let initialDocument: AnnotationDocument
    public let collaborationSession: WhiteboardCollaborationSession?
    @Binding public var palette: ColorPalette
    public let sendToAppBundleIDs: [String]
    public let actions: AnnotationActions

    private let renderer: CanvasRenderer
    private let visionAnalyzer: VisionAnalyzer
    private let studioInstanceID = UUID()

    @State private var editor: DocumentEditor
    @State private var renderedImage: CGImage?
    @State private var activeTool: AnnotationToolKind
    @State private var selectedNodeIDs: Set<UUID> = []
    @State private var sizeIndex: Int = 2
    @State private var isDashed: Bool = false
    @State private var arrowHeadStyle: ArrowHeadStyle = .singleFilled
    @State private var brushShape: RegionBrushShape = .freehand
    @State private var shapeCornerRadius: Double = 10
    @State private var shapeFillEnabled: Bool = false
    @State private var magnifyZoom: Double = 2.0
    @State private var textFontSize: Double = 18
    @State private var textIsBold: Bool = true
    @State private var textUseBackground: Bool = false
    @State private var textBackgroundColor: ManagedColor = .studioObsidian
    @State private var textUseOutline: Bool = false
    @State private var textOutlineColor: ManagedColor = .studioAlabaster
    @State private var textOutlineWidth: Double = 2.0
    @State private var gestureState: CanvasGestureState = .idle
    @State private var textDraft: TextDraftState?
    @State private var showExportChrome: Bool = false
    @State private var showHistoryReplay: Bool = false
    @State private var isReplayingHistory: Bool = false
    @State private var replayTask: Task<Void, Never>?
    @State private var shareAnchorBox = WeakNSViewBox()
    @State private var lastTapTime: Date = .distantPast
    @State private var lastTapPoint: DisplayPoint = .zero
    @State private var canvasZoom: Double = 1.0
    @State private var isAutoRedacting: Bool = false
    @State private var autoRedactBadge: String?
    @State private var previewOpacityNodeID: UUID?
    @State private var previewOpacityValue: Double?
    @State private var previewCornerRadius: Double?
    @FocusState private var isTextEditorFocused: Bool

    private static let titlebarTrafficLightInset: CGFloat = 70

    public init(
        baseImage: CGImage?,
        initialDocument: AnnotationDocument,
        initialTool: AnnotationToolKind = .arrow,
        collaborationSession: WhiteboardCollaborationSession? = nil,
        palette: Binding<ColorPalette>,
        sendToAppBundleIDs: [String],
        actions: AnnotationActions
    ) {
        self.baseImage = baseImage
        self.initialDocument = initialDocument
        self.collaborationSession = collaborationSession
        self._palette = palette
        self.sendToAppBundleIDs = sendToAppBundleIDs
        self.actions = actions
        self.renderer = CanvasRenderer()
        self.visionAnalyzer = VisionAnalyzer()
        self._editor = State(initialValue: DocumentEditor(document: initialDocument))
        self._activeTool = State(initialValue: initialTool)
    }

    internal init(
        baseImage: CGImage?,
        initialDocument: AnnotationDocument,
        initialTool: AnnotationToolKind = .arrow,
        collaborationSession: WhiteboardCollaborationSession? = nil,
        palette: Binding<ColorPalette>,
        sendToAppBundleIDs: [String],
        actions: AnnotationActions,
        renderer: CanvasRenderer,
        visionAnalyzer: VisionAnalyzer = VisionAnalyzer()
    ) {
        self.baseImage = baseImage
        self.initialDocument = initialDocument
        self.collaborationSession = collaborationSession
        self._palette = palette
        self.sendToAppBundleIDs = sendToAppBundleIDs
        self.actions = actions
        self.renderer = renderer
        self.visionAnalyzer = visionAnalyzer
        self._editor = State(initialValue: DocumentEditor(document: initialDocument))
        self._activeTool = State(initialValue: initialTool)
    }

    public var body: some View {
        ZStack {
            darkroomBackdrop
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topStudioBar

                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 0.5)

                canvasStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                hudDock
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .padding(.top, 4)
            }
        }
        .onAppear {
            refreshCanvas()
            if let collaborationSession {
                collaborationSession.setRemoteDocumentHandler(ownerID: studioInstanceID) { remoteDoc in
                    editor.applyRemoteDocument(remoteDoc)
                    refreshCanvas()
                }
            }
        }
        .onDisappear {
            stopReplay()
            collaborationSession?.clearRemoteDocumentHandler(ownerID: studioInstanceID)
            collaborationSession?.publishCursorPresence(point: nil, tool: activeTool, isDrawing: false)
        }
        .onChange(of: activeTool) { _, newTool in
            commitPendingLineStripIfNeeded()
            if newTool != .select && newTool != .freeSelect {
                selectedNodeIDs.removeAll()
            }
        }
        .onKeyPress(.escape) {
            if let inputClient = NSApp.keyWindow?.firstResponder as? NSTextInputClient,
               inputClient.hasMarkedText() {
                return .ignored
            }
            if textDraft != nil {
                textDraft = nil
                return .handled
            }
            if case .drawingLineStrip = gestureState {
                gestureState = .idle
                refreshCanvas()
                return .handled
            }
            if !selectedNodeIDs.isEmpty {
                selectedNodeIDs.removeAll()
                return .handled
            }
            actions.onClose()
            return .handled
        }
        .onKeyPress(.return) {
            if textDraft != nil {
                return .ignored
            }
            if case .drawingLineStrip = gestureState {
                commitPendingLineStripIfNeeded()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.delete) {
            guard textDraft == nil, !selectedNodeIDs.isEmpty else { return .ignored }
            deleteSelectedNodes()
            return .handled
        }
        .onKeyPress(characters: .letters) { press in
            guard textDraft == nil,
                  press.modifiers.isEmpty,
                  let matched = ToolDescriptor.allTools.first(where: { $0.key.caseInsensitiveCompare(press.characters) == .orderedSame }) else {
                return .ignored
            }
            activeTool = matched.tool
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "+=-0")) { press in
            guard textDraft == nil, press.modifiers == .command else { return .ignored }
            switch press.characters {
            case "+", "=":
                canvasZoom = min(4.0, (canvasZoom + 0.25).roundedToQuarter())
                return .handled
            case "-":
                canvasZoom = max(0.5, (canvasZoom - 0.25).roundedToQuarter())
                return .handled
            case "0":
                canvasZoom = 1.0
                return .handled
            default:
                return .ignored
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var darkroomBackdrop: some View {
        ZStack {
            StudioTheme.obsidianSurface
            RadialGradient(
                colors: [Color.white.opacity(0.03), Color.clear],
                center: .center,
                startRadius: 40,
                endRadius: 560
            )
        }
    }

    private var topStudioBar: some View {
        HStack(spacing: 10) {
            Spacer()
                .frame(width: Self.titlebarTrafficLightInset)

            HStack(spacing: 8) {
                Text(studioDocumentTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(studioMetadataLabel)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.white.opacity(0.07), in: Capsule())

                if !editor.document.nodes.isEmpty {
                    StudioStatusPill(
                        "\(editor.document.nodes.count) \(editor.document.nodes.count == 1 ? "edit" : "edits")",
                        icon: "pencil.and.outline",
                        tint: StudioTheme.amber
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }

                if let autoRedactBadge {
                    StudioStatusPill(autoRedactBadge, icon: "wand.and.stars", tint: StudioTheme.emerald)
                        .fixedSize(horizontal: true, vertical: false)
                }

                if abs(canvasZoom - 1.0) > 0.01 {
                    Button {
                        canvasZoom = 1.0
                    } label: {
                        Text("\(Int((canvasZoom * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.86))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Reset Canvas Zoom (⌘0)")
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 4) {
                StudioDarkroomIconButton(
                    symbol: "arrow.uturn.backward",
                    help: "Undo (⌘Z)",
                    isDisabled: !editor.canUndo,
                    size: 26
                ) {
                    performUndo()
                }
                .studioKeyboardShortcut("z", modifiers: .command, enabled: textDraft == nil)

                StudioDarkroomIconButton(
                    symbol: "arrow.uturn.forward",
                    help: "Redo (⇧⌘Z)",
                    isDisabled: !editor.canRedo,
                    size: 26
                ) {
                    performRedo()
                }
                .studioKeyboardShortcut("z", modifiers: [.command, .shift], enabled: textDraft == nil)

                StudioDarkroomIconButton(
                    symbol: "wand.and.stars",
                    help: "Smart Auto-Redact PII & Keys",
                    isActive: isAutoRedacting,
                    isDisabled: isAutoRedacting || (baseImage == nil && editor.document.nodes.isEmpty),
                    activeTint: StudioTheme.amber,
                    size: 26
                ) {
                    runSmartAutoRedact()
                }

                StudioDarkroomIconButton(
                    symbol: "clock.arrow.circlepath",
                    help: "History Replay (\(editor.currentStep + 1)/\(editor.historyCount))",
                    isActive: showHistoryReplay,
                    activeTint: StudioTheme.amber,
                    size: 26
                ) {
                    showHistoryReplay.toggle()
                    if !showHistoryReplay {
                        stopReplay()
                    }
                }

                StudioDarkroomIconButton(
                    symbol: "square.on.square",
                    help: "Beautifier & Export Frame (Backdrop, Corner Radius, Shadow, Border)",
                    isActive: showExportChrome || editor.document.presentation.backdrop.isEnabled,
                    activeTint: StudioTheme.cobalt,
                    size: 26
                ) {
                    showExportChrome.toggle()
                }
            }

            hudDivider

            HStack(spacing: 6) {
                if let collaborationSession, editor.document.sourceMetadata.captureKind == .whiteboard {
                    WhiteboardShareToolbarButton(
                        session: collaborationSession,
                        currentDocumentProvider: { editor.document },
                        defaultRoomTitle: studioDocumentTitle
                    )
                }

                Button {
                    let doc = prepareDocumentForAction()
                    actions.onPin(doc, baseImage)
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Pin")
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(StudioTheme.cobalt, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .studioKeyboardShortcut("p", modifiers: .command, enabled: textDraft == nil)
                .help("Pin Floating Reference (⌘P)")

                actionPillButton(symbol: "doc.on.doc", label: "Copy", help: "Copy Image (⌘C)") {
                    let doc = prepareDocumentForAction()
                    actions.onCopy(doc, baseImage)
                }
                .fixedSize(horizontal: true, vertical: false)
                .studioKeyboardShortcut("c", modifiers: .command, enabled: textDraft == nil)

                StudioDarkroomIconButton(symbol: "square.and.arrow.down", help: "Save As… (⌘S)", size: 26) {
                    let doc = prepareDocumentForAction()
                    actions.onSave(doc, baseImage)
                }
                .studioKeyboardShortcut("s", modifiers: .command, enabled: textDraft == nil)

                StudioDarkroomIconButton(symbol: "square.and.arrow.up", help: "Share…", size: 26) {
                    let anchor = shareAnchorBox.view ?? NSApp.keyWindow?.contentView ?? NSView()
                    let doc = prepareDocumentForAction()
                    actions.onShare(doc, baseImage, anchor)
                }
                .background(ShareAnchorRepresentable(box: shareAnchorBox))

                Menu {
                    Button {
                        let doc = prepareDocumentForAction()
                        actions.onCopyAsFile(doc, baseImage)
                    } label: {
                        Label("Copy as File", systemImage: "doc.badge.plus")
                    }
                    .studioKeyboardShortcut("c", modifiers: [.command, .shift], enabled: textDraft == nil)

                    Button {
                        let doc = prepareDocumentForAction()
                        actions.onQuickSave(doc, baseImage)
                    } label: {
                        Label("Quick Save to Default Folder", systemImage: "bolt.circle")
                    }

                    if !sendToAppBundleIDs.isEmpty {
                        Menu {
                            ForEach(sendToAppBundleIDs, id: \.self) { bundleID in
                                Button(appDisplayName(for: bundleID)) {
                                    let doc = prepareDocumentForAction()
                                    actions.onSendToApp(doc, baseImage, bundleID)
                                }
                            }
                        } label: {
                            Label("Send to Application", systemImage: "paperplane")
                        }
                    }

                    Divider()

                    Button {
                        let doc = prepareDocumentForAction()
                        actions.onExtractOCR(doc, baseImage)
                    } label: {
                        Label("Extract Text (OCR)", systemImage: "text.viewfinder")
                    }

                    Button {
                        let doc = prepareDocumentForAction()
                        actions.onDecodeQR(doc, baseImage)
                    } label: {
                        Label("Decode QR / Barcode", systemImage: "qrcode.viewfinder")
                    }

                    Divider()

                    Button {
                        actions.onRefreshSource(editor.document)
                    } label: {
                        Label("Refresh Source Capture", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More Export & Intelligence Actions")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(StudioTheme.obsidianElevated.opacity(0.55))
    }

    private var studioDocumentTitle: String {
        if let title = editor.document.sourceMetadata.windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        switch editor.document.sourceMetadata.captureKind {
        case .whiteboard: return "Studio Whiteboard"
        case .clipboard: return "Clipboard Capture"
        default: return "Annotation Studio"
        }
    }

    private var studioMetadataLabel: String {
        let w = Int(editor.document.logicalSize.width.rounded())
        let h = Int(editor.document.logicalSize.height.rounded())
        let scale = editor.document.scaleFactor.rawValue
        let scaleText = abs(scale.rounded() - scale) < 0.01 ? "\(Int(scale.rounded()))×" : String(format: "%.1f×", scale)
        let gamut = editor.document.colorGamut == .displayP3 ? "P3" : "sRGB"
        return "\(w) × \(h) · \(scaleText) · \(gamut)"
    }

    private var canvasStage: some View {
        GeometryReader { geo in
            let metrics = CanvasViewportMetrics.compute(
                containerSize: geo.size,
                document: editor.document,
                renderedImage: renderedImage,
                zoomMultiplier: canvasZoom
            )
            let stageOrigin = CGPoint(
                x: max(0, (geo.size.width - metrics.renderedViewSize.width) / 2),
                y: max(0, (geo.size.height - metrics.renderedViewSize.height) / 2)
            )
            let stageCornerRadius = max(4, CGFloat(editor.document.presentation.cornerRadius) * metrics.displayScale)

            ZStack {
                let artwork = ZStack(alignment: .topLeading) {
                    if let renderedImage {
                        Image(decorative: renderedImage, scale: CGFloat(editor.document.scaleFactor.rawValue))
                            .interpolation(.high)
                            .resizable()
                            .frame(width: metrics.renderedViewSize.width, height: metrics.renderedViewSize.height)
                    } else {
                        Rectangle()
                            .fill(StudioTheme.obsidianElevated)
                            .frame(width: metrics.renderedViewSize.width, height: metrics.renderedViewSize.height)
                    }

                    interactiveOverlayCanvas(metrics: metrics)
                        .frame(width: metrics.renderedViewSize.width, height: metrics.renderedViewSize.height)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            handleCanvasHover(phase, metrics: metrics)
                        }
                        .gesture(canvasDragGesture(metrics: metrics))

                    if let collaborationSession, editor.document.sourceMetadata.captureKind == .whiteboard {
                        CollaborativeRemoteCursorsLayer(
                            session: collaborationSession,
                            metrics: metrics
                        )
                        .frame(width: metrics.renderedViewSize.width, height: metrics.renderedViewSize.height, alignment: .topLeading)
                        .allowsHitTesting(false)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: stageCornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: stageCornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.45), radius: 22, y: 10)

                if canvasZoom > 1.01 {
                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        artwork
                            .padding(24)
                            .frame(
                                minWidth: geo.size.width,
                                minHeight: geo.size.height,
                                alignment: .center
                            )
                    }
                } else {
                    artwork
                }

                if let draft = textDraft {
                    inlineTextPopover(
                        draft: draft,
                        metrics: metrics,
                        stageOrigin: stageOrigin,
                        containerSize: geo.size
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 12)
        .padding(.horizontal, 14)
        .focusable()
        .focusEffectDisabled()
    }

    private func interactiveOverlayCanvas(metrics: CanvasViewportMetrics) -> some View {
        Canvas { context, _ in
            drawSelectionDecorations(in: &context, metrics: metrics)
            drawActiveGesturePreview(in: &context, metrics: metrics)
        }
        .allowsHitTesting(false)
    }

    private func drawSelectionDecorations(in context: inout GraphicsContext, metrics: CanvasViewportMetrics) {
        let previewDoc = makePreviewDocument()
        for node in previewDoc.orderedNodes where selectedNodeIDs.contains(node.id) {
            let bounds = node.geometry.boundingRect
            let viewRect = metrics.toViewRect(bounds).insetBy(dx: -4, dy: -4)
            let center = CGPoint(x: viewRect.midX, y: viewRect.midY)

            context.drawLayer { layer in
                if node.rotationRadians != 0 {
                    layer.translateBy(x: center.x, y: center.y)
                    layer.rotate(by: Angle(radians: node.rotationRadians))
                    layer.translateBy(x: -center.x, y: -center.y)
                }

                let boxPath = Path(roundedRect: viewRect, cornerRadius: 3)
                layer.stroke(boxPath, with: .color(StudioTheme.cobalt), lineWidth: 1.5)

                let corners: [CGPoint] = [
                    CGPoint(x: viewRect.minX, y: viewRect.minY),
                    CGPoint(x: viewRect.maxX, y: viewRect.minY),
                    CGPoint(x: viewRect.maxX, y: viewRect.maxY),
                    CGPoint(x: viewRect.minX, y: viewRect.maxY)
                ]
                for pt in corners {
                    let handleRect = CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)
                    layer.fill(Path(handleRect), with: .color(.white))
                    layer.stroke(Path(handleRect), with: .color(StudioTheme.cobalt), lineWidth: 1.2)
                }

                if selectedNodeIDs.count == 1 && node.geometry.toolKind.supportsRotation {
                    let stemTop = CGPoint(x: viewRect.midX, y: viewRect.minY - 24)
                    var stem = Path()
                    stem.move(to: CGPoint(x: viewRect.midX, y: viewRect.minY))
                    stem.addLine(to: stemTop)
                    layer.stroke(stem, with: .color(StudioTheme.cobalt), lineWidth: 1.25)

                    let knobRect = CGRect(x: stemTop.x - 6, y: stemTop.y - 6, width: 12, height: 12)
                    layer.fill(Path(ellipseIn: knobRect), with: .color(StudioTheme.cobalt))
                    layer.stroke(Path(ellipseIn: knobRect), with: .color(.white), lineWidth: 1.5)
                }
            }
        }
    }

    private func drawActiveGesturePreview(in context: inout GraphicsContext, metrics: CanvasViewportMetrics) {
        switch gestureState {
        case let .lassoSelecting(points):
            guard points.count >= 2 else { return }
            var path = Path()
            path.move(to: metrics.toViewPoint(points[0]))
            for pt in points.dropFirst() {
                path.addLine(to: metrics.toViewPoint(pt))
            }
            path.closeSubpath()
            context.fill(path, with: .color(StudioTheme.cobalt.opacity(0.14)))
            context.stroke(
                path,
                with: .color(StudioTheme.cobalt),
                style: SwiftUI.StrokeStyle(lineWidth: 1.5, dash: [5, 4])
            )

        case let .drawingShape(start, current):
            guard isDeferredFilterTool(activeTool) else { return }
            let previewRect = constrainedShapeRect(start: start, current: current)
            let viewRect = metrics.toViewRect(previewRect)
            if activeTool == .magnify {
                let radius = max(32, hypot(current.x - start.x, current.y - start.y))
                let center = metrics.toViewPoint(start)
                let viewRadius = CGFloat(radius) * metrics.displayScale
                let ellipseRect = CGRect(
                    x: center.x - viewRadius,
                    y: center.y - viewRadius,
                    width: viewRadius * 2,
                    height: viewRadius * 2
                )
                context.stroke(
                    Path(ellipseIn: ellipseRect),
                    with: .color(StudioTheme.amber),
                    style: SwiftUI.StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
            } else {
                let path = brushShape == .ellipse ? Path(ellipseIn: viewRect) : Path(viewRect)
                context.fill(path, with: .color(StudioTheme.amber.opacity(0.16)))
                context.stroke(
                    path,
                    with: .color(StudioTheme.amber),
                    style: SwiftUI.StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
            }

        case let .drawingFreehand(points):
            guard isDeferredFilterTool(activeTool), points.count >= 2 else { return }
            var path = Path()
            path.move(to: metrics.toViewPoint(points[0]))
            for pt in points.dropFirst() {
                path.addLine(to: metrics.toViewPoint(pt))
            }
            let width = CGFloat(effectiveBrushWidth()) * metrics.displayScale
            context.stroke(
                path,
                with: .color(StudioTheme.amber.opacity(0.45)),
                style: SwiftUI.StrokeStyle(lineWidth: max(2, width), lineCap: .round, lineJoin: .round)
            )

        case let .drawingLineStrip(points, _):
            for pt in points {
                let vp = metrics.toViewPoint(pt)
                let dot = CGRect(x: vp.x - 3.5, y: vp.y - 3.5, width: 7, height: 7)
                context.fill(Path(ellipseIn: dot), with: .color(.white))
                context.stroke(Path(ellipseIn: dot), with: .color(StudioTheme.cobalt), lineWidth: 1.25)
            }

        default:
            break
        }
    }

    private func inlineTextPopover(
        draft: TextDraftState,
        metrics: CanvasViewportMetrics,
        stageOrigin: CGPoint,
        containerSize: CGSize
    ) -> some View {
        let localAnchor = metrics.toViewPoint(draft.origin)
        let anchor = CGPoint(x: stageOrigin.x + localAnchor.x, y: stageOrigin.y + localAnchor.y)
        let cardWidth: CGFloat = 290
        let cardHeight: CGFloat = 196
        let posX = min(max(anchor.x + cardWidth / 2, cardWidth / 2 + 8), max(cardWidth / 2 + 8, containerSize.width - cardWidth / 2 - 8))
        let posY = min(max(anchor.y + cardHeight / 2 + 12, cardHeight / 2 + 8), max(cardHeight / 2 + 8, containerSize.height - cardHeight / 2 - 8))

        let bgSwatches: [ManagedColor] = [.studioObsidian, .studioAlabaster, .studioCobalt, .studioAmber, .studioCrimson, .studioEmerald]

        return VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: Binding(
                get: { textDraft?.content ?? "" },
                set: { textDraft?.content = $0 }
            ))
            .font(.system(size: 13, weight: draft.isBold ? .semibold : .regular))
            .foregroundStyle(.white)
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(height: 62)
            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(StudioTheme.cobalt.opacity(0.65), lineWidth: 1)
            )
            .focused($isTextEditorFocused)
            .onAppear {
                isTextEditorFocused = true
            }

            HStack(spacing: 8) {
                Stepper(value: Binding(
                    get: { Int(textDraft?.fontSize ?? textFontSize) },
                    set: {
                        textDraft?.fontSize = Double($0)
                        textFontSize = Double($0)
                    }
                ), in: 10...96, step: 2) {
                    Text("\(Int(draft.fontSize)) pt")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                .controlSize(.small)

                Spacer()

                Toggle(isOn: Binding(
                    get: { textDraft?.isBold ?? textIsBold },
                    set: {
                        textDraft?.isBold = $0
                        textIsBold = $0
                    }
                )) {
                    Image(systemName: "bold")
                        .font(.system(size: 11, weight: .bold))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .tint(StudioTheme.cobalt)
            }

            HStack(spacing: 6) {
                Toggle("Fill", isOn: Binding(
                    get: { textDraft?.useBackgroundFill ?? false },
                    set: {
                        textDraft?.useBackgroundFill = $0
                        textUseBackground = $0
                    }
                ))
                .toggleStyle(.button)
                .controlSize(.small)
                .tint(StudioTheme.cobalt)

                if draft.useBackgroundFill {
                    ForEach(bgSwatches, id: \.hexWithAlphaString) { color in
                        Circle()
                            .fill(StudioTheme.color(from: color))
                            .frame(width: 14, height: 14)
                            .overlay(
                                Circle().strokeBorder(
                                    draft.backgroundColor.hexWithAlphaString == color.hexWithAlphaString ? Color.white : Color.white.opacity(0.3),
                                    lineWidth: draft.backgroundColor.hexWithAlphaString == color.hexWithAlphaString ? 1.8 : 0.8
                                )
                            )
                            .onTapGesture {
                                textDraft?.backgroundColor = color
                                textBackgroundColor = color
                            }
                    }
                }
            }

            HStack(spacing: 6) {
                Toggle("Outline", isOn: Binding(
                    get: { textDraft?.useOutline ?? false },
                    set: {
                        textDraft?.useOutline = $0
                        textUseOutline = $0
                    }
                ))
                .toggleStyle(.button)
                .controlSize(.small)
                .tint(StudioTheme.cobalt)

                if draft.useOutline {
                    ForEach(bgSwatches.prefix(4), id: \.hexWithAlphaString) { color in
                        Circle()
                            .fill(StudioTheme.color(from: color))
                            .frame(width: 13, height: 13)
                            .overlay(
                                Circle().strokeBorder(
                                    draft.outlineColor.hexWithAlphaString == color.hexWithAlphaString ? Color.white : Color.white.opacity(0.3),
                                    lineWidth: draft.outlineColor.hexWithAlphaString == color.hexWithAlphaString ? 1.8 : 0.8
                                )
                            )
                            .onTapGesture {
                                textDraft?.outlineColor = color
                                textOutlineColor = color
                            }
                    }
                    Slider(value: Binding(
                        get: { textDraft?.outlineWidth ?? textOutlineWidth },
                        set: {
                            textDraft?.outlineWidth = $0
                            textOutlineWidth = $0
                        }
                    ), in: 0.5...8, step: 0.5)
                    .controlSize(.mini)
                    .frame(width: 58)
                }
            }

            HStack {
                Button("Cancel") {
                    textDraft = nil
                }
                .controlSize(.small)
                .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                Button("Apply") {
                    commitTextDraft()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(StudioTheme.cobalt)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(10)
        .frame(width: cardWidth)
        .studioFloatingChrome(cornerRadius: 12, darkroomBacked: true)
        .shadow(color: .black.opacity(0.48), radius: 18, y: 6)
        .position(x: posX, y: posY)
    }

    private var hudDock: some View {
        StudioGlassGroup(spacing: 8) {
            VStack(spacing: 8) {
                if showHistoryReplay {
                    historyReplayCapsule
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if shouldShowContextualBar {
                    secondaryContextualCapsule
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                primaryFloatingCapsule
            }
        }
        .animation(.easeOut(duration: 0.14), value: shouldShowContextualBar)
        .animation(.easeOut(duration: 0.14), value: showHistoryReplay)
        .animation(.easeOut(duration: 0.14), value: showExportChrome)
    }

    private var shouldShowContextualBar: Bool {
        let isDrawingTool = activeTool != .select && activeTool != .freeSelect
        return isDrawingTool || !selectedNodeIDs.isEmpty || showExportChrome
    }

    private var primaryFloatingCapsule: some View {
        HStack(spacing: 3) {
            ForEach(ToolDescriptor.selectionTools) { item in
                toolButton(item)
            }

            hudDivider

            ForEach(ToolDescriptor.vectorTools) { item in
                toolButton(item)
            }

            hudDivider

            ForEach(ToolDescriptor.studioTools) { item in
                toolButton(item)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .studioFloatingChrome(cornerRadius: StudioTheme.hudCornerRadius, darkroomBacked: true)
        .shadow(color: .black.opacity(0.42), radius: 18, y: 8)
    }

    private var secondaryContextualCapsule: some View {
        ViewThatFits(in: .horizontal) {
            contextualCapsuleRow
            ScrollView(.horizontal, showsIndicators: false) {
                contextualCapsuleRow
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .studioFloatingChrome(cornerRadius: StudioTheme.hudCornerRadius, darkroomBacked: true)
        .shadow(color: .black.opacity(0.36), radius: 14, y: 6)
    }

    private var contextualCapsuleRow: some View {
        HStack(spacing: 8) {
            if activeTool == .select || activeTool == .freeSelect {
                selectionInspectorControls
            } else {
                toolSpecificControls
            }

            if showExportChrome {
                if activeTool != .select && activeTool != .freeSelect || !selectedNodeIDs.isEmpty {
                    hudDivider
                }
                exportChromeControls
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var selectionInspectorControls: some View {
        if let singleNode = singleSelectedNode {
            if singleNode.geometry.toolKind.supportsRotation {
                let displayedRadians: Double = {
                    if case let .rotatingSelection(id, _, _, _, current) = gestureState, id == singleNode.id {
                        return current
                    }
                    return singleNode.rotationRadians
                }()
                HStack(spacing: 6) {
                    Image(systemName: "rotate.right")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.75))
                    Slider(
                        value: Binding(
                            get: { displayedRadians * 180.0 / .pi },
                            set: { degrees in
                                stopReplay()
                                let radians = degrees * .pi / 180.0
                                gestureState = .rotatingSelection(
                                    id: singleNode.id,
                                    center: .zero,
                                    startAngle: 0,
                                    initialRadians: singleNode.rotationRadians,
                                    currentRadians: radians
                                )
                                refreshCanvas()
                            }
                        ),
                        in: -180...180,
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing,
                               case let .rotatingSelection(id, _, _, initialRadians, currentRadians) = gestureState {
                                gestureState = .idle
                                if abs(currentRadians - initialRadians) > 0.001 {
                                    mutateLocalDocument { _ = $0.rotateNode(id: id, radians: currentRadians) }
                                } else {
                                    refreshCanvas()
                                }
                            }
                        }
                    )
                    .controlSize(.mini)
                    .frame(width: 96)
                    Text("\(Int((displayedRadians * 180.0 / .pi).rounded()))°")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 36, alignment: .trailing)
                    if abs(displayedRadians) > 0.001 {
                        Button("0°") {
                            stopReplay()
                            gestureState = .idle
                            mutateLocalDocument { _ = $0.rotateNode(id: singleNode.id, radians: 0) }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(StudioTheme.amber)
                    }
                }
                hudDivider
            }

            HStack(spacing: 6) {
                let displayedOpacity = (previewOpacityNodeID == singleNode.id ? previewOpacityValue : nil) ?? singleNode.opacity
                Text("Opacity")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                Slider(
                    value: Binding(
                        get: { displayedOpacity },
                        set: { value in
                            stopReplay()
                            previewOpacityNodeID = singleNode.id
                            previewOpacityValue = value
                            refreshCanvas()
                        }
                    ),
                    in: 0.05...1.0,
                    step: 0.05,
                    onEditingChanged: { editing in
                        if !editing, previewOpacityNodeID == singleNode.id, let committed = previewOpacityValue {
                            previewOpacityNodeID = nil
                            previewOpacityValue = nil
                            if abs(committed - singleNode.opacity) > 0.001 {
                                mutateLocalDocument { _ = $0.setOpacity(id: singleNode.id, opacity: committed) }
                            } else {
                                refreshCanvas()
                            }
                        }
                    }
                )
                .controlSize(.mini)
                .frame(width: 74)
                Text("\(Int((displayedOpacity * 100).rounded()))%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 34, alignment: .trailing)
            }

            hudDivider

            actionIconButton(symbol: "square.3.layers.3d.top.filled", help: "Bring to Front") {
                stopReplay()
                mutateLocalDocument { _ = $0.bringToFront(id: singleNode.id) }
            }

            actionIconButton(symbol: "square.3.layers.3d.bottom.filled", help: "Send to Back") {
                stopReplay()
                mutateLocalDocument { _ = $0.sendToBack(id: singleNode.id) }
            }

            if case .text = singleNode.geometry {
                actionPillButton(symbol: "textformat", label: "Edit Text", help: "Edit Text Node") {
                    openTextEditor(for: singleNode)
                }
            }

            if toolUsesColor(singleNode.geometry.toolKind) {
                hudDivider
                DraggableColorSwatchStrip(
                    palette: $palette,
                    activeTool: singleNode.geometry.toolKind,
                    onDarkSurface: true
                ) { chosenColor in
                    applyColorToSelectedNodes(chosenColor)
                }
            }
        } else if !selectedNodeIDs.isEmpty {
            Text("\(selectedNodeIDs.count) selected")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.9))
        }

        if !selectedNodeIDs.isEmpty {
            hudDivider
            if textDraft == nil {
                deleteSelectionButton
                    .keyboardShortcut(.delete, modifiers: [])
            } else {
                deleteSelectionButton
            }
        }
    }

    private var deleteSelectionButton: some View {
        Button {
            deleteSelectedNodes()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                Text("Delete")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(StudioTheme.crimson.opacity(0.85), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help("Delete Selected (⌫)")
    }

    @ViewBuilder
    private var toolSpecificControls: some View {
        if activeTool != .text && activeTool != .magnify && activeTool != .spotlight {
            penSizePresetStrip
        }

        if activeTool.supportsDashedStroke {
            hudDivider
            Button {
                isDashed.toggle()
            } label: {
                HStack(spacing: 5) {
                    StrokePatternGlyph(isDashed: isDashed)
                        .frame(width: 14, height: 10)
                    Text(isDashed ? "Dashed" : "Solid")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(isDashed ? .white : .white.opacity(0.84))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                        .fill(isDashed ? StudioTheme.cobalt : Color.white.opacity(0.08))
                )
            }
            .buttonStyle(.plain)
            .help("Toggle Solid / Dashed Stroke")
        }

        if activeTool == .arrow {
            hudDivider
            arrowHeadStyleStrip
        }

        if activeTool.supportsEllipseBrushShape {
            if activeTool != .spotlight {
                hudDivider
            }
            brushShapeStrip
        }

        if activeTool == .rectangle || activeTool == .roundedRectangle || activeTool == .ellipse {
            hudDivider
            Button {
                shapeFillEnabled.toggle()
            } label: {
                Text(shapeFillEnabled ? "Tinted Fill" : "Stroke Only")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(shapeFillEnabled ? .white : .white.opacity(0.82))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(shapeFillEnabled ? StudioTheme.cobalt : Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
        }

        if activeTool == .roundedRectangle {
            HStack(spacing: 5) {
                Text("R \(Int(shapeCornerRadius))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.82))
                Slider(value: $shapeCornerRadius, in: 2...36, step: 2)
                    .controlSize(.mini)
                    .frame(width: 68)
            }
        }

        if activeTool == .lineStrip, case let .drawingLineStrip(pts, _) = gestureState, !pts.isEmpty {
            hudDivider
            Button("Finish Strip (\(pts.count))") {
                commitPendingLineStripIfNeeded()
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioTheme.cobalt)
            .controlSize(.small)

            Button("Clear") {
                gestureState = .idle
                refreshCanvas()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.75))
        }

        if activeTool == .magnify {
            HStack(spacing: 4) {
                ForEach([1.5, 2.0, 3.0], id: \.self) { zoom in
                    Button {
                        magnifyZoom = zoom
                    } label: {
                        Text(zoom == 1.5 ? "1.5×" : "\(Int(zoom))×")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(magnifyZoom == zoom ? .white : .white.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(magnifyZoom == zoom ? StudioTheme.cobalt : Color.white.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        if activeTool == .text {
            HStack(spacing: 8) {
                Stepper(value: Binding(
                    get: { Int(textFontSize) },
                    set: { textFontSize = Double($0) }
                ), in: 10...96, step: 2) {
                    Text("\(Int(textFontSize)) pt")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                .controlSize(.small)

                Button {
                    textIsBold.toggle()
                } label: {
                    Image(systemName: "bold")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(textIsBold ? .white : .white.opacity(0.75))
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(textIsBold ? StudioTheme.cobalt : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("Toggle Bold")

                Button {
                    textUseBackground.toggle()
                } label: {
                    Text("Fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(textUseBackground ? .white : .white.opacity(0.78))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(textUseBackground ? StudioTheme.cobalt : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)

                Button {
                    textUseOutline.toggle()
                } label: {
                    Text("Outline")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(textUseOutline ? .white : .white.opacity(0.78))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(textUseOutline ? StudioTheme.cobalt : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
            }
        }

        if toolUsesColor(activeTool) {
            hudDivider
            DraggableColorSwatchStrip(
                palette: $palette,
                activeTool: activeTool,
                onDarkSurface: true
            ) { _ in }
        }
    }

    private var penSizePresetStrip: some View {
        let curatedIndices = [0, 2, 4, 6].filter { $0 < StrokeStyleSpec.penSizePresets.count }
        return HStack(spacing: 3) {
            ForEach(curatedIndices, id: \.self) { index in
                let width = StrokeStyleSpec.penSizePresets[index]
                let isSelected = sizeIndex == index
                let dotDiameter: CGFloat = {
                    switch index {
                    case 0: 4.0
                    case 2: 6.5
                    case 4: 9.5
                    default: 12.5
                    }
                }()
                Button {
                    sizeIndex = index
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                            .fill(isSelected ? StudioTheme.cobalt : Color.white.opacity(0.07))
                            .frame(width: 24, height: 24)
                        Circle()
                            .fill(isSelected ? Color.white : Color.white.opacity(0.84))
                            .frame(width: dotDiameter, height: dotDiameter)
                    }
                }
                .buttonStyle(.plain)
                .help("\(String(format: "%.1f", width)) pt stroke")
            }
        }
    }

    private var arrowHeadStyleStrip: some View {
        HStack(spacing: 3) {
            ForEach(ArrowHeadStyle.allCases, id: \.self) { style in
                let isSelected = arrowHeadStyle == style
                Button {
                    arrowHeadStyle = style
                } label: {
                    ArrowHeadVectorGlyph(style: style)
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.82))
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                                .fill(isSelected ? StudioTheme.cobalt : Color.white.opacity(0.07))
                        )
                }
                .buttonStyle(.plain)
                .help(arrowHeadHelp(style))
            }
        }
    }

    private var brushShapeStrip: some View {
        let shapes: [RegionBrushShape] = activeTool == .spotlight ? [.rectangle, .ellipse] : RegionBrushShape.allCases
        return HStack(spacing: 4) {
            ForEach(shapes, id: \.self) { shape in
                let isSelected = (activeTool == .spotlight && brushShape == .freehand) ? (shape == .rectangle) : (brushShape == shape)
                Button {
                    brushShape = shape
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: brushShapeSymbol(shape))
                            .font(.system(size: 11))
                        Text(brushShapeLabel(shape))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.78))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? StudioTheme.cobalt : Color.white.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var exportChromeControls: some View {
        let presentation = editor.document.presentation
        let displayedRadius = previewCornerRadius ?? presentation.cornerRadius
        return HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text("Radius \(Int(displayedRadius))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.84))
                Slider(
                    value: Binding(
                        get: { displayedRadius },
                        set: { value in
                            stopReplay()
                            previewCornerRadius = value
                            refreshCanvas()
                        }
                    ),
                    in: 0...32,
                    step: 2,
                    onEditingChanged: { editing in
                        if !editing, let committed = previewCornerRadius {
                            previewCornerRadius = nil
                            if abs(committed - editor.document.presentation.cornerRadius) > 0.001 {
                                mutateLocalDocument { _ = $0.updatePresentation { $0.cornerRadius = committed } }
                            } else {
                                refreshCanvas()
                            }
                        }
                    }
                )
                .controlSize(.mini)
                .frame(width: 72)
            }

            chromeTogglePill(
                label: "Shadow",
                isOn: presentation.shadow.isEnabled
            ) {
                stopReplay()
                mutateLocalDocument { _ = $0.updatePresentation { $0.shadow.isEnabled.toggle() } }
            }

            chromeTogglePill(
                label: "Border",
                isOn: presentation.border.isEnabled
            ) {
                stopReplay()
                mutateLocalDocument { _ = $0.updatePresentation { $0.border.isEnabled.toggle() } }
            }

            hudDivider

            Menu {
                Button {
                    stopReplay()
                    mutateLocalDocument { editor in
                        _ = editor.updatePresentation { $0.backdrop.isEnabled = false }
                    }
                } label: {
                    HStack {
                        Text("None")
                        if !presentation.backdrop.isEnabled {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                Divider()
                ForEach(BackdropPreset.allCases, id: \.self) { preset in
                    Button {
                        stopReplay()
                        mutateLocalDocument { editor in
                            _ = editor.updatePresentation { pres in
                                pres.backdrop.isEnabled = true
                                pres.backdrop.preset = preset
                                if pres.cornerRadius < 8 { pres.cornerRadius = 12 }
                                pres.shadow.isEnabled = true
                            }
                        }
                    } label: {
                        HStack {
                            Text(preset.displayName)
                            if presentation.backdrop.isEnabled && presentation.backdrop.preset == preset {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                if presentation.backdrop.isEnabled {
                    Divider()
                    Button {
                        stopReplay()
                        mutateLocalDocument { editor in
                            _ = editor.updatePresentation { $0.backdrop.showWindowChrome.toggle() }
                        }
                    } label: {
                        Label(
                            presentation.backdrop.showWindowChrome ? "Hide Window Chrome" : "Show Window Chrome",
                            systemImage: "macwindow"
                        )
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(presentation.backdrop.isEnabled ? presentation.backdrop.preset.displayName : "Backdrop")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(presentation.backdrop.isEnabled ? .white : .white.opacity(0.82))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(presentation.backdrop.isEnabled ? StudioTheme.cobalt : Color.white.opacity(0.08))
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add Gradient Backdrop & macOS Window Frame")

            chromeTogglePill(
                label: "Mono",
                isOn: presentation.grayscale
            ) {
                stopReplay()
                mutateLocalDocument { _ = $0.updatePresentation { $0.grayscale.toggle() } }
            }

            chromeTogglePill(
                label: "Invert",
                isOn: presentation.colorInverted
            ) {
                stopReplay()
                mutateLocalDocument { _ = $0.updatePresentation { $0.colorInverted.toggle() } }
            }
        }
    }

    private var historyReplayCapsule: some View {
        let maxStep = max(1, editor.historyCount - 1)
        return HStack(spacing: 10) {
            Button {
                toggleReplay()
            } label: {
                Image(systemName: isReplayingHistory ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isReplayingHistory ? StudioTheme.amber : StudioTheme.cobalt)
                    )
            }
            .buttonStyle(.plain)
            .disabled(editor.historyCount <= 1)
            .help(isReplayingHistory ? "Pause Replay" : "Play Edit History")

            Slider(
                value: Binding(
                    get: { Double(editor.currentStep) },
                    set: { value in
                        stopReplay()
                        _ = editor.jumpToStep(Int(value.rounded()))
                        selectedNodeIDs.removeAll()
                        refreshCanvas()
                    }
                ),
                in: 0...Double(maxStep),
                step: 1
            )
            .controlSize(.mini)
            .frame(width: 220)
            .disabled(editor.historyCount <= 1)

            Text("Step \(editor.currentStep + 1) / \(editor.historyCount)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.86))
                .frame(minWidth: 74, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .studioFloatingChrome(cornerRadius: StudioTheme.cardCornerRadius, darkroomBacked: true)
        .shadow(color: .black.opacity(0.34), radius: 14, y: 6)
    }

    private func toolButton(_ item: ToolDescriptor) -> some View {
        StudioDarkroomIconButton(
            symbol: item.symbol,
            help: item.helpText,
            isActive: activeTool == item.tool,
            activeTint: StudioTheme.cobalt,
            size: 28
        ) {
            activeTool = item.tool
        }
    }

    private func actionIconButton(
        symbol: String,
        help: String,
        disabled: Bool = false,
        isActive: Bool = false,
        tint: Color = StudioTheme.cobalt,
        action: @escaping () -> Void
    ) -> some View {
        StudioDarkroomIconButton(
            symbol: symbol,
            help: help,
            isActive: isActive,
            isDisabled: disabled,
            activeTint: tint,
            size: 28,
            action: action
        )
    }

    private func actionPillButton(symbol: String, label: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .medium))
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .help(help)
    }

    private func chromeTogglePill(label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isOn ? .white : .white.opacity(0.78))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isOn ? StudioTheme.cobalt : Color.white.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }

    private var hudDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 3)
    }

    private var singleSelectedNode: AnnotationNode? {
        guard selectedNodeIDs.count == 1, let id = selectedNodeIDs.first else { return nil }
        return editor.document.nodes.first(where: { $0.id == id })
    }

    private func canvasDragGesture(metrics: CanvasViewportMetrics) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                handleDragChanged(value, metrics: metrics)
            }
            .onEnded { value in
                handleDragEnded(value, metrics: metrics)
            }
    }

    private func handleCanvasHover(_ phase: HoverPhase, metrics: CanvasViewportMetrics) {
        switch phase {
        case let .active(location):
            let docPoint = metrics.toDocumentPoint(location)
            collaborationSession?.publishCursorPresence(point: docPoint, tool: activeTool, isDrawing: false)
            if case let .drawingLineStrip(points, _) = gestureState {
                gestureState = .drawingLineStrip(points: points, previewPoint: docPoint)
                refreshCanvas()
            }
        case .ended:
            collaborationSession?.publishCursorPresence(point: nil, tool: activeTool, isDrawing: false)
            if case let .drawingLineStrip(points, _) = gestureState {
                gestureState = .drawingLineStrip(points: points, previewPoint: nil)
                refreshCanvas()
            }
        }
    }

    private func handleDragChanged(_ value: DragGesture.Value, metrics: CanvasViewportMetrics) {
        let docPoint = metrics.toDocumentPoint(value.location)
        collaborationSession?.publishCursorPresence(point: docPoint, tool: activeTool, isDrawing: true)

        if case .idle = gestureState {
            stopReplay()
            switch activeTool {
            case .select:
                if let rotatable = hitTestRotationHandle(at: value.startLocation, metrics: metrics) {
                    let bounds = rotatable.geometry.boundingRect
                    let center = DisplayPoint(x: bounds.midX, y: bounds.midY)
                    let startAngle = atan2(docPoint.y - center.y, docPoint.x - center.x)
                    gestureState = .rotatingSelection(
                        id: rotatable.id,
                        center: center,
                        startAngle: startAngle,
                        initialRadians: rotatable.rotationRadians,
                        currentRadians: rotatable.rotationRadians
                    )
                    return
                }
                let startDoc = metrics.toDocumentPoint(value.startLocation)
                let shift = NSEvent.modifierFlags.contains(.shift)
                if let hitID = editor.hitTest(point: startDoc, tolerance: 8.0 / Double(max(metrics.displayScale, 0.25))) {
                    if shift {
                        if selectedNodeIDs.contains(hitID) {
                            selectedNodeIDs.remove(hitID)
                        } else {
                            selectedNodeIDs.insert(hitID)
                        }
                    } else if !selectedNodeIDs.contains(hitID) {
                        selectedNodeIDs = [hitID]
                    }
                    gestureState = .movingSelection(ids: selectedNodeIDs, originPoint: startDoc, delta: .zero)
                } else {
                    if !shift {
                        selectedNodeIDs.removeAll()
                    }
                }
                return

            case .freeSelect:
                let startDoc = metrics.toDocumentPoint(value.startLocation)
                if let hitID = editor.hitTest(point: startDoc, tolerance: 6.0), selectedNodeIDs.contains(hitID) {
                    gestureState = .movingSelection(ids: selectedNodeIDs, originPoint: startDoc, delta: .zero)
                } else {
                    gestureState = .lassoSelecting(points: [startDoc])
                }
                return

            case .text, .counter, .lineStrip:
                return

            case .pencil:
                let startDoc = metrics.toDocumentPoint(value.startLocation)
                gestureState = .drawingFreehand(points: [startDoc])
                refreshCanvas()
                return

            case .marker, .mosaic, .blur, .eraser:
                let startDoc = metrics.toDocumentPoint(value.startLocation)
                if brushShape == .freehand {
                    gestureState = .drawingFreehand(points: [startDoc])
                } else {
                    gestureState = .drawingShape(start: startDoc, current: docPoint)
                }
                if !isDeferredFilterTool(activeTool) {
                    refreshCanvas()
                }
                return

            case .rectangle, .roundedRectangle, .ellipse, .line, .arrow, .magnify, .spotlight:
                let startDoc = metrics.toDocumentPoint(value.startLocation)
                gestureState = .drawingShape(start: startDoc, current: docPoint)
                if !isDeferredFilterTool(activeTool) {
                    refreshCanvas()
                }
                return
            }
        }

        switch gestureState {
        case let .movingSelection(ids, originPoint, _):
            let delta = DisplayPoint(x: docPoint.x - originPoint.x, y: docPoint.y - originPoint.y)
            gestureState = .movingSelection(ids: ids, originPoint: originPoint, delta: delta)
            refreshCanvas()

        case let .rotatingSelection(id, center, startAngle, initialRadians, _):
            let currentAngle = atan2(docPoint.y - center.y, docPoint.x - center.x)
            var nextRadians = initialRadians + (currentAngle - startAngle)
            if NSEvent.modifierFlags.contains(.shift) {
                let snap = Double.pi / 12.0
                nextRadians = (nextRadians / snap).rounded() * snap
            }
            gestureState = .rotatingSelection(
                id: id,
                center: center,
                startAngle: startAngle,
                initialRadians: initialRadians,
                currentRadians: nextRadians
            )
            refreshCanvas()

        case var .lassoSelecting(points):
            if let last = points.last, hypot(docPoint.x - last.x, docPoint.y - last.y) >= 2.0 {
                points.append(docPoint)
                gestureState = .lassoSelecting(points: points)
            }

        case let .drawingShape(start, _):
            gestureState = .drawingShape(start: start, current: docPoint)
            if !isDeferredFilterTool(activeTool) {
                refreshCanvas()
            }

        case var .drawingFreehand(points):
            if let last = points.last, hypot(docPoint.x - last.x, docPoint.y - last.y) >= 1.5 {
                points.append(docPoint)
                gestureState = .drawingFreehand(points: points)
                if !isDeferredFilterTool(activeTool) {
                    refreshCanvas()
                }
            }

        case .drawingLineStrip, .idle:
            break
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, metrics: CanvasViewportMetrics) {
        let docPoint = metrics.toDocumentPoint(value.location)
        let travel = hypot(value.translation.width, value.translation.height)
        let now = Date()
        let isDoubleTap = now.timeIntervalSince(lastTapTime) < 0.32
            && hypot(docPoint.x - lastTapPoint.x, docPoint.y - lastTapPoint.y) < 12
        lastTapTime = now
        lastTapPoint = docPoint

        switch activeTool {
        case .text:
            if textDraft != nil {
                commitTextDraft()
                gestureState = .idle
                return
            }
            openNewTextEditor(at: docPoint)
            gestureState = .idle
            return

        case .counter:
            stopReplay()
            let fillColor = palette.color(for: .counter)
            let radius = max(12.0, 9.0 + activeStrokeWidth * 0.65)
            let node = AnnotationNode(geometry: .counter(
                center: docPoint,
                number: editor.nextCounterNumber(),
                radius: radius,
                fillColor: fillColor,
                textColor: contrastingTextColor(for: fillColor)
            ))
            gestureState = .idle
            mutateLocalDocument { _ = $0.addNode(node) }
            return

        case .lineStrip:
            stopReplay()
            if case var .drawingLineStrip(points, _) = gestureState {
                if isDoubleTap && points.count >= 2 {
                    commitPendingLineStripIfNeeded()
                } else {
                    points.append(docPoint)
                    gestureState = .drawingLineStrip(points: points, previewPoint: docPoint)
                    refreshCanvas()
                }
            } else {
                let startDoc = metrics.toDocumentPoint(value.startLocation)
                if travel >= 8 {
                    gestureState = .drawingLineStrip(points: [startDoc, docPoint], previewPoint: docPoint)
                } else {
                    gestureState = .drawingLineStrip(points: [docPoint], previewPoint: docPoint)
                }
                refreshCanvas()
            }
            return

        case .select:
            if travel < 4 && isDoubleTap, let single = singleSelectedNode, case .text = single.geometry {
                gestureState = .idle
                openTextEditor(for: single)
                return
            }

        default:
            break
        }

        switch gestureState {
        case let .movingSelection(ids, _, delta):
            gestureState = .idle
            if abs(delta.x) > 0.25 || abs(delta.y) > 0.25 {
                mutateLocalDocument { _ = $0.moveNodes(ids: ids, dx: delta.x, dy: delta.y) }
            } else {
                refreshCanvas()
            }

        case let .rotatingSelection(id, _, _, initialRadians, currentRadians):
            gestureState = .idle
            if abs(currentRadians - initialRadians) > 0.001 {
                mutateLocalDocument { _ = $0.rotateNode(id: id, radians: currentRadians) }
            } else {
                refreshCanvas()
            }

        case let .lassoSelecting(points):
            gestureState = .idle
            if points.count >= 3 {
                selectedNodeIDs = editor.selectNodes(inLassoPolygon: points)
            } else {
                selectedNodeIDs.removeAll()
            }
            refreshCanvas()

        case let .drawingShape(start, current):
            gestureState = .idle
            if let node = makeDraftShapeNode(start: start, current: current, allowTapDefault: activeTool == .magnify) {
                mutateLocalDocument { _ = $0.addNode(node) }
            } else {
                refreshCanvas()
            }

        case let .drawingFreehand(points):
            gestureState = .idle
            if let node = makeDraftFreehandNode(points: points) {
                mutateLocalDocument { _ = $0.addNode(node) }
            } else {
                refreshCanvas()
            }

        case .drawingLineStrip, .idle:
            break
        }
    }

    private func hitTestRotationHandle(at viewPoint: CGPoint, metrics: CanvasViewportMetrics) -> AnnotationNode? {
        guard let node = singleSelectedNode, node.geometry.toolKind.supportsRotation else {
            return nil
        }
        let viewRect = metrics.toViewRect(node.geometry.boundingRect).insetBy(dx: -4, dy: -4)
        let center = CGPoint(x: viewRect.midX, y: viewRect.midY)
        let unrotatedKnob = CGPoint(x: viewRect.midX, y: viewRect.minY - 24)
        let dx = unrotatedKnob.x - center.x
        let dy = unrotatedKnob.y - center.y
        let cosA = cos(node.rotationRadians)
        let sinA = sin(node.rotationRadians)
        let knob = CGPoint(
            x: center.x + dx * cosA - dy * sinA,
            y: center.y + dx * sinA + dy * cosA
        )
        return hypot(viewPoint.x - knob.x, viewPoint.y - knob.y) <= 12 ? node : nil
    }

    private var activeStrokeWidth: Double {
        StrokeStyleSpec.penSizePresets[min(max(sizeIndex, 0), StrokeStyleSpec.penSizePresets.count - 1)]
    }

    private var currentStrokeStyle: StrokeStyleSpec {
        StrokeStyleSpec(
            color: palette.color(for: activeTool),
            sizeIndex: sizeIndex,
            pattern: (activeTool.supportsDashedStroke && isDashed) ? .defaultDashed : .solid
        )
    }

    private func effectiveBrushWidth() -> Double {
        switch activeTool {
        case .marker:
            max(12.0, activeStrokeWidth * 2.2)
        case .mosaic, .blur, .eraser:
            max(14.0, activeStrokeWidth * 2.4)
        default:
            activeStrokeWidth
        }
    }

    private func isDeferredFilterTool(_ tool: AnnotationToolKind) -> Bool {
        tool == .mosaic || tool == .blur || tool == .magnify
    }

    private func toolUsesColor(_ tool: AnnotationToolKind) -> Bool {
        switch tool {
        case .select, .freeSelect, .mosaic, .blur, .spotlight, .eraser:
            false
        default:
            true
        }
    }

    private func constrainedShapeRect(start: DisplayPoint, current: DisplayPoint) -> PointRect {
        if NSEvent.modifierFlags.contains(.shift) {
            return DisplayCoordinateSpace.constrainedRect(anchor: start, current: current, constraint: .square)
        }
        return PointRect(x: start.x, y: start.y, width: current.x - start.x, height: current.y - start.y)
    }

    private func constrainedLineEnd(start: DisplayPoint, current: DisplayPoint) -> DisplayPoint {
        guard NSEvent.modifierFlags.contains(.shift) else { return current }
        let dx = current.x - start.x
        let dy = current.y - start.y
        let length = hypot(dx, dy)
        let angle = atan2(dy, dx)
        let snapped = (angle / (Double.pi / 4.0)).rounded() * (Double.pi / 4.0)
        return DisplayPoint(x: start.x + cos(snapped) * length, y: start.y + sin(snapped) * length)
    }

    private func makeDraftShapeNode(start: DisplayPoint, current: DisplayPoint, allowTapDefault: Bool) -> AnnotationNode? {
        let dragDistance = hypot(current.x - start.x, current.y - start.y)
        if !allowTapDefault && dragDistance < 2.0 {
            return nil
        }
        let rect = constrainedShapeRect(start: start, current: current)
        let activeColor = palette.color(for: activeTool)
        let fillColor = shapeFillEnabled ? activeColor.withAlpha(min(0.22, activeColor.alpha * 0.25)) : nil

        switch activeTool {
        case .rectangle:
            return AnnotationNode(geometry: .rectangle(rect: rect, cornerRadius: 0, style: currentStrokeStyle, fillColor: fillColor))
        case .roundedRectangle:
            return AnnotationNode(geometry: .rectangle(rect: rect, cornerRadius: shapeCornerRadius, style: currentStrokeStyle, fillColor: fillColor))
        case .ellipse:
            return AnnotationNode(geometry: .ellipse(rect: rect, style: currentStrokeStyle, fillColor: fillColor))
        case .line:
            let end = constrainedLineEnd(start: start, current: current)
            return AnnotationNode(geometry: .line(start: start, end: end, style: currentStrokeStyle))
        case .arrow:
            let end = constrainedLineEnd(start: start, current: current)
            return AnnotationNode(geometry: .arrow(start: start, end: end, headStyle: arrowHeadStyle, style: currentStrokeStyle))
        case .marker:
            let region: MaskedRegionGeometry = brushShape == .ellipse ? .ellipse(rect) : .rectangle(rect)
            return AnnotationNode(geometry: .marker(region: region, color: activeColor))
        case .mosaic:
            let region: MaskedRegionGeometry = brushShape == .ellipse ? .ellipse(rect) : .rectangle(rect)
            return AnnotationNode(geometry: .mosaic(region: region, blockSize: max(6.0, activeStrokeWidth * 1.4)))
        case .blur:
            let region: MaskedRegionGeometry = brushShape == .ellipse ? .ellipse(rect) : .rectangle(rect)
            return AnnotationNode(geometry: .blur(region: region, radius: max(4.0, activeStrokeWidth * 1.1)))
        case .spotlight:
            let region: MaskedRegionGeometry = brushShape == .ellipse ? .ellipse(rect) : .rectangle(rect)
            return AnnotationNode(geometry: .spotlight(region: region, dimOpacity: 0.56))
        case .eraser:
            let region: MaskedRegionGeometry = brushShape == .ellipse ? .ellipse(rect) : .rectangle(rect)
            return AnnotationNode(geometry: .eraser(region: region))
        case .magnify:
            let radius = dragDistance < 6.0 ? 56.0 : max(28.0, dragDistance)
            return AnnotationNode(geometry: .magnify(center: start, radius: radius, zoomFactor: magnifyZoom, borderColor: activeColor))
        default:
            return nil
        }
    }

    private func makeDraftFreehandNode(points: [DisplayPoint]) -> AnnotationNode? {
        guard !points.isEmpty else { return nil }
        switch activeTool {
        case .pencil:
            return AnnotationNode(geometry: .pencil(points: points, style: currentStrokeStyle))
        case .marker:
            return AnnotationNode(geometry: .marker(region: .stroke(points, width: effectiveBrushWidth()), color: palette.color(for: .marker)))
        case .mosaic:
            return AnnotationNode(geometry: .mosaic(region: .stroke(points, width: effectiveBrushWidth()), blockSize: max(6.0, activeStrokeWidth * 1.4)))
        case .blur:
            return AnnotationNode(geometry: .blur(region: .stroke(points, width: effectiveBrushWidth()), radius: max(4.0, activeStrokeWidth * 1.1)))
        case .eraser:
            return AnnotationNode(geometry: .eraser(region: .stroke(points, width: effectiveBrushWidth())))
        default:
            return nil
        }
    }

    private func makePreviewDocument() -> AnnotationDocument {
        var doc = editor.document
        if let previewCornerRadius {
            doc.presentation.cornerRadius = previewCornerRadius
        }
        if let previewOpacityNodeID, let previewOpacityValue,
           let idx = doc.nodes.firstIndex(where: { $0.id == previewOpacityNodeID }) {
            doc.nodes[idx].opacity = previewOpacityValue
        }
        let nextZ = (doc.nodes.map(\.zIndex).max() ?? -1) + 1

        switch gestureState {
        case let .movingSelection(ids, _, delta):
            for idx in doc.nodes.indices where ids.contains(doc.nodes[idx].id) {
                doc.nodes[idx].geometry = doc.nodes[idx].geometry.translated(dx: delta.x, dy: delta.y)
            }

        case let .rotatingSelection(id, _, _, _, currentRadians):
            if let idx = doc.nodes.firstIndex(where: { $0.id == id }) {
                doc.nodes[idx].rotationRadians = currentRadians
            }

        case let .drawingShape(start, current):
            if !isDeferredFilterTool(activeTool), var draft = makeDraftShapeNode(start: start, current: current, allowTapDefault: false) {
                draft.zIndex = nextZ
                doc.nodes.append(draft)
            }

        case let .drawingFreehand(points):
            if !isDeferredFilterTool(activeTool), var draft = makeDraftFreehandNode(points: points) {
                draft.zIndex = nextZ
                doc.nodes.append(draft)
            }

        case let .drawingLineStrip(points, previewPoint):
            var allPoints = points
            if let previewPoint {
                allPoints.append(previewPoint)
            }
            if !allPoints.isEmpty {
                let draft = AnnotationNode(
                    zIndex: nextZ,
                    geometry: .lineStrip(points: allPoints, style: currentStrokeStyle)
                )
                doc.nodes.append(draft)
            }

        case .lassoSelecting, .idle:
            break
        }

        return doc
    }

    private func commitPendingLineStripIfNeeded() {
        guard case let .drawingLineStrip(points, _) = gestureState else { return }
        gestureState = .idle
        if points.count >= 2 {
            let node = AnnotationNode(geometry: .lineStrip(points: points, style: currentStrokeStyle))
            mutateLocalDocument { _ = $0.addNode(node) }
        } else {
            refreshCanvas()
        }
    }

    private func openNewTextEditor(at origin: DisplayPoint) {
        textDraft = TextDraftState(
            editingNodeID: nil,
            origin: origin,
            content: "",
            fontSize: textFontSize,
            isBold: textIsBold,
            useBackgroundFill: textUseBackground,
            backgroundColor: textBackgroundColor,
            useOutline: textUseOutline,
            outlineColor: textOutlineColor,
            outlineWidth: textOutlineWidth
        )
    }

    private func openTextEditor(for node: AnnotationNode) {
        guard case let .text(origin, content, style, _) = node.geometry else { return }
        palette.setColor(style.textColor, for: .text)
        textDraft = TextDraftState(
            editingNodeID: node.id,
            origin: origin,
            content: content,
            fontSize: style.fontSize,
            isBold: style.isBold,
            useBackgroundFill: style.fillBackground != nil,
            backgroundColor: style.fillBackground ?? textBackgroundColor,
            useOutline: style.outlineColor != nil && style.outlineWidth > 0,
            outlineColor: style.outlineColor ?? textOutlineColor,
            outlineWidth: style.outlineWidth > 0 ? style.outlineWidth : textOutlineWidth
        )
    }

    private func commitTextDraft() {
        guard let draft = textDraft else { return }
        textDraft = nil
        let trimmed = draft.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        stopReplay()
        let style = TextStyleSpec(
            fontSize: draft.fontSize,
            isBold: draft.isBold,
            textColor: palette.color(for: .text),
            fillBackground: draft.useBackgroundFill ? draft.backgroundColor : nil,
            outlineColor: draft.useOutline ? draft.outlineColor : nil,
            outlineWidth: draft.useOutline ? draft.outlineWidth : 0
        )
        let measured = measureTextSize(content: draft.content, style: style)
        let geometry = AnnotationGeometry.text(
            origin: draft.origin,
            content: draft.content,
            style: style,
            measuredSize: measured
        )

        if let editingID = draft.editingNodeID,
           var existing = editor.document.nodes.first(where: { $0.id == editingID }) {
            existing.geometry = geometry
            mutateLocalDocument { _ = $0.updateNode(existing) }
        } else {
            let newNode = AnnotationNode(geometry: geometry)
            mutateLocalDocument { _ = $0.addNode(newNode) }
        }
    }

    private func measureTextSize(content: String, style: TextStyleSpec) -> DisplaySize {
        let base = CTFontCreateUIFontForLanguage(.system, CGFloat(style.fontSize), nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, CGFloat(style.fontSize), nil)
        let font: CTFont
        if style.isBold,
           let bold = CTFontCreateCopyWithSymbolicTraits(base, CGFloat(style.fontSize), nil, .boldTrait, .boldTrait) {
            font = bold
        } else {
            font = base
        }

        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let leading = CTFontGetLeading(font)
        let lineHeight = max(ascent + descent + leading, CGFloat(style.fontSize) * 1.2)
        var maxWidth: Double = 24
        for lineText in lines {
            let attrs: [CFString: Any] = [kCTFontAttributeName: font]
            let attributed = CFAttributedStringCreate(nil, lineText as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attributed)
            maxWidth = max(maxWidth, CTLineGetTypographicBounds(ctLine, nil, nil, nil))
        }
        return DisplaySize(width: maxWidth, height: Double(lineHeight) * Double(max(1, lines.count)))
    }

    private func applyColorToSelectedNodes(_ color: ManagedColor) {
        guard !selectedNodeIDs.isEmpty else { return }
        stopReplay()
        mutateLocalDocument { editor in
            _ = editor.recolorNodes(ids: selectedNodeIDs, color: color)
        }
    }

    private func runSmartAutoRedact() {
        guard !isAutoRedacting else { return }
        commitTextDraft()
        commitPendingLineStripIfNeeded()
        guard let targetImage = baseImage ?? renderedImage else { return }
        let logicalSize = editor.document.logicalSize
        isAutoRedacting = true
        autoRedactBadge = nil
        let analyzer = visionAnalyzer
        Task {
            let regions = (try? await analyzer.detectSensitiveRegions(in: targetImage)) ?? []
            isAutoRedacting = false
            guard !regions.isEmpty else {
                autoRedactBadge = "No PII found"
                return
            }
            let nodes = SmartRedactor.makeRedactionNodes(from: regions, canvasLogicalSize: logicalSize, style: .mosaic, mosaicBlockSize: 12)
            mutateLocalDocument { editor in
                for node in nodes {
                    _ = editor.addNode(node)
                }
            }
            autoRedactBadge = "Redacted \(nodes.count)"
        }
    }

    private func deleteSelectedNodes() {
        stopReplay()
        let idsToRemove = selectedNodeIDs
        selectedNodeIDs.removeAll()
        mutateLocalDocument { _ = $0.removeNodes(ids: idsToRemove) }
    }

    private func performUndo() {
        stopReplay()
        selectedNodeIDs.removeAll()
        mutateLocalDocument { _ = $0.undo() }
    }

    private func performRedo() {
        stopReplay()
        selectedNodeIDs.removeAll()
        mutateLocalDocument { _ = $0.redo() }
    }

    private func mutateLocalDocument(_ mutation: (inout DocumentEditor) -> Void) {
        let previous = editor.document
        mutation(&editor)
        let updated = editor.document
        if updated != previous {
            collaborationSession?.publishLocalChange(previous: previous, updated: updated)
        }
        refreshCanvas()
    }

    private func toggleReplay() {
        if isReplayingHistory {
            stopReplay()
            return
        }
        guard editor.historyCount > 1 else { return }
        if editor.currentStep >= editor.historyCount - 1 {
            _ = editor.jumpToStep(0)
            refreshCanvas()
        }
        isReplayingHistory = true
        replayTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(340))
                guard !Task.isCancelled else { break }
                if editor.currentStep < editor.historyCount - 1 {
                    _ = editor.jumpToStep(editor.currentStep + 1)
                    selectedNodeIDs.removeAll()
                    refreshCanvas()
                } else {
                    isReplayingHistory = false
                    break
                }
            }
        }
    }

    private func stopReplay() {
        replayTask?.cancel()
        replayTask = nil
        isReplayingHistory = false
    }

    private func refreshCanvas() {
        let preview = makePreviewDocument()
        renderedImage = try? renderer.render(baseImage: baseImage, document: preview, forExport: false)
    }

    private func prepareDocumentForAction() -> AnnotationDocument {
        commitTextDraft()
        commitPendingLineStripIfNeeded()
        return editor.document
    }

    private func contrastingTextColor(for color: ManagedColor) -> ManagedColor {
        let luminance = 0.299 * color.red + 0.587 * color.green + 0.114 * color.blue
        return luminance > 0.62 ? .studioObsidian : .studioAlabaster
    }

    private func appDisplayName(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    private func arrowHeadHelp(_ style: ArrowHeadStyle) -> String {
        switch style {
        case .singleOpen: "Open Single Arrow"
        case .singleFilled: "Filled Single Arrow"
        case .bidirectionalOpen: "Open Bidirectional Arrow"
        case .bidirectionalFilled: "Filled Bidirectional Arrow"
        case .tapered: "Tapered Precision Arrow"
        }
    }

    private func brushShapeSymbol(_ shape: RegionBrushShape) -> String {
        switch shape {
        case .freehand: "scribble.variable"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        }
    }

    private func brushShapeLabel(_ shape: RegionBrushShape) -> String {
        switch shape {
        case .freehand: "Free"
        case .rectangle: "Rect"
        case .ellipse: "Oval"
        }
    }
}

private struct StrokePatternGlyph: View {
    let isDashed: Bool

    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            let midY = size.height / 2
            path.move(to: CGPoint(x: 1, y: midY))
            path.addLine(to: CGPoint(x: size.width - 1, y: midY))
            let style = isDashed
                ? SwiftUI.StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 2.5])
                : SwiftUI.StrokeStyle(lineWidth: 1.6, lineCap: .round)
            ctx.stroke(path, with: .foreground, style: style)
        }
    }
}

private struct ArrowHeadVectorGlyph: View {
    let style: ArrowHeadStyle

    var body: some View {
        Canvas { ctx, size in
            let left = CGPoint(x: 4.5, y: size.height / 2)
            let right = CGPoint(x: size.width - 4.5, y: size.height / 2)
            let midY = size.height / 2

            switch style {
            case .singleOpen:
                var shaft = Path()
                shaft.move(to: left)
                shaft.addLine(to: right)
                shaft.move(to: CGPoint(x: right.x - 4, y: midY - 3.5))
                shaft.addLine(to: right)
                shaft.addLine(to: CGPoint(x: right.x - 4, y: midY + 3.5))
                ctx.stroke(shaft, with: .foreground, style: SwiftUI.StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))

            case .singleFilled:
                var shaft = Path()
                shaft.move(to: left)
                shaft.addLine(to: CGPoint(x: right.x - 4, y: midY))
                ctx.stroke(shaft, with: .foreground, style: SwiftUI.StrokeStyle(lineWidth: 1.4, lineCap: .round))
                var head = Path()
                head.move(to: right)
                head.addLine(to: CGPoint(x: right.x - 5.5, y: midY - 3.5))
                head.addLine(to: CGPoint(x: right.x - 5.5, y: midY + 3.5))
                head.closeSubpath()
                ctx.fill(head, with: .foreground)

            case .bidirectionalOpen:
                var shaft = Path()
                shaft.move(to: left)
                shaft.addLine(to: right)
                shaft.move(to: CGPoint(x: left.x + 3.8, y: midY - 3.2))
                shaft.addLine(to: left)
                shaft.addLine(to: CGPoint(x: left.x + 3.8, y: midY + 3.2))
                shaft.move(to: CGPoint(x: right.x - 3.8, y: midY - 3.2))
                shaft.addLine(to: right)
                shaft.addLine(to: CGPoint(x: right.x - 3.8, y: midY + 3.2))
                ctx.stroke(shaft, with: .foreground, style: SwiftUI.StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round))

            case .bidirectionalFilled:
                var shaft = Path()
                shaft.move(to: CGPoint(x: left.x + 4, y: midY))
                shaft.addLine(to: CGPoint(x: right.x - 4, y: midY))
                ctx.stroke(shaft, with: .foreground, style: SwiftUI.StrokeStyle(lineWidth: 1.35))
                var leftHead = Path()
                leftHead.move(to: left)
                leftHead.addLine(to: CGPoint(x: left.x + 4.8, y: midY - 3.2))
                leftHead.addLine(to: CGPoint(x: left.x + 4.8, y: midY + 3.2))
                leftHead.closeSubpath()
                ctx.fill(leftHead, with: .foreground)
                var rightHead = Path()
                rightHead.move(to: right)
                rightHead.addLine(to: CGPoint(x: right.x - 4.8, y: midY - 3.2))
                rightHead.addLine(to: CGPoint(x: right.x - 4.8, y: midY + 3.2))
                rightHead.closeSubpath()
                ctx.fill(rightHead, with: .foreground)

            case .tapered:
                var wedge = Path()
                wedge.move(to: left)
                wedge.addLine(to: CGPoint(x: right.x - 4.5, y: midY - 1.5))
                wedge.addLine(to: CGPoint(x: right.x - 5.2, y: midY - 3.8))
                wedge.addLine(to: right)
                wedge.addLine(to: CGPoint(x: right.x - 5.2, y: midY + 3.8))
                wedge.addLine(to: CGPoint(x: right.x - 4.5, y: midY + 1.5))
                wedge.closeSubpath()
                ctx.fill(wedge, with: .foreground)
            }
        }
    }
}

private struct WhiteboardShareToolbarButton: View {
    @ObservedObject var session: WhiteboardCollaborationSession
    let currentDocumentProvider: () -> AnnotationDocument
    let defaultRoomTitle: String

    @State private var showPopover: Bool = false

    var body: some View {
        Button {
            showPopover.toggle()
        } label: {
            HStack(spacing: 5) {
                switch session.mode {
                case let .hosting(_, pin):
                    Circle()
                        .fill(StudioTheme.emerald)
                        .frame(width: 6.5, height: 6.5)
                    Text("PIN \(pin.spacedDisplay)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .lineLimit(1)
                    if session.connectedPeers.count > 1 {
                        Text("· \(session.connectedPeers.count)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                case .connected:
                    Circle()
                        .fill(StudioTheme.cobalt)
                        .frame(width: 6.5, height: 6.5)
                    Text("Live · \(max(1, session.connectedPeers.count))")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                case .joining:
                    Image(systemName: "lock.shield")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Joining…")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                case .idle, .browsing:
                    Image(systemName: "person.2.wave.2")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Collaborate")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(backgroundFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(borderStroke, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .help("Share Whiteboard with 4-Digit PIN over LAN & Peer-to-Peer Wi-Fi (AWDL)")
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            WhiteboardSharePopoverView(
                session: session,
                currentDocumentProvider: currentDocumentProvider,
                defaultRoomTitle: defaultRoomTitle,
                onDismiss: { showPopover = false }
            )
        }
    }

    private var backgroundFill: Color {
        switch session.mode {
        case .hosting:
            StudioTheme.emerald.opacity(0.24)
        case .connected:
            StudioTheme.cobalt.opacity(0.28)
        case .joining:
            StudioTheme.amber.opacity(0.24)
        case .idle, .browsing:
            Color.white.opacity(0.11)
        }
    }

    private var borderStroke: Color {
        switch session.mode {
        case .hosting:
            StudioTheme.emerald.opacity(0.65)
        case .connected:
            StudioTheme.cobalt.opacity(0.75)
        case .joining:
            StudioTheme.amber.opacity(0.65)
        case .idle, .browsing:
            Color.white.opacity(0.18)
        }
    }
}

private struct CollaborativeRemoteCursorsLayer: View {
    @ObservedObject var session: WhiteboardCollaborationSession
    let metrics: CanvasViewportMetrics

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(session.remoteCursors.values), id: \.peerID) { cursor in
                if let point = cursor.point {
                    let viewPoint = metrics.toViewPoint(point)
                    let tint = cursorColor(hex: cursor.accentHex)
                    HStack(spacing: 4) {
                        Image(systemName: cursor.isDrawing ? "pencil.tip" : "cursorarrow")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(tint)
                            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)

                        Text(cursor.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint, in: Capsule())
                            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    }
                    .offset(x: viewPoint.x, y: viewPoint.y)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func cursorColor(hex: String) -> Color {
        if let managed = ManagedColor(hex: hex, gamut: .sRGB) {
            return StudioTheme.color(from: managed)
        }
        return StudioTheme.amber
    }
}

private struct ConditionalKeyboardShortcutModifier: ViewModifier {
    let key: KeyEquivalent
    let modifiers: EventModifiers
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(key, modifiers: modifiers)
        } else {
            content
        }
    }
}

private extension View {
    func studioKeyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers, enabled: Bool) -> some View {
        modifier(ConditionalKeyboardShortcutModifier(key: key, modifiers: modifiers, enabled: enabled))
    }
}

private extension Double {
    func roundedToQuarter() -> Double {
        (self * 4.0).rounded() / 4.0
    }
}
