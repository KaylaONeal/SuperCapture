import AppKit
import CoreGraphics
import CoreText
import SuperCaptureCore
import SwiftUI

internal struct InlineAnnotationToolDescriptor: Identifiable, Sendable {
    let tool: AnnotationToolKind
    let symbol: String
    let label: String
    let key: String

    var id: AnnotationToolKind { tool }
    var helpText: String { "\(label) (\(key))" }

    static let allTools: [InlineAnnotationToolDescriptor] = [
        InlineAnnotationToolDescriptor(tool: .select, symbol: "cursorarrow", label: "Select & Move", key: "V"),
        InlineAnnotationToolDescriptor(tool: .rectangle, symbol: "rectangle", label: "Rectangle", key: "R"),
        InlineAnnotationToolDescriptor(tool: .ellipse, symbol: "circle", label: "Ellipse", key: "O"),
        InlineAnnotationToolDescriptor(tool: .arrow, symbol: "arrow.up.right", label: "Arrow", key: "A"),
        InlineAnnotationToolDescriptor(tool: .pencil, symbol: "pencil.tip", label: "Pencil", key: "D"),
        InlineAnnotationToolDescriptor(tool: .marker, symbol: "highlighter", label: "Highlighter Marker", key: "H"),
        InlineAnnotationToolDescriptor(tool: .mosaic, symbol: "checkerboard.rectangle", label: "Mosaic Redact", key: "M"),
        InlineAnnotationToolDescriptor(tool: .blur, symbol: "aqi.medium", label: "Gaussian Blur", key: "B"),
        InlineAnnotationToolDescriptor(tool: .spotlight, symbol: "flashlight.on.fill", label: "Spotlight", key: "F"),
        InlineAnnotationToolDescriptor(tool: .text, symbol: "textformat", label: "Text", key: "T"),
        InlineAnnotationToolDescriptor(tool: .counter, symbol: "1.circle", label: "Step Counter", key: "N"),
        InlineAnnotationToolDescriptor(tool: .eraser, symbol: "eraser", label: "Eraser", key: "E")
    ]

    static func tool(forKey key: String) -> AnnotationToolKind? {
        allTools.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame })?.tool
    }

    static func toolUsesColor(_ tool: AnnotationToolKind) -> Bool {
        switch tool {
        case .rectangle, .roundedRectangle, .ellipse, .line, .lineStrip, .arrow, .pencil, .marker, .text, .counter, .magnify:
            true
        case .select, .freeSelect, .mosaic, .blur, .spotlight, .eraser:
            false
        }
    }

    static func contrastingTextColor(for color: ManagedColor) -> ManagedColor {
        let luminance = 0.299 * color.red + 0.587 * color.green + 0.114 * color.blue
        return luminance > 0.62 ? .studioObsidian : .studioAlabaster
    }

    static func measureTextSize(content: String, style: TextStyleSpec) -> DisplaySize {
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

    static func recolorGeometry(_ geometry: AnnotationGeometry, with color: ManagedColor) -> AnnotationGeometry {
        geometry.recolored(with: color)
    }
}

internal enum InlineAnnotationGestureState: Equatable, Sendable {
    case idle
    case drawingShape(start: DisplayPoint, current: DisplayPoint)
    case drawingFreehand(points: [DisplayPoint])
    case movingSelection(ids: Set<UUID>, originPoint: DisplayPoint, delta: DisplayPoint)
}

internal struct InlineTextDraftState: Equatable, Sendable {
    var editingNodeID: UUID?
    var origin: DisplayPoint
    var content: String
    var fontSize: Double
    var isBold: Bool
    var useBackgroundFill: Bool
    var backgroundColor: ManagedColor
}

internal struct InlineAnnotationStyleState: Equatable, Sendable {
    static let curatedSizeIndices: [Int] = [0, 2, 4, 6]
    static let arrowStyleOrder: [ArrowHeadStyle] = [
        .singleFilled,
        .singleOpen,
        .bidirectionalFilled,
        .bidirectionalOpen,
        .tapered
    ]

    var sizeIndex: Int = 2
    var redactionBrushShape: RegionBrushShape = .rectangle
    var markerBrushShape: RegionBrushShape = .freehand
    var shapeFillEnabled: Bool = false
    var arrowHeadStyle: ArrowHeadStyle = .singleFilled
    var textFontSize: Double = 18
    var textIsBold: Bool = true
    var textUseBackground: Bool = false
    var textBackgroundColor: ManagedColor = .studioObsidian

    var activeStrokeWidth: Double {
        let clamped = min(max(sizeIndex, 0), StrokeStyleSpec.penSizePresets.count - 1)
        return StrokeStyleSpec.penSizePresets[clamped]
    }

    func brushShape(for tool: AnnotationToolKind) -> RegionBrushShape {
        switch tool {
        case .marker:
            markerBrushShape
        default:
            redactionBrushShape
        }
    }

    mutating func setBrushShape(_ shape: RegionBrushShape, for tool: AnnotationToolKind) {
        switch tool {
        case .marker:
            markerBrushShape = shape
        default:
            redactionBrushShape = shape
        }
    }

    func effectiveBrushWidth(for tool: AnnotationToolKind) -> Double {
        switch tool {
        case .marker:
            max(12.0, activeStrokeWidth * 2.2)
        case .mosaic, .blur, .eraser:
            max(14.0, activeStrokeWidth * 2.4)
        default:
            activeStrokeWidth
        }
    }

    func strokeStyle(for tool: AnnotationToolKind, palette: ColorPalette) -> StrokeStyleSpec {
        StrokeStyleSpec(
            color: palette.color(for: tool),
            sizeIndex: sizeIndex,
            pattern: .solid
        )
    }

    func constrainedShapeRect(start: DisplayPoint, current: DisplayPoint, shiftHeld: Bool) -> PointRect {
        if shiftHeld {
            return DisplayCoordinateSpace.constrainedRect(anchor: start, current: current, constraint: .square)
        }
        return PointRect(x: start.x, y: start.y, width: current.x - start.x, height: current.y - start.y)
    }

