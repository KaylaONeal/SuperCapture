import Foundation

public enum AnnotationToolKind: String, Codable, Hashable, Sendable, CaseIterable {
    case select
    case freeSelect
    case rectangle
    case roundedRectangle
    case ellipse
    case line
    case lineStrip
    case arrow
    case pencil
    case marker
    case mosaic
    case blur
    case spotlight
    case text
    case counter
    case magnify
    case eraser

    public var supportsDashedStroke: Bool {
        switch self {
        case .rectangle, .roundedRectangle, .ellipse, .line, .lineStrip, .arrow, .pencil:
            true
        default:
            false
        }
    }

    public var supportsEllipseBrushShape: Bool {
        switch self {
        case .marker, .mosaic, .blur, .spotlight, .eraser:
            true
        default:
            false
        }
    }

    public var supportsRotation: Bool {
        switch self {
        case .select, .freeSelect, .eraser, .magnify, .spotlight:
            false
        default:
            true
        }
    }
}

public enum ArrowHeadStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case singleOpen
    case singleFilled
    case bidirectionalOpen
    case bidirectionalFilled
    case tapered
}

public enum StrokePattern: Codable, Hashable, Sendable {
    case solid
    case dashed(dash: Double, gap: Double)

    public static let defaultDashed = StrokePattern.dashed(dash: 8, gap: 5)
}

public enum RegionBrushShape: String, Codable, Hashable, Sendable, CaseIterable {
    case rectangle
    case ellipse
    case freehand
}

public struct StrokeStyleSpec: Codable, Hashable, Sendable {
    public static let penSizePresets: [Double] = [1.5, 2.5, 4.0, 6.0, 9.0, 13.0, 18.0, 26.0]

    public var color: ManagedColor
    public var sizeIndex: Int
    public var pattern: StrokePattern

    public init(color: ManagedColor, sizeIndex: Int = 2, pattern: StrokePattern = .solid) {
        self.color = color
        self.sizeIndex = min(max(sizeIndex, 0), Self.penSizePresets.count - 1)
        self.pattern = pattern
    }

    public var lineWidth: Double {
        Self.penSizePresets[min(max(sizeIndex, 0), Self.penSizePresets.count - 1)]
    }
}

public struct TextStyleSpec: Codable, Hashable, Sendable {
    public var fontSize: Double
    public var isBold: Bool
    public var textColor: ManagedColor
    public var fillBackground: ManagedColor?
    public var outlineColor: ManagedColor?
    public var outlineWidth: Double

    public init(
        fontSize: Double = 18,
        isBold: Bool = true,
        textColor: ManagedColor = .studioCrimson,
        fillBackground: ManagedColor? = nil,
        outlineColor: ManagedColor? = nil,
        outlineWidth: Double = 0
    ) {
        self.fontSize = fontSize.isFinite ? max(8, min(fontSize, 160)) : 18
        self.isBold = isBold
        self.textColor = textColor
        self.fillBackground = fillBackground
        self.outlineColor = outlineColor
        self.outlineWidth = outlineWidth.isFinite ? max(0, min(outlineWidth, 12)) : 0
    }

    private enum CodingKeys: String, CodingKey {
        case fontSize, isBold, textColor, fillBackground, outlineColor, outlineWidth
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            fontSize: try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 18,
            isBold: try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? true,
            textColor: try c.decodeIfPresent(ManagedColor.self, forKey: .textColor) ?? .studioCrimson,
            fillBackground: try c.decodeIfPresent(ManagedColor.self, forKey: .fillBackground),
            outlineColor: try c.decodeIfPresent(ManagedColor.self, forKey: .outlineColor),
            outlineWidth: try c.decodeIfPresent(Double.self, forKey: .outlineWidth) ?? 0
        )
    }
}

public enum MaskedRegionGeometry: Codable, Hashable, Sendable {
    case rectangle(PointRect)
    case ellipse(PointRect)
    case stroke([DisplayPoint], width: Double)

    public var boundingRect: PointRect {
        switch self {
        case let .rectangle(rect), let .ellipse(rect):
            return rect
        case let .stroke(points, width):
            guard let first = points.first else { return .zero }
            var minX = first.x
            var maxX = first.x
            var minY = first.y
            var maxY = first.y
            for p in points {
                minX = min(minX, p.x)
                maxX = max(maxX, p.x)
                minY = min(minY, p.y)
                maxY = max(maxY, p.y)
            }
            let pad = width / 2
            return PointRect(x: minX - pad, y: minY - pad, width: (maxX - minX) + width, height: (maxY - minY) + width)
        }
    }

