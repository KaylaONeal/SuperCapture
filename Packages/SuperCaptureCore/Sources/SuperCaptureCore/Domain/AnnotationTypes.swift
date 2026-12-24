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
        case .marker, .mosaic, .blur, .eraser:
            true
        default:
            false
        }
    }

    public var supportsRotation: Bool {
        switch self {
        case .select, .freeSelect, .eraser:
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
        self.fontSize = max(8, min(fontSize, 160))
        self.isBold = isBold
        self.textColor = textColor
        self.fillBackground = fillBackground
        self.outlineColor = outlineColor
        self.outlineWidth = max(0, min(outlineWidth, 12))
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
            return PointRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: max(4, abs(end.x - start.x)),
                height: max(4, abs(end.y - start.y))
            )
        case let .lineStrip(points, _), let .pencil(points, _):
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return PointRect(x: minX, y: minY, width: max(4, maxX - minX), height: max(4, maxY - minY))
        case let .marker(region, _), let .mosaic(region, _), let .blur(region, _), let .eraser(region):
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
        self.rotationRadians = geometry.toolKind.supportsRotation ? rotationRadians : 0
        self.opacity = min(max(opacity, 0.05), 1.0)
        self.geometry = geometry
    }
}

public enum WhiteboardMode: Codable, Hashable, Sendable {
    case none
    case opaque(ManagedColor)
    case transparent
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
        padding: Double = 36
    ) {
        self.isEnabled = isEnabled
        self.radius = max(0, radius)
        self.offsetY = offsetY
        self.opacity = min(max(opacity, 0), 1)
        self.padding = max(0, padding)
    }
}

public struct BorderSpec: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var width: Double
    public var color: ManagedColor

    public init(isEnabled: Bool = false, width: Double = 1.5, color: ManagedColor = .studioSlate) {
        self.isEnabled = isEnabled
        self.width = max(0, width)
        self.color = color
    }
}

public struct CanvasPresentation: Codable, Hashable, Sendable {
    public var cropRect: PixelRect?
    public var cornerRadius: Double
    public var shadow: ShadowSpec
    public var border: BorderSpec
    public var grayscale: Bool
    public var colorInverted: Bool
    public var whiteboardMode: WhiteboardMode
    public var alphaBackground: AlphaBackgroundMode

    public init(
        cropRect: PixelRect? = nil,
        cornerRadius: Double = 0,
        shadow: ShadowSpec = ShadowSpec(),
        border: BorderSpec = BorderSpec(),
        grayscale: Bool = false,
        colorInverted: Bool = false,
        whiteboardMode: WhiteboardMode = .none,
        alphaBackground: AlphaBackgroundMode = .checkerboard
    ) {
        self.cropRect = cropRect
        self.cornerRadius = max(0, cornerRadius)
        self.shadow = shadow
        self.border = border
        self.grayscale = grayscale
        self.colorInverted = colorInverted
        self.whiteboardMode = whiteboardMode
        self.alphaBackground = alphaBackground
    }
}