    func constrainedLineEnd(start: DisplayPoint, current: DisplayPoint, shiftHeld: Bool) -> DisplayPoint {
        guard shiftHeld else { return current }
        let dx = current.x - start.x
        let dy = current.y - start.y
        let length = hypot(dx, dy)
        let angle = atan2(dy, dx)
        let snapped = (angle / (Double.pi / 4.0)).rounded() * (Double.pi / 4.0)
        return DisplayPoint(x: start.x + cos(snapped) * length, y: start.y + sin(snapped) * length)
    }

    func makeDraftShapeNode(
        tool: AnnotationToolKind,
        start: DisplayPoint,
        current: DisplayPoint,
        palette: ColorPalette,
        shiftHeld: Bool
    ) -> AnnotationNode? {
        let dragDistance = hypot(current.x - start.x, current.y - start.y)
        guard dragDistance >= 2.0 else { return nil }

        let rect = constrainedShapeRect(start: start, current: current, shiftHeld: shiftHeld)
        let activeColor = palette.color(for: tool)
        let fillColor = shapeFillEnabled ? activeColor.withAlpha(min(0.22, activeColor.alpha * 0.25)) : nil
        let style = strokeStyle(for: tool, palette: palette)
        let region: MaskedRegionGeometry = brushShape(for: tool) == .ellipse ? .ellipse(rect) : .rectangle(rect)

        switch tool {
        case .rectangle:
            return AnnotationNode(geometry: .rectangle(rect: rect, cornerRadius: 0, style: style, fillColor: fillColor))
        case .ellipse:
            return AnnotationNode(geometry: .ellipse(rect: rect, style: style, fillColor: fillColor))
        case .arrow:
            let end = constrainedLineEnd(start: start, current: current, shiftHeld: shiftHeld)
            return AnnotationNode(geometry: .arrow(start: start, end: end, headStyle: arrowHeadStyle, style: style))
        case .marker:
            return AnnotationNode(geometry: .marker(region: region, color: activeColor))
        case .mosaic:
            return AnnotationNode(geometry: .mosaic(region: region, blockSize: max(6.0, activeStrokeWidth * 1.4)))
        case .blur:
            return AnnotationNode(geometry: .blur(region: region, radius: max(4.0, activeStrokeWidth * 1.1)))
        case .spotlight:
            return AnnotationNode(geometry: .spotlight(region: region, dimOpacity: 0.56))
        case .eraser:
            return AnnotationNode(geometry: .eraser(region: region))
        default:
            return nil
        }
    }

    func makeDraftFreehandNode(
        tool: AnnotationToolKind,
        points: [DisplayPoint],
        palette: ColorPalette
    ) -> AnnotationNode? {
        guard !points.isEmpty else { return nil }
        let width = effectiveBrushWidth(for: tool)
        switch tool {
        case .pencil:
            return AnnotationNode(geometry: .pencil(points: points, style: strokeStyle(for: .pencil, palette: palette)))
        case .marker:
            return AnnotationNode(geometry: .marker(region: .stroke(points, width: width), color: palette.color(for: .marker)))
        case .mosaic:
            return AnnotationNode(geometry: .mosaic(region: .stroke(points, width: width), blockSize: max(6.0, activeStrokeWidth * 1.4)))
        case .blur:
            return AnnotationNode(geometry: .blur(region: .stroke(points, width: width), radius: max(4.0, activeStrokeWidth * 1.1)))
        case .eraser:
            return AnnotationNode(geometry: .eraser(region: .stroke(points, width: width)))
        default:
            return nil
        }
    }
}

internal struct InlineAnnotationLiveOverlayCanvas: View {
    let document: AnnotationDocument?
    let activeTool: AnnotationToolKind?
    let gestureState: InlineAnnotationGestureState
    let selectedNodeIDs: Set<UUID>
    let styleState: InlineAnnotationStyleState
    let palette: ColorPalette
    let shiftHeld: Bool

    var body: some View {
        Canvas { context, _ in
            if let document, !selectedNodeIDs.isEmpty {
                drawSelectionHandles(in: &context, document: document)
            }
            if let activeTool {
                drawLiveGesturePreview(in: &context, tool: activeTool)
            }
        }
    }