    public func translated(dx: Double, dy: Double) -> MaskedRegionGeometry {
        switch self {
        case let .rectangle(r):
            return .rectangle(PointRect(x: r.origin.x + dx, y: r.origin.y + dy, width: r.size.width, height: r.size.height))
        case let .ellipse(r):
            return .ellipse(PointRect(x: r.origin.x + dx, y: r.origin.y + dy, width: r.size.width, height: r.size.height))
        case let .stroke(points, width):
            return .stroke(points.map { DisplayPoint(x: $0.x + dx, y: $0.y + dy) }, width: width)
        }
    }
}

public enum AnnotationGeometry: Codable, Hashable, Sendable {
    case rectangle(rect: PointRect, cornerRadius: Double, style: StrokeStyleSpec, fillColor: ManagedColor?)
    case ellipse(rect: PointRect, style: StrokeStyleSpec, fillColor: ManagedColor?)
    case line(start: DisplayPoint, end: DisplayPoint, style: StrokeStyleSpec)
    case lineStrip(points: [DisplayPoint], style: StrokeStyleSpec)
    case arrow(start: DisplayPoint, end: DisplayPoint, headStyle: ArrowHeadStyle, style: StrokeStyleSpec)
    case pencil(points: [DisplayPoint], style: StrokeStyleSpec)
    case marker(region: MaskedRegionGeometry, color: ManagedColor)
    case mosaic(region: MaskedRegionGeometry, blockSize: Double)
    case blur(region: MaskedRegionGeometry, radius: Double)
    case spotlight(region: MaskedRegionGeometry, dimOpacity: Double)
    case text(origin: DisplayPoint, content: String, style: TextStyleSpec, measuredSize: DisplaySize)
    case counter(center: DisplayPoint, number: Int, radius: Double, fillColor: ManagedColor, textColor: ManagedColor)
    case magnify(center: DisplayPoint, radius: Double, zoomFactor: Double, borderColor: ManagedColor)
    case eraser(region: MaskedRegionGeometry)

    public var toolKind: AnnotationToolKind {
        switch self {
        case let .rectangle(_, radius, _, _): radius > 0 ? .roundedRectangle : .rectangle
        case .ellipse: .ellipse
        case .line: .line
        case .lineStrip: .lineStrip
        case .arrow: .arrow
        case .pencil: .pencil
        case .marker: .marker
        case .mosaic: .mosaic
        case .blur: .blur
        case .spotlight: .spotlight
        case .text: .text
        case .counter: .counter
        case .magnify: .magnify
        case .eraser: .eraser
        }
    }

    public var boundingRect: PointRect {
        switch self {
        case let .rectangle(rect, _, _, _), let .ellipse(rect, _, _):
            return rect
        case let .line(start, end, _), let .arrow(start, end, _, _):
            let minX = min(start.x, end.x)
            let minY = min(start.y, end.y)
            let rawW = abs(end.x - start.x)
            let rawH = abs(end.y - start.y)
            let w = max(4, rawW)
            let h = max(4, rawH)
            return PointRect(
                x: minX - (w - rawW) / 2,
                y: minY - (h - rawH) / 2,
                width: w,
                height: h
            )
        case let .lineStrip(points, _), let .pencil(points, _):
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return PointRect(x: minX, y: minY, width: max(4, maxX - minX), height: max(4, maxY - minY))
        case let .marker(region, _), let .mosaic(region, _), let .blur(region, _), let .spotlight(region, _), let .eraser(region):
            return region.boundingRect
        case let .text(origin, _, _, measuredSize):
            return PointRect(origin: origin, size: DisplaySize(width: max(24, measuredSize.width), height: max(20, measuredSize.height)))
        case let .counter(center, _, radius, _, _), let .magnify(center, radius, _, _):
            return PointRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        }
    }