    private func drawSelectionHandles(in context: inout GraphicsContext, document: AnnotationDocument) {
        let moveDelta: DisplayPoint = {
            if case let .movingSelection(_, _, delta) = gestureState {
                return delta
            }
            return .zero
        }()

        for node in document.orderedNodes where selectedNodeIDs.contains(node.id) {
            let rawBounds = node.geometry.boundingRect
            let rect = CGRect(
                x: rawBounds.origin.x + moveDelta.x,
                y: rawBounds.origin.y + moveDelta.y,
                width: rawBounds.size.width,
                height: rawBounds.size.height
            ).insetBy(dx: -4, dy: -4)

            context.stroke(Path(roundedRect: rect, cornerRadius: 3), with: .color(StudioTheme.cobalt), lineWidth: 1.5)

            let corners: [CGPoint] = [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY)
            ]
            for pt in corners {
                let handle = CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)
                context.fill(Path(handle), with: .color(.white))
                context.stroke(Path(handle), with: .color(StudioTheme.cobalt), lineWidth: 1.25)
            }
        }
    }

    private func drawLiveGesturePreview(in context: inout GraphicsContext, tool: AnnotationToolKind) {
        switch gestureState {
        case let .drawingShape(start, current):
            let rect = styleState.constrainedShapeRect(start: start, current: current, shiftHeld: shiftHeld).cgRect
            let activeManaged = palette.color(for: tool)
            let activeColor = StudioTheme.color(from: activeManaged)
            let lineWidth = CGFloat(styleState.activeStrokeWidth)

            switch tool {
            case .rectangle:
                if styleState.shapeFillEnabled {
                    let fill = StudioTheme.color(from: activeManaged.withAlpha(min(0.22, activeManaged.alpha * 0.25)))
                    context.fill(Path(rect), with: .color(fill))
                }
                context.stroke(
                    Path(rect),
                    with: .color(activeColor),
                    style: SwiftUI.StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .miter)
                )

            case .ellipse:
                let path = Path(ellipseIn: rect)
                if styleState.shapeFillEnabled {
                    let fill = StudioTheme.color(from: activeManaged.withAlpha(min(0.22, activeManaged.alpha * 0.25)))
                    context.fill(path, with: .color(fill))
                }
                context.stroke(
                    path,
                    with: .color(activeColor),
                    style: SwiftUI.StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )

            case .arrow:
                let end = styleState.constrainedLineEnd(start: start, current: current, shiftHeld: shiftHeld)
                drawArrowPreview(
                    in: &context,
                    start: start,
                    end: end,
                    headStyle: styleState.arrowHeadStyle,
                    lineWidth: styleState.activeStrokeWidth,
                    color: activeColor
                )

            case .marker:
                let path = styleState.brushShape(for: .marker) == .ellipse ? Path(ellipseIn: rect) : Path(rect)
                context.fill(path, with: .color(activeColor))

            case .mosaic, .blur:
                let path = styleState.brushShape(for: tool) == .ellipse ? Path(ellipseIn: rect) : Path(rect)
                context.fill(path, with: .color(StudioTheme.amber.opacity(0.16)))
                context.stroke(
                    path,
                    with: .color(StudioTheme.amber),
                    style: SwiftUI.StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )

            case .spotlight:
                let path = styleState.brushShape(for: .spotlight) == .ellipse ? Path(ellipseIn: rect) : Path(rect)
                context.fill(path, with: .color(Color.white.opacity(0.10)))
                context.stroke(
                    path,
                    with: .color(StudioTheme.amber),
                    style: SwiftUI.StrokeStyle(lineWidth: 1.75, dash: [6, 4])
                )

            case .eraser:
                let path = styleState.brushShape(for: .eraser) == .ellipse ? Path(ellipseIn: rect) : Path(rect)
                context.fill(path, with: .color(Color.white.opacity(0.14)))
                context.stroke(
                    path,
                    with: .color(Color.white.opacity(0.86)),
                    style: SwiftUI.StrokeStyle(lineWidth: 1.4, dash: [4, 3])
                )

            default:
                break
            }

        case let .drawingFreehand(points):
            guard !points.isEmpty else { return }
            let path = freehandPath(points: points, smoothed: tool == .pencil)
            let activeManaged = palette.color(for: tool)
            let activeColor = StudioTheme.color(from: activeManaged)

            switch tool {
            case .pencil:
                let width = CGFloat(styleState.activeStrokeWidth)
                if points.count == 1 {
                    let pt = points[0].cgPoint
                    let r = width / 2
                    context.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: width, height: width)), with: .color(activeColor))
                } else {
                    context.stroke(
                        path,
                        with: .color(activeColor),
                        style: SwiftUI.StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                }

            case .marker:
                let width = CGFloat(styleState.effectiveBrushWidth(for: .marker))
                context.drawLayer { layer in
                    layer.opacity = activeManaged.alpha
                    let solidColor = StudioTheme.color(from: activeManaged.withAlpha(1.0))
                    if points.count == 1 {
                        let pt = points[0].cgPoint
                        let r = width / 2
                        layer.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: width, height: width)), with: .color(solidColor))
                    } else {
                        layer.stroke(
                            path,
                            with: .color(solidColor),
                            style: SwiftUI.StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                        )
                    }
                }

            case .mosaic, .blur:
                let width = CGFloat(styleState.effectiveBrushWidth(for: tool))
                if points.count == 1 {
                    let pt = points[0].cgPoint
                    let r = width / 2
                    let dot = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: width, height: width))
                    context.fill(dot, with: .color(StudioTheme.amber.opacity(0.32)))
                    context.stroke(dot, with: .color(StudioTheme.amber), style: SwiftUI.StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                } else {
                    context.stroke(
                        path,
                        with: .color(StudioTheme.amber.opacity(0.38)),
                        style: SwiftUI.StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                    context.stroke(
                        path,
                        with: .color(StudioTheme.amber),
                        style: SwiftUI.StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4])
                    )
                }

            case .eraser:
                let width = CGFloat(styleState.effectiveBrushWidth(for: .eraser))
                if points.count == 1 {
                    let pt = points[0].cgPoint
                    let r = width / 2
                    let dot = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: width, height: width))
                    context.fill(dot, with: .color(Color.white.opacity(0.24)))
                    context.stroke(dot, with: .color(Color.white.opacity(0.85)), style: SwiftUI.StrokeStyle(lineWidth: 1.25, dash: [4, 3]))
                } else {
                    context.stroke(
                        path,
                        with: .color(Color.white.opacity(0.34)),
                        style: SwiftUI.StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                }

            default:
                break
            }

        case .idle, .movingSelection:
            break
        }
    }

    private func freehandPath(points: [DisplayPoint], smoothed: Bool) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first.cgPoint)
        if smoothed && points.count >= 3 {
            for index in 1..<(points.count - 1) {
                let current = points[index].cgPoint
                let next = points[index + 1].cgPoint
                let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
                path.addQuadCurve(to: mid, control: current)
            }
            if let last = points.last {
                path.addLine(to: last.cgPoint)
            }
        } else {
            for pt in points.dropFirst() {
                path.addLine(to: pt.cgPoint)
            }
        }
        return path
    }

    private func drawArrowPreview(
        in context: inout GraphicsContext,
        start: DisplayPoint,
        end: DisplayPoint,
        headStyle: ArrowHeadStyle,
        lineWidth: Double,
        color: Color
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.001 else { return }

        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux
        let headLen = min(length * 0.45, max(12.0, lineWidth * 3.8))
        let headHalfW = headLen * 0.48
        let strokeStyle = SwiftUI.StrokeStyle(lineWidth: CGFloat(lineWidth), lineCap: .round, lineJoin: .round)

        func openHead(tip: DisplayPoint, dirX: Double, dirY: Double, perpX: Double, perpY: Double) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: tip.x - dirX * headLen + perpX * headHalfW, y: tip.y - dirY * headLen + perpY * headHalfW))
            p.addLine(to: tip.cgPoint)
            p.addLine(to: CGPoint(x: tip.x - dirX * headLen - perpX * headHalfW, y: tip.y - dirY * headLen - perpY * headHalfW))
            return p
        }

        func filledHead(tip: DisplayPoint, dirX: Double, dirY: Double, perpX: Double, perpY: Double) -> Path {
            var p = Path()
            p.move(to: tip.cgPoint)
            p.addLine(to: CGPoint(x: tip.x - dirX * headLen + perpX * headHalfW, y: tip.y - dirY * headLen + perpY * headHalfW))
            p.addLine(to: CGPoint(x: tip.x - dirX * headLen - perpX * headHalfW, y: tip.y - dirY * headLen - perpY * headHalfW))
            p.closeSubpath()
            return p
        }

        switch headStyle {
        case .singleOpen:
            var shaft = Path()
            shaft.move(to: start.cgPoint)
            shaft.addLine(to: end.cgPoint)
            context.stroke(shaft, with: .color(color), style: strokeStyle)
            context.stroke(openHead(tip: end, dirX: ux, dirY: uy, perpX: px, perpY: py), with: .color(color), style: strokeStyle)

        case .singleFilled:
            var shaft = Path()
            shaft.move(to: start.cgPoint)
            shaft.addLine(to: CGPoint(x: end.x - ux * headLen * 0.72, y: end.y - uy * headLen * 0.72))
            context.stroke(shaft, with: .color(color), style: strokeStyle)
            context.fill(filledHead(tip: end, dirX: ux, dirY: uy, perpX: px, perpY: py), with: .color(color))

        case .bidirectionalOpen:
            var shaft = Path()
            shaft.move(to: start.cgPoint)
            shaft.addLine(to: end.cgPoint)
            context.stroke(shaft, with: .color(color), style: strokeStyle)
            context.stroke(openHead(tip: end, dirX: ux, dirY: uy, perpX: px, perpY: py), with: .color(color), style: strokeStyle)
            context.stroke(openHead(tip: start, dirX: -ux, dirY: -uy, perpX: -px, perpY: -py), with: .color(color), style: strokeStyle)

        case .bidirectionalFilled:
            var shaft = Path()
            shaft.move(to: CGPoint(x: start.x + ux * headLen * 0.72, y: start.y + uy * headLen * 0.72))
            shaft.addLine(to: CGPoint(x: end.x - ux * headLen * 0.72, y: end.y - uy * headLen * 0.72))
            context.stroke(shaft, with: .color(color), style: strokeStyle)
            context.fill(filledHead(tip: end, dirX: ux, dirY: uy, perpX: px, perpY: py), with: .color(color))
            context.fill(filledHead(tip: start, dirX: -ux, dirY: -uy, perpX: -px, perpY: -py), with: .color(color))

        case .tapered:
            let tailW = max(1.0, lineWidth * 0.25)
            let neckW = max(2.5, lineWidth * 0.75)
            let wingW = max(headHalfW, neckW * 2.1)
            let neckX = end.x - ux * headLen
            let neckY = end.y - uy * headLen
            var wedge = Path()
            wedge.move(to: CGPoint(x: start.x + px * tailW, y: start.y + py * tailW))
            wedge.addLine(to: CGPoint(x: neckX + px * neckW, y: neckY + py * neckW))
            wedge.addLine(to: CGPoint(x: neckX + px * wingW, y: neckY + py * wingW))
            wedge.addLine(to: end.cgPoint)
            wedge.addLine(to: CGPoint(x: neckX - px * wingW, y: neckY - py * wingW))
            wedge.addLine(to: CGPoint(x: neckX - px * neckW, y: neckY - py * neckW))
            wedge.addLine(to: CGPoint(x: start.x - px * tailW, y: start.y - py * tailW))
            wedge.closeSubpath()
            context.fill(wedge, with: .color(color))
        }
    }
}

internal struct CaptureActionBarSizePreferenceKey: PreferenceKey {
    static let defaultValue = CGSize(width: 716, height: 36)

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0 && next.height > 0 {
            value = next
        }
    }
}

internal struct CaptureInlineOptionsBarSizePreferenceKey: PreferenceKey {
    static let defaultValue = CGSize(width: 340, height: 34)

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0 && next.height > 0 {
            value = next
        }
    }
}

internal struct CaptureSelectionActionBarView: View {
    nonisolated static let defaultBarSize = CaptureActionBarSizePreferenceKey.defaultValue

    private static let allUtilityActions: [(symbol: String, help: String, action: CaptureOverlayCompletionAction)] = [
        ("macwindow.badge.plus", "Open in Annotation Studio (⌘E)", .annotate(initialTool: nil)),
        ("pin.fill", "Pin to Screen (⌘P)", .pin),
        ("text.viewfinder", "Extract Text / OCR (⌘O)", .ocr),
        ("qrcode.viewfinder", "Decode QR / Barcode", .qr),
        ("square.and.arrow.down", "Save As… (⌘S)", .save),
        ("doc.on.doc", "Copy Image (⌘C)", .copy)
    ]

    private var visibleUtilityActions: [(symbol: String, help: String, action: CaptureOverlayCompletionAction)] {
        Self.allUtilityActions.filter { $0.action != defaultAction }
    }

    let activeTool: AnnotationToolKind?
    let canUndo: Bool
    let canRedo: Bool
    let isAutoRedacting: Bool
    let defaultAction: CaptureOverlayCompletionAction
    let onToggleTool: (AnnotationToolKind) -> Void
    let onAutoRedact: (() -> Void)?
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onSelectAction: (CaptureOverlayCompletionAction) -> Void
    let onCancel: () -> Void

    init(
        activeTool: AnnotationToolKind?,
        canUndo: Bool,
        canRedo: Bool,
        isAutoRedacting: Bool = false,
        defaultAction: CaptureOverlayCompletionAction,
        onToggleTool: @escaping (AnnotationToolKind) -> Void,
        onAutoRedact: (() -> Void)? = nil,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onSelectAction: @escaping (CaptureOverlayCompletionAction) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.activeTool = activeTool
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.isAutoRedacting = isAutoRedacting
        self.defaultAction = defaultAction
        self.onToggleTool = onToggleTool
        self.onAutoRedact = onAutoRedact
        self.onUndo = onUndo
        self.onRedo = onRedo
        self.onSelectAction = onSelectAction
        self.onCancel = onCancel
    }