    public func translated(dx: Double, dy: Double) -> AnnotationGeometry {
        switch self {
        case let .rectangle(rect, cornerRadius, style, fillColor):
            return .rectangle(
                rect: PointRect(x: rect.origin.x + dx, y: rect.origin.y + dy, width: rect.size.width, height: rect.size.height),
                cornerRadius: cornerRadius,
                style: style,
                fillColor: fillColor
            )
        case let .ellipse(rect, style, fillColor):
            return .ellipse(
                rect: PointRect(x: rect.origin.x + dx, y: rect.origin.y + dy, width: rect.size.width, height: rect.size.height),
                style: style,
                fillColor: fillColor
            )
        case let .line(start, end, style):
            return .line(
                start: DisplayPoint(x: start.x + dx, y: start.y + dy),
                end: DisplayPoint(x: end.x + dx, y: end.y + dy),
                style: style
            )
        case let .lineStrip(points, style):
            return .lineStrip(points: points.map { DisplayPoint(x: $0.x + dx, y: $0.y + dy) }, style: style)
        case let .arrow(start, end, headStyle, style):
            return .arrow(
                start: DisplayPoint(x: start.x + dx, y: start.y + dy),
                end: DisplayPoint(x: end.x + dx, y: end.y + dy),
                headStyle: headStyle,
                style: style
            )
        case let .pencil(points, style):
            return .pencil(points: points.map { DisplayPoint(x: $0.x + dx, y: $0.y + dy) }, style: style)
        case let .marker(region, color):
            return .marker(region: region.translated(dx: dx, dy: dy), color: color)
        case let .mosaic(region, blockSize):
            return .mosaic(region: region.translated(dx: dx, dy: dy), blockSize: blockSize)
        case let .blur(region, radius):
            return .blur(region: region.translated(dx: dx, dy: dy), radius: radius)
        case let .spotlight(region, dimOpacity):
            return .spotlight(region: region.translated(dx: dx, dy: dy), dimOpacity: dimOpacity)
        case let .text(origin, content, style, measuredSize):
            return .text(origin: DisplayPoint(x: origin.x + dx, y: origin.y + dy), content: content, style: style, measuredSize: measuredSize)
        case let .counter(center, number, radius, fillColor, textColor):
            return .counter(center: DisplayPoint(x: center.x + dx, y: center.y + dy), number: number, radius: radius, fillColor: fillColor, textColor: textColor)
        case let .magnify(center, radius, zoomFactor, borderColor):
            return .magnify(center: DisplayPoint(x: center.x + dx, y: center.y + dy), radius: radius, zoomFactor: zoomFactor, borderColor: borderColor)
        case let .eraser(region):
            return .eraser(region: region.translated(dx: dx, dy: dy))
        }
    }

    public func recolored(with color: ManagedColor) -> AnnotationGeometry {
        switch self {
        case .rectangle(let rect, let cornerRadius, var style, let fillColor):
            style.color = color
            let updatedFill = fillColor == nil ? nil : color.withAlpha(min(0.22, color.alpha * 0.25))
            return .rectangle(rect: rect, cornerRadius: cornerRadius, style: style, fillColor: updatedFill)
        case .ellipse(let rect, var style, let fillColor):
            style.color = color
            let updatedFill = fillColor == nil ? nil : color.withAlpha(min(0.22, color.alpha * 0.25))
            return .ellipse(rect: rect, style: style, fillColor: updatedFill)
        case .line(let start, let end, var style):
            style.color = color
            return .line(start: start, end: end, style: style)
        case .lineStrip(let points, var style):
            style.color = color
            return .lineStrip(points: points, style: style)
        case .arrow(let start, let end, let headStyle, var style):
            style.color = color
            return .arrow(start: start, end: end, headStyle: headStyle, style: style)
        case .pencil(let points, var style):
            style.color = color
            return .pencil(points: points, style: style)
        case let .marker(region, _):
            let highlighterColor = color.alpha > 0.7 ? color.withAlpha(0.42) : color
            return .marker(region: region, color: highlighterColor)
        case .text(let origin, let content, var style, let measuredSize):
            style.textColor = color
            return .text(origin: origin, content: content, style: style, measuredSize: measuredSize)
        case let .counter(center, number, radius, _, _):
            let luminance = 0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
            let contrast: ManagedColor = luminance > 0.56 ? .studioObsidian : .studioAlabaster
            return .counter(center: center, number: number, radius: radius, fillColor: color, textColor: contrast)
        case let .magnify(center, radius, zoomFactor, _):
            return .magnify(center: center, radius: radius, zoomFactor: zoomFactor, borderColor: color)
        case .mosaic, .blur, .spotlight, .eraser:
            return self
        }
    }
}