    var body: some View {
        HStack(spacing: 5) {
            HStack(spacing: 2) {
                ForEach(InlineAnnotationToolDescriptor.allTools) { item in
                    StudioDarkroomIconButton(
                        symbol: item.symbol,
                        help: item.helpText,
                        isActive: activeTool == item.tool,
                        activeTint: StudioTheme.cobalt,
                        size: 26
                    ) {
                        onToggleTool(item.tool)
                    }
                }

                if let onAutoRedact {
                    StudioDarkroomIconButton(
                        symbol: "wand.and.stars",
                        help: "Smart Auto-Redact PII & Keys",
                        isActive: isAutoRedacting,
                        isDisabled: isAutoRedacting,
                        activeTint: StudioTheme.amber,
                        size: 26,
                        action: onAutoRedact
                    )
                }
            }

            barDivider

            HStack(spacing: 2) {
                StudioDarkroomIconButton(
                    symbol: "arrow.uturn.backward",
                    help: "Undo (⌘Z)",
                    isDisabled: !canUndo,
                    size: 26,
                    action: onUndo
                )

                StudioDarkroomIconButton(
                    symbol: "arrow.uturn.forward",
                    help: "Redo (⇧⌘Z)",
                    isDisabled: !canRedo,
                    size: 26,
                    action: onRedo
                )
            }

            barDivider

            HStack(spacing: 2) {
                ForEach(visibleUtilityActions, id: \.symbol) { item in
                    StudioDarkroomIconButton(
                        symbol: item.symbol,
                        help: item.help,
                        size: 26
                    ) {
                        onSelectAction(item.action)
                    }
                }
            }

            barDivider

            HStack(spacing: 4) {
                StudioDarkroomIconButton(
                    symbol: "xmark",
                    help: "Cancel (Esc)",
                    size: 26,
                    action: onCancel
                )

                CaptureActionPrimaryButton(
                    title: defaultAction.confirmTitle,
                    help: "Confirm \(defaultAction.confirmTitle) (Return)"
                ) {
                    onSelectAction(defaultAction)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .fixedSize()
        .studioFloatingChrome(cornerRadius: 11, darkroomBacked: true)
        .shadow(color: .black.opacity(0.44), radius: 16, y: 6)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: CaptureActionBarSizePreferenceKey.self, value: proxy.size)
            }
        )
    }

    private var barDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 18)
    }
}

internal struct CaptureActionPrimaryButton: View {
    let title: String
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                KeycapBadge("↵", onDarkSurface: true)
            }
            .foregroundStyle(.white)
            .padding(.leading, 9)
            .padding(.trailing, 5)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(StudioTheme.cobalt)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(isHovered ? 0.14 : 0))
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.10)) {
                isHovered = hovering
            }
        }
        .help(help)
        .accessibilityLabel("\(title) — \(help)")
    }
}

internal struct CaptureInlineOptionsBarView: View {
    nonisolated static let defaultBarSize = CaptureInlineOptionsBarSizePreferenceKey.defaultValue

    let activeTool: AnnotationToolKind
    @Binding var styleState: InlineAnnotationStyleState
    @Binding var palette: ColorPalette
    let selectedNodeIDs: Set<UUID>
    let singleSelectedNode: AnnotationNode?
    let totalEditCount: Int
    let nextCounterNumber: Int
    let onRecolorSelection: (ManagedColor) -> Void
    let onEditSelectedText: (AnnotationNode) -> Void
    let onDeleteSelection: () -> Void
    let onSyncTextDraftStyle: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            if activeTool == .select {
                selectControls
            } else {
                drawingToolControls
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .fixedSize()
        .studioFloatingChrome(cornerRadius: 10, darkroomBacked: true)
        .shadow(color: .black.opacity(0.38), radius: 14, y: 5)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: CaptureInlineOptionsBarSizePreferenceKey.self, value: proxy.size)
            }
        )
    }

    @ViewBuilder
    private var selectControls: some View {
        if selectedNodeIDs.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "cursorarrow")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.68))
                Text(
                    totalEditCount == 0
                        ? "Select & Move · Draw with R, A, M, T"
                        : "\(totalEditCount) \(totalEditCount == 1 ? "edit" : "edits") · Click to select & drag"
                )
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.76))
                .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .frame(height: 24)
        } else {
            Text("\(selectedNodeIDs.count) selected")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 2)

            if let single = singleSelectedNode, case .text = single.geometry {
                optionsDivider
                Button {
                    onEditSelectedText(single)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "textformat")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Edit Text")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Edit Selected Text")
                .accessibilityLabel("Edit Selected Text")
            }

            if let single = singleSelectedNode, InlineAnnotationToolDescriptor.toolUsesColor(single.geometry.toolKind) {
                optionsDivider
                DraggableColorSwatchStrip(
                    palette: $palette,
                    activeTool: single.geometry.toolKind,
                    onDarkSurface: true
                ) { color in
                    onRecolorSelection(color)
                }
            }

            optionsDivider

            Button(action: onDeleteSelection) {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Delete")
                        .font(.system(size: 11, weight: .semibold))
                    KeycapBadge("⌫", onDarkSurface: true)
                }
                .foregroundStyle(.white)
                .padding(.leading, 8)
                .padding(.trailing, 4)
                .frame(height: 24)
                .background(StudioTheme.crimson.opacity(0.88), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Delete Selected (⌫)")
            .accessibilityLabel("Delete Selected")
        }
    }

    @ViewBuilder
    private var drawingToolControls: some View {
        if activeTool != .text && activeTool != .spotlight {
            sizePresetStrip
        }

        if activeTool == .mosaic || activeTool == .blur || activeTool == .marker || activeTool == .eraser || activeTool == .spotlight {
            if activeTool != .spotlight {
                optionsDivider
            }
            brushShapeStrip
        }

        if activeTool == .rectangle || activeTool == .ellipse {
            optionsDivider
            Button {
                styleState.shapeFillEnabled.toggle()
            } label: {
                Text(styleState.shapeFillEnabled ? "Tinted Fill" : "Stroke Only")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(styleState.shapeFillEnabled ? .white : .white.opacity(0.82))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(styleState.shapeFillEnabled ? StudioTheme.cobalt : Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .help("Toggle Tinted Fill / Stroke Only")
            .accessibilityLabel("Toggle Tinted Fill or Stroke Only")
        }

        if activeTool == .arrow {
            optionsDivider
            arrowStyleStrip
        }

        if activeTool == .text {
            textStyleStrip
        }

        if activeTool == .counter {
            optionsDivider
            Text("#\(nextCounterNumber)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.84))
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .help("Next Step Counter Number")
        }

        if InlineAnnotationToolDescriptor.toolUsesColor(activeTool) {
            optionsDivider
            DraggableColorSwatchStrip(
                palette: $palette,
                activeTool: activeTool,
                onDarkSurface: true
            ) { _ in }
        }
    }

    private var sizePresetStrip: some View {
        HStack(spacing: 3) {
            ForEach(InlineAnnotationStyleState.curatedSizeIndices, id: \.self) { index in
                let width = StrokeStyleSpec.penSizePresets[index]
                let isSelected = styleState.sizeIndex == index
                let dotDiameter: CGFloat = {
                    switch index {
                    case 0: 4.0
                    case 2: 6.5
                    case 4: 9.5
                    default: 12.0
                    }
                }()
                Button {
                    styleState.sizeIndex = index
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? StudioTheme.cobalt : Color.white.opacity(0.08))
                            .frame(width: 24, height: 24)
                        Circle()
                            .fill(isSelected ? Color.white : Color.white.opacity(0.84))
                            .frame(width: dotDiameter, height: dotDiameter)
                    }
                }
                .buttonStyle(.plain)
                .help("\(sizeTooltipPrefix) \(String(format: "%.1f", width)) pt")
                .accessibilityLabel("\(sizeTooltipPrefix) \(String(format: "%.1f", width)) points")
            }
        }
    }

    private var sizeTooltipPrefix: String {
        switch activeTool {
        case .mosaic: "Mosaic block size"
        case .blur: "Blur radius"
        case .marker: "Marker brush size"
        case .eraser: "Eraser brush size"
        case .counter: "Counter badge size"
        default: "Stroke size"
        }
    }

    private var brushShapeStrip: some View {
        let rawShape = styleState.brushShape(for: activeTool)
        let currentShape: RegionBrushShape = (activeTool == .spotlight && rawShape == .freehand) ? .rectangle : rawShape
        let options: [(RegionBrushShape, String, String)] = activeTool == .spotlight
            ? [
                (.rectangle, "rectangle", "Rect"),
                (.ellipse, "circle", "Oval")
            ]
            : [
                (.rectangle, "rectangle", "Rect"),
                (.ellipse, "circle", "Oval"),
                (.freehand, "scribble.variable", "Free")
            ]
        return HStack(spacing: 3) {
            ForEach(options, id: \.0) { shape, symbol, label in
                let isSelected = currentShape == shape
                Button {
                    styleState.setBrushShape(shape, for: activeTool)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: symbol)
                            .font(.system(size: 10.5, weight: .medium))
                        Text(label)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.78))
                    .padding(.horizontal, 7)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? StudioTheme.cobalt : Color.white.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .help("\(label) Brush Shape")
                .accessibilityLabel("\(label) Brush Shape")
            }
        }
    }

    private var arrowStyleStrip: some View {
        HStack(spacing: 3) {
            ForEach(InlineAnnotationStyleState.arrowStyleOrder, id: \.self) { style in
                let isSelected = styleState.arrowHeadStyle == style
                Button {
                    styleState.arrowHeadStyle = style
                } label: {
                    InlineArrowHeadGlyph(style: style)
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.84))
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? StudioTheme.cobalt : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help(arrowStyleHelp(style))
                .accessibilityLabel(arrowStyleHelp(style))
            }
        }
    }

    private var textStyleStrip: some View {
        HStack(spacing: 4) {
            HStack(spacing: 2) {
                Button {
                    styleState.textFontSize = max(10, styleState.textFontSize - 2)
                    onSyncTextDraftStyle()
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(width: 22, height: 24)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Decrease Font Size")
                .accessibilityLabel("Decrease Font Size")

                Text("\(Int(styleState.textFontSize)) pt")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(minWidth: 38)

                Button {
                    styleState.textFontSize = min(96, styleState.textFontSize + 2)
                    onSyncTextDraftStyle()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(width: 22, height: 24)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Increase Font Size")
                .accessibilityLabel("Increase Font Size")
            }

            Button {
                styleState.textIsBold.toggle()
                onSyncTextDraftStyle()
            } label: {
                Image(systemName: "bold")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(styleState.textIsBold ? .white : .white.opacity(0.76))
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(styleState.textIsBold ? StudioTheme.cobalt : Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .help("Toggle Bold Text")
            .accessibilityLabel("Toggle Bold Text")

            Button {
                styleState.textUseBackground.toggle()
                onSyncTextDraftStyle()
            } label: {
                Text("Fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(styleState.textUseBackground ? .white : .white.opacity(0.78))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(styleState.textUseBackground ? StudioTheme.cobalt : Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .help("Toggle Text Background Pill")
            .accessibilityLabel("Toggle Text Background Pill")
        }
    }

    private var optionsDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 16)
    }

    private func arrowStyleHelp(_ style: ArrowHeadStyle) -> String {
        switch style {
        case .singleOpen: "Open Single Arrow"
        case .singleFilled: "Filled Single Arrow"
        case .bidirectionalOpen: "Open Bidirectional Arrow"
        case .bidirectionalFilled: "Filled Bidirectional Arrow"
        case .tapered: "Tapered Precision Arrow"
        }
    }
}

internal struct InlineCaptureTextEditorView: View {
    @Binding var draft: InlineTextDraftState
    let onStyleChanged: (Double, Bool, Bool, ManagedColor) -> Void
    let onCancel: () -> Void
    let onCommit: () -> Void

    @FocusState private var isFocused: Bool

    private static let bgSwatches: [ManagedColor] = [
        .studioObsidian,
        .studioAlabaster,
        .studioCobalt,
        .studioAmber,
        .studioCrimson,
        .studioEmerald
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $draft.content)
                .font(.system(size: 13, weight: draft.isBold ? .semibold : .regular))
                .foregroundStyle(.white)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 58)
                .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(StudioTheme.cobalt.opacity(0.72), lineWidth: 1)
                )
                .focused($isFocused)
                .onAppear {
                    isFocused = true
                }

            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    Button {
                        draft.fontSize = max(10, draft.fontSize - 2)
                        syncStyle()
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .frame(width: 20, height: 22)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Decrease Font Size")

                    Text("\(Int(draft.fontSize)) pt")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 36)

                    Button {
                        draft.fontSize = min(96, draft.fontSize + 2)
                        syncStyle()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .frame(width: 20, height: 22)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Increase Font Size")
                }

                Button {
                    draft.isBold.toggle()
                    syncStyle()
                } label: {
                    Image(systemName: "bold")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(draft.isBold ? .white : .white.opacity(0.76))
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(draft.isBold ? StudioTheme.cobalt : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("Toggle Bold")

                Button {
                    draft.useBackgroundFill.toggle()
                    syncStyle()
                } label: {
                    Text("Fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(draft.useBackgroundFill ? .white : .white.opacity(0.78))
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(draft.useBackgroundFill ? StudioTheme.cobalt : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("Toggle Text Background Pill")

                Spacer(minLength: 0)
            }

            if draft.useBackgroundFill {
                HStack(spacing: 6) {
                    ForEach(Self.bgSwatches, id: \.hexWithAlphaString) { swatch in
                        let isSelected = draft.backgroundColor.hexWithAlphaString == swatch.hexWithAlphaString
                        Button {
                            draft.backgroundColor = swatch
                            syncStyle()
                        } label: {
                            Circle()
                                .fill(StudioTheme.color(from: swatch))
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            isSelected ? Color.white : Color.white.opacity(0.32),
                                            lineWidth: isSelected ? 1.8 : 0.8
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .help("Pill background \(swatch.hexString)")
                    }
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 8) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .help("Cancel Text (Esc)")

                Spacer()

                Button(action: onCommit) {
                    HStack(spacing: 4) {
                        Text("Apply")
                            .font(.system(size: 11.5, weight: .semibold))
                        KeycapBadge("⌘↵", onDarkSurface: true)
                    }
                    .foregroundStyle(.white)
                    .padding(.leading, 9)
                    .padding(.trailing, 4)
                    .frame(height: 24)
                    .background(StudioTheme.cobalt, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Apply Text (⌘Return)")
            }
        }
        .padding(10)
        .frame(width: 268)
        .studioFloatingChrome(cornerRadius: 12, darkroomBacked: true)
        .shadow(color: .black.opacity(0.50), radius: 18, y: 8)
        .environment(\.colorScheme, .dark)
    }

    private func syncStyle() {
        onStyleChanged(draft.fontSize, draft.isBold, draft.useBackgroundFill, draft.backgroundColor)
    }
}

internal struct InlineArrowHeadGlyph: View {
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

#if DEBUG
public struct CaptureOverlayInlineAuditPreview: View {
    private let renderedSelectionImage: CGImage?
    private let selectionSize = CGSize(width: 620, height: 296)

    @State private var measuredPrimarySize: CGSize = CaptureSelectionActionBarView.defaultBarSize
    @State private var measuredOptionsSize: CGSize = CaptureInlineOptionsBarView.defaultBarSize
    @State private var styleState = InlineAnnotationStyleState()
    @State private var palette = ColorPalette()

    public init(renderer: CanvasRenderer = CanvasRenderer()) {
        self.renderedSelectionImage = Self.makeRenderedInlineSample(
            renderer: renderer,
            size: DisplaySize(width: 620, height: 296)
        )
    }

    public var body: some View {
        GeometryReader { proxy in
            let canvasSize = proxy.size
            let selectionRect = CGRect(
                x: ((canvasSize.width - selectionSize.width) / 2).rounded(),
                y: max(58, ((canvasSize.height - selectionSize.height) / 2 - 36).rounded()),
                width: selectionSize.width,
                height: selectionSize.height
            )
            let layout = CaptureInlineToolbarLayout.compute(
                selectionRect: PointRect(selectionRect),
                primaryBarSize: DisplaySize(measuredPrimarySize),
                optionsBarSize: DisplaySize(measuredOptionsSize),
                canvasSize: DisplaySize(canvasSize),
                stackSpacing: 6,
                reservedBottomHeight: 16
            )

            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.11, blue: 0.17),
                        Color(red: 0.05, green: 0.07, blue: 0.11)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let renderedSelectionImage {
                    Image(decorative: renderedSelectionImage, scale: 2.0)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: selectionRect.width, height: selectionRect.height)
                        .position(x: selectionRect.midX, y: selectionRect.midY)
                        .clipped()
                }

                Canvas { context, size in
                    let fullRect = CGRect(origin: .zero, size: size)
                    var dimPath = Path()
                    dimPath.addRect(fullRect)
                    dimPath.addRect(selectionRect)
                    context.fill(dimPath, with: .color(Color.black.opacity(0.48)), style: FillStyle(eoFill: true))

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
                    Text("Mosaic Redact · 3 edits")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(StudioTheme.amber)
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
                    x: min(max(selectionRect.minX + 124, 124), max(124, canvasSize.width - 130)),
                    y: max(22, selectionRect.minY - 18)
                )

                StudioGlassGroup(spacing: 6) {
                    ZStack {
                        CaptureSelectionActionBarView(
                            activeTool: .mosaic,
                            canUndo: true,
                            canRedo: false,
                            defaultAction: .copy,
                            onToggleTool: { _ in },
                            onUndo: {},
                            onRedo: {},
                            onSelectAction: { _ in },
                            onCancel: {}
                        )
                        .onPreferenceChange(CaptureActionBarSizePreferenceKey.self) { newSize in
                            if abs(newSize.width - measuredPrimarySize.width) > 0.5
                                || abs(newSize.height - measuredPrimarySize.height) > 0.5 {
                                measuredPrimarySize = newSize
                            }
                        }
                        .position(x: layout.primaryCenter.x, y: layout.primaryCenter.y)

                        if let optionsCenter = layout.optionsCenter {
                            CaptureInlineOptionsBarView(
                                activeTool: .mosaic,
                                styleState: $styleState,
                                palette: $palette,
                                selectedNodeIDs: [],
                                singleSelectedNode: nil,
                                totalEditCount: 3,
                                nextCounterNumber: 2,
                                onRecolorSelection: { _ in },
                                onEditSelectedText: { _ in },
                                onDeleteSelection: {},
                                onSyncTextDraftStyle: {}
                            )
                            .onPreferenceChange(CaptureInlineOptionsBarSizePreferenceKey.self) { newSize in
                                if abs(newSize.width - measuredOptionsSize.width) > 0.5
                                    || abs(newSize.height - measuredOptionsSize.height) > 0.5 {
                                    measuredOptionsSize = newSize
                                }
                            }
                            .position(x: optionsCenter.x, y: optionsCenter.y)
                        }
                    }
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
        }
        .background(StudioTheme.obsidianSurface)
    }

    private static func makeRenderedInlineSample(renderer: CanvasRenderer, size: DisplaySize) -> CGImage? {
        var baseDoc = AnnotationDocument(
            logicalSize: size,
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: CaptureSourceMetadata(captureKind: .whiteboard, sourceRect: PointRect(origin: .zero, size: size)),
            presentation: CanvasPresentation(whiteboardMode: .opaque(ManagedColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1, gamut: .displayP3)))
        )

        baseDoc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 22, y: 20, width: 576, height: 256),
            cornerRadius: 10,
            style: StrokeStyleSpec(color: ManagedColor(red: 0.24, green: 0.29, blue: 0.37, alpha: 0.85, gamut: .displayP3), sizeIndex: 0),
            fillColor: ManagedColor(red: 0.13, green: 0.15, blue: 0.20, alpha: 1, gamut: .displayP3)
        )))

        baseDoc.nodes.append(AnnotationNode(geometry: .text(
            origin: DisplayPoint(x: 42, y: 38),
            content: "Production Deployment Credentials",
            style: TextStyleSpec(fontSize: 15, isBold: true, textColor: .studioAlabaster),
            measuredSize: DisplaySize(width: 280, height: 22)
        )))

        baseDoc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 42, y: 76, width: 536, height: 52),
            cornerRadius: 8,
            style: StrokeStyleSpec(color: ManagedColor(red: 0.25, green: 0.30, blue: 0.38, alpha: 0.7, gamut: .displayP3), sizeIndex: 0),
            fillColor: ManagedColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 1, gamut: .displayP3)
        )))

        baseDoc.nodes.append(AnnotationNode(geometry: .text(
            origin: DisplayPoint(x: 56, y: 92),
            content: "API_TOKEN = sk_live_98472A9F_REDACTED_DEMO_SECRET",
            style: TextStyleSpec(fontSize: 13, isBold: true, textColor: .studioEmerald),
            measuredSize: DisplaySize(width: 480, height: 20)
        )))

        baseDoc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 42, y: 146, width: 252, height: 108),
            cornerRadius: 8,
            style: StrokeStyleSpec(color: ManagedColor(red: 0.22, green: 0.27, blue: 0.35, alpha: 0.65, gamut: .displayP3), sizeIndex: 0),
            fillColor: ManagedColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 1, gamut: .displayP3)
        )))

        baseDoc.nodes.append(AnnotationNode(geometry: .text(
            origin: DisplayPoint(x: 56, y: 162),
            content: "Region: us-west-2\nStatus: Healthy\nLatency: 14 ms",
            style: TextStyleSpec(fontSize: 13, isBold: false, textColor: .studioAlabaster),
            measuredSize: DisplaySize(width: 210, height: 68)
        )))

        baseDoc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 314, y: 146, width: 264, height: 108),
            cornerRadius: 8,
            style: StrokeStyleSpec(color: ManagedColor(red: 0.22, green: 0.27, blue: 0.35, alpha: 0.65, gamut: .displayP3), sizeIndex: 0),
            fillColor: ManagedColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 1, gamut: .displayP3)
        )))

        baseDoc.nodes.append(AnnotationNode(geometry: .text(
            origin: DisplayPoint(x: 330, y: 162),
            content: "Build: 1.0.0 (2)\nGamut: Display P3\nSandbox: Verified",
            style: TextStyleSpec(fontSize: 13, isBold: false, textColor: .studioCobalt),
            measuredSize: DisplaySize(width: 210, height: 68)
        )))

        guard let baseImage = try? renderer.render(baseImage: nil, document: baseDoc, forExport: false) else {
            return nil
        }

        var inlineDoc = AnnotationDocument(
            logicalSize: size,
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: CaptureSourceMetadata(captureKind: .region, sourceRect: PointRect(origin: .zero, size: size))
        )

        inlineDoc.nodes.append(AnnotationNode(geometry: .mosaic(
            region: .rectangle(PointRect(x: 146, y: 83, width: 422, height: 38)),
            blockSize: 9.0
        )))

        inlineDoc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 308, y: 140, width: 276, height: 120),
            cornerRadius: 0,
            style: StrokeStyleSpec(color: .studioCrimson, sizeIndex: 2, pattern: .solid),
            fillColor: ManagedColor.studioCrimson.withAlpha(0.10)
        )))

        inlineDoc.nodes.append(AnnotationNode(geometry: .arrow(
            start: DisplayPoint(x: 248, y: 214),
            end: DisplayPoint(x: 304, y: 186),
            headStyle: .singleFilled,
            style: StrokeStyleSpec(color: .studioAmber, sizeIndex: 3, pattern: .solid)
        )))

        return try? renderer.render(baseImage: baseImage, document: inlineDoc, forExport: false)
    }
}
#endif