public struct AnnotationNode: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var zIndex: Int
    public var rotationRadians: Double
    public var opacity: Double
    public var geometry: AnnotationGeometry

    public init(
        id: UUID = UUID(),
        zIndex: Int = 0,
        rotationRadians: Double = 0,
        opacity: Double = 1.0,
        geometry: AnnotationGeometry
    ) {
        self.id = id
        self.zIndex = zIndex
        self.rotationRadians = (geometry.toolKind.supportsRotation && rotationRadians.isFinite) ? rotationRadians : 0
        self.opacity = opacity.isFinite ? min(max(opacity, 0.05), 1.0) : 1.0
        self.geometry = geometry
    }

    private enum CodingKeys: String, CodingKey {
        case id, zIndex, rotationRadians, opacity, geometry
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        let zIndex = try c.decodeIfPresent(Int.self, forKey: .zIndex) ?? 0
        let rotation = try c.decodeIfPresent(Double.self, forKey: .rotationRadians) ?? 0
        let opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
        let geometry = try c.decode(AnnotationGeometry.self, forKey: .geometry)
        self.init(id: id, zIndex: zIndex, rotationRadians: rotation, opacity: opacity, geometry: geometry)
    }
}

public enum WhiteboardMode: Codable, Hashable, Sendable {
    case none
    case opaque(ManagedColor)
    case transparent
}

public enum BackdropPreset: String, Codable, Hashable, Sendable, CaseIterable {
    case cobaltDusk
    case obsidianGraphite
    case warmAmber
    case emeraldMist
    case alabasterPaper
    case solid

    public var displayName: String {
        switch self {
        case .cobaltDusk: "Cobalt Dusk"
        case .obsidianGraphite: "Obsidian Graphite"
        case .warmAmber: "Warm Amber"
        case .emeraldMist: "Emerald Mist"
        case .alabasterPaper: "Alabaster Paper"
        case .solid: "Solid"
        }
    }
}

public struct BackdropSpec: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var preset: BackdropPreset
    public var customColor: ManagedColor
    public var padding: Double
    public var showWindowChrome: Bool

    public init(
        isEnabled: Bool = false,
        preset: BackdropPreset = .cobaltDusk,
        customColor: ManagedColor = .studioObsidian,
        padding: Double = 44,
        showWindowChrome: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.preset = preset
        self.customColor = customColor
        self.padding = padding.isFinite ? min(max(padding, 0), 240) : 44
        self.showWindowChrome = showWindowChrome
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, preset, customColor, padding, showWindowChrome
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            preset: try c.decodeIfPresent(BackdropPreset.self, forKey: .preset) ?? .cobaltDusk,
            customColor: try c.decodeIfPresent(ManagedColor.self, forKey: .customColor) ?? .studioObsidian,
            padding: try c.decodeIfPresent(Double.self, forKey: .padding) ?? 44,
            showWindowChrome: try c.decodeIfPresent(Bool.self, forKey: .showWindowChrome) ?? false
        )
    }
}

public struct ShadowSpec: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var radius: Double
    public var offsetY: Double
    public var opacity: Double
    public var padding: Double

    public init(
        isEnabled: Bool = false,
        radius: Double = 24,
        offsetY: Double = 10,
        opacity: Double = 0.32,
        padding: Double = 48
    ) {
        self.isEnabled = isEnabled
        self.radius = radius.isFinite ? min(max(radius, 0), 120) : 24
        self.offsetY = offsetY.isFinite ? min(max(offsetY, -120), 120) : 10
        self.opacity = opacity.isFinite ? min(max(opacity, 0), 1) : 0.32
        self.padding = padding.isFinite ? min(max(padding, 0), 240) : 48
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, radius, offsetY, opacity, padding
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            radius: try c.decodeIfPresent(Double.self, forKey: .radius) ?? 24,
            offsetY: try c.decodeIfPresent(Double.self, forKey: .offsetY) ?? 10,
            opacity: try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.32,
            padding: try c.decodeIfPresent(Double.self, forKey: .padding) ?? 48
        )
    }
}

public struct BorderSpec: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var width: Double
    public var color: ManagedColor

    public init(isEnabled: Bool = false, width: Double = 1.5, color: ManagedColor = .studioSlate) {
        self.isEnabled = isEnabled
        self.width = width.isFinite ? min(max(width, 0), 64) : 1.5
        self.color = color
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, width, color
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            width: try c.decodeIfPresent(Double.self, forKey: .width) ?? 1.5,
            color: try c.decodeIfPresent(ManagedColor.self, forKey: .color) ?? .studioSlate
        )
    }
}

public struct CanvasPresentationLayoutMetrics: Hashable, Sendable {
    public let outerPadding: Double
    public let windowChromeHeight: Double
    public let contentOriginOffset: DisplayPoint

    public init(outerPadding: Double, windowChromeHeight: Double) {
        self.outerPadding = outerPadding
        self.windowChromeHeight = windowChromeHeight
        self.contentOriginOffset = DisplayPoint(x: outerPadding, y: outerPadding + windowChromeHeight)
    }

    public func totalLogicalSize(for contentSize: DisplaySize) -> DisplaySize {
        DisplaySize(
            width: contentSize.width + outerPadding * 2,
            height: contentSize.height + outerPadding * 2 + windowChromeHeight
        )
    }
}

public struct CanvasPresentation: Codable, Hashable, Sendable {
    public var cropRect: PixelRect?
    public var cornerRadius: Double
    public var shadow: ShadowSpec
    public var border: BorderSpec
    public var backdrop: BackdropSpec
    public var grayscale: Bool
    public var colorInverted: Bool
    public var whiteboardMode: WhiteboardMode
    public var alphaBackground: AlphaBackgroundMode

    public var layoutMetrics: CanvasPresentationLayoutMetrics {
        let shadowPad = shadow.isEnabled ? shadow.padding : 0
        let backdropPad = backdrop.isEnabled ? backdrop.padding : 0
        let outerPadding = max(shadowPad, backdropPad)
        let windowChromeHeight = (backdrop.isEnabled && backdrop.showWindowChrome) ? 28.0 : 0
        return CanvasPresentationLayoutMetrics(
            outerPadding: outerPadding,
            windowChromeHeight: windowChromeHeight
        )
    }

    public init(
        cropRect: PixelRect? = nil,
        cornerRadius: Double = 0,
        shadow: ShadowSpec = ShadowSpec(),
        border: BorderSpec = BorderSpec(),
        backdrop: BackdropSpec = BackdropSpec(),
        grayscale: Bool = false,
        colorInverted: Bool = false,
        whiteboardMode: WhiteboardMode = .none,
        alphaBackground: AlphaBackgroundMode = .checkerboard
    ) {
        self.cropRect = cropRect
        self.cornerRadius = cornerRadius.isFinite ? min(max(cornerRadius, 0), 512) : 0
        self.shadow = shadow
        self.border = border
        self.backdrop = backdrop
        self.grayscale = grayscale
        self.colorInverted = colorInverted
        self.whiteboardMode = whiteboardMode
        self.alphaBackground = alphaBackground
    }

    private enum CodingKeys: String, CodingKey {
        case cropRect, cornerRadius, shadow, border, backdrop, grayscale, colorInverted, whiteboardMode, alphaBackground
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            cropRect: try c.decodeIfPresent(PixelRect.self, forKey: .cropRect),
            cornerRadius: try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0,
            shadow: try c.decodeIfPresent(ShadowSpec.self, forKey: .shadow) ?? ShadowSpec(),
            border: try c.decodeIfPresent(BorderSpec.self, forKey: .border) ?? BorderSpec(),
            backdrop: try c.decodeIfPresent(BackdropSpec.self, forKey: .backdrop) ?? BackdropSpec(),
            grayscale: try c.decodeIfPresent(Bool.self, forKey: .grayscale) ?? false,
            colorInverted: try c.decodeIfPresent(Bool.self, forKey: .colorInverted) ?? false,
            whiteboardMode: try c.decodeIfPresent(WhiteboardMode.self, forKey: .whiteboardMode) ?? .none,
            alphaBackground: try c.decodeIfPresent(AlphaBackgroundMode.self, forKey: .alphaBackground) ?? .checkerboard
        )
    }
}
