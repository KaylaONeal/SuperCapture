import CoreGraphics
import Foundation

public enum SizeUnit: String, Codable, Sendable, CaseIterable {
    case pixels
    case points

    public var shortLabel: String {
        switch self {
        case .pixels: "px"
        case .points: "dip"
        }
    }
}

public struct ScaleFactor: Codable, Hashable, Sendable {
    public let rawValue: Double

    public static let standard = ScaleFactor(unchecked: 1.0)
    public static let retina2x = ScaleFactor(unchecked: 2.0)

    public init(_ value: Double) throws {
        guard value.isFinite, value > 0 else {
            throw DomainError.invalidScaleFactor(value)
        }
        self.rawValue = value
    }

    private init(unchecked value: Double) {
        self.rawValue = value
    }

    private enum CodingKeys: String, CodingKey {
        case rawValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let value = try container.decode(Double.self, forKey: .rawValue)
        guard value.isFinite, value > 0, value <= 16.0 else {
            throw DecodingError.dataCorruptedError(
                forKey: .rawValue,
                in: container,
                debugDescription: "ScaleFactor must be finite and in (0, 16]."
            )
        }
        self.rawValue = value
    }
}

public enum DomainError: Error, Equatable, Sendable {
    case invalidScaleFactor(Double)
    case invalidSizeExpression(String)
    case invalidColorComponent(Double)
    case invalidPaletteJSON
    case emptySelection
}

public struct DisplayPoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public static let zero = DisplayPoint(x: 0, y: 0)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
    public init(_ cgPoint: CGPoint) { self.init(x: cgPoint.x, y: cgPoint.y) }
}

public struct DisplaySize: Codable, Hashable, Sendable {
    public var width: Double
    public var height: Double

    public static let zero = DisplaySize(width: 0, height: 0)

    public init(width: Double, height: Double) {
        self.width = width.isFinite ? max(0, width) : 0
        self.height = height.isFinite ? max(0, height) : 0
    }

    private enum CodingKeys: String, CodingKey {
        case width, height
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let w = try container.decode(Double.self, forKey: .width)
        let h = try container.decode(Double.self, forKey: .height)
        self.init(width: w, height: h)
    }

    public var cgSize: CGSize { CGSize(width: width, height: height) }
    public init(_ cgSize: CGSize) { self.init(width: cgSize.width, height: cgSize.height) }
}

public struct PointRect: Codable, Hashable, Sendable {
    public var origin: DisplayPoint
    public var size: DisplaySize

    public static let zero = PointRect(origin: .zero, size: .zero)

    public init(origin: DisplayPoint, size: DisplaySize) {
        self.origin = origin
        self.size = size
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        let normX = width < 0 ? x + width : x
        let normY = height < 0 ? y + height : y
        self.origin = DisplayPoint(x: normX, y: normY)
        self.size = DisplaySize(width: abs(width), height: abs(height))
    }

    public init(_ cgRect: CGRect) {
        let s = cgRect.standardized
        self.origin = DisplayPoint(x: s.origin.x, y: s.origin.y)
        self.size = DisplaySize(width: s.size.width, height: s.size.height)
    }

    public var cgRect: CGRect {
        CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }

    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { origin.x + size.width }
    public var maxY: Double { origin.y + size.height }
    public var midX: Double { origin.x + size.width / 2 }
    public var midY: Double { origin.y + size.height / 2 }
    public var isEmpty: Bool { size.width <= 0 || size.height <= 0 }

    public func contains(_ point: DisplayPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    public func insetBy(dx: Double, dy: Double) -> PointRect {
        let clampedDX = dx > 0 ? min(dx, size.width / 2) : dx
        let clampedDY = dy > 0 ? min(dy, size.height / 2) : dy
        return PointRect(
            x: origin.x + clampedDX,
            y: origin.y + clampedDY,
            width: max(0, size.width - 2 * clampedDX),
            height: max(0, size.height - 2 * clampedDY)
        )
    }
}

public struct PixelPoint: Codable, Hashable, Sendable {
    public var x: Int
    public var y: Int

    public static let zero = PixelPoint(x: 0, y: 0)

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

public struct PixelSize: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int

    public static let zero = PixelSize(width: 0, height: 0)

    public init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
    }

    private enum CodingKeys: String, CodingKey {
        case width, height
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let w = try container.decode(Int.self, forKey: .width)
        let h = try container.decode(Int.self, forKey: .height)
        self.init(width: w, height: h)
    }

    public var cgSize: CGSize { CGSize(width: width, height: height) }
}

public struct PixelRect: Codable, Hashable, Sendable {
    public var origin: PixelPoint
    public var size: PixelSize

    public static let zero = PixelRect(origin: .zero, size: .zero)

    public init(origin: PixelPoint, size: PixelSize) {
        self.origin = origin
        self.size = size
    }

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.origin = PixelPoint(x: x, y: y)
        self.size = PixelSize(width: width, height: height)
    }

    public var cgRect: CGRect {
        CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }

    public var isEmpty: Bool { size.width <= 0 || size.height <= 0 }
}

public enum AspectRatioConstraint: Codable, Hashable, Sendable {
    case free
    case fixed(width: Double, height: Double)

    public static let square = AspectRatioConstraint.fixed(width: 1, height: 1)
    public static let widescreen16x9 = AspectRatioConstraint.fixed(width: 16, height: 9)
    public static let macDisplay16x10 = AspectRatioConstraint.fixed(width: 16, height: 10)
    public static let classic4x3 = AspectRatioConstraint.fixed(width: 4, height: 3)

    public var ratio: Double? {
        switch self {
        case .free:
            return nil
        case let .fixed(w, h):
            guard w > 0, h > 0 else { return nil }
            return w / h
        }
    }
}

public struct DisplayDescriptor: Codable, Hashable, Identifiable, Sendable {
    public let id: UInt32
    public let logicalFrame: PointRect
    public let scaleFactor: ScaleFactor
    public let colorSpaceName: String
    public let isPrimary: Bool

    public init(
        id: UInt32,
        logicalFrame: PointRect,
        scaleFactor: ScaleFactor,
        colorSpaceName: String = "Display P3",
        isPrimary: Bool = false
    ) {
        self.id = id
        self.logicalFrame = logicalFrame
        self.scaleFactor = scaleFactor
        self.colorSpaceName = colorSpaceName
        self.isPrimary = isPrimary
    }

    public var pixelSize: PixelSize {
        DisplayCoordinateSpace.toPixelSize(logicalFrame.size, scale: scaleFactor)
    }
}

public enum DisplayCoordinateSpace {
    public static func toPixelSize(_ size: DisplaySize, scale: ScaleFactor) -> PixelSize {
        PixelSize(
            width: Int((size.width * scale.rawValue).rounded()),
            height: Int((size.height * scale.rawValue).rounded())
        )
    }

    public static func toDisplaySize(_ size: PixelSize, scale: ScaleFactor) -> DisplaySize {
        DisplaySize(
            width: Double(size.width) / scale.rawValue,
            height: Double(size.height) / scale.rawValue
        )
    }

    public static func toPixelRect(_ rect: PointRect, relativeTo displayOrigin: DisplayPoint = .zero, scale: ScaleFactor) -> PixelRect {
        let localX = rect.origin.x - displayOrigin.x
        let localY = rect.origin.y - displayOrigin.y
        let eps = 1e-9
        let pxX = Int((localX * scale.rawValue + eps).rounded(.down))
        let pxY = Int((localY * scale.rawValue + eps).rounded(.down))
        let pxMaxX = Int(((localX + rect.size.width) * scale.rawValue - eps).rounded(.up))
        let pxMaxY = Int(((localY + rect.size.height) * scale.rawValue - eps).rounded(.up))
        return PixelRect(x: pxX, y: pxY, width: max(0, pxMaxX - pxX), height: max(0, pxMaxY - pxY))
    }

    public static func toPointRect(_ rect: PixelRect, relativeTo displayOrigin: DisplayPoint = .zero, scale: ScaleFactor) -> PointRect {
        PointRect(
            x: displayOrigin.x + Double(rect.origin.x) / scale.rawValue,
            y: displayOrigin.y + Double(rect.origin.y) / scale.rawValue,
            width: Double(rect.size.width) / scale.rawValue,
            height: Double(rect.size.height) / scale.rawValue
        )
    }

    public static func pixelAligned(_ rect: PointRect, scale: ScaleFactor) -> PointRect {
        let s = scale.rawValue
        let minX = (rect.minX * s).rounded() / s
        let minY = (rect.minY * s).rounded() / s
        let maxX = (rect.maxX * s).rounded() / s
        let maxY = (rect.maxY * s).rounded() / s
        return PointRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    public static func nudge(_ point: DisplayPoint, dxPixels: Int, dyPixels: Int, scale: ScaleFactor) -> DisplayPoint {
        DisplayPoint(
            x: point.x + Double(dxPixels) / scale.rawValue,
            y: point.y + Double(dyPixels) / scale.rawValue
        )
    }

    public static func clamped(_ rect: PointRect, to bounds: PointRect) -> PointRect {
        let minX = max(bounds.minX, min(rect.minX, bounds.maxX))
        let minY = max(bounds.minY, min(rect.minY, bounds.maxY))
        let maxX = max(minX, min(rect.maxX, bounds.maxX))
        let maxY = max(minY, min(rect.maxY, bounds.maxY))
        return PointRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public static func constrainedRect(
        anchor: DisplayPoint,
        current: DisplayPoint,
        constraint: AspectRatioConstraint
    ) -> PointRect {
        let rawDX = current.x - anchor.x
        let rawDY = current.y - anchor.y
        guard let targetRatio = constraint.ratio else {
            return PointRect(x: anchor.x, y: anchor.y, width: rawDX, height: rawDY)
        }
        let absW = abs(rawDX)
        let absH = abs(rawDY)
        let width: Double
        let height: Double
        if absW / targetRatio >= absH {
            width = absW
            height = absW / targetRatio
        } else {
            height = absH
            width = absH * targetRatio
        }
        let signedW = rawDX < 0 ? -width : width
        let signedH = rawDY < 0 ? -height : height
        return PointRect(x: anchor.x, y: anchor.y, width: signedW, height: signedH)
    }

    public static func formattedDimensions(
        for rect: PointRect,
        unit: SizeUnit,
        scale: ScaleFactor
    ) -> String {
        switch unit {
        case .pixels:
            let px = toPixelSize(rect.size, scale: scale)
            return "\(px.width) × \(px.height) px"
        case .points:
            return "\(Int(rect.size.width.rounded())) × \(Int(rect.size.height.rounded())) dip"
        }
    }

    public static func parseRegionSize(
        _ input: String,
        unit: SizeUnit,
        scale: ScaleFactor
    ) throws -> DisplaySize {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var effectiveUnit = unit
        let lowered = trimmed.lowercased()
        if lowered.hasSuffix("px") {
            effectiveUnit = .pixels
            trimmed = String(trimmed.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if lowered.hasSuffix("dip") {
            effectiveUnit = .points
            trimmed = String(trimmed.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if lowered.hasSuffix("pt") {
            effectiveUnit = .points
            trimmed = String(trimmed.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let separators = CharacterSet(charactersIn: "xX×*, ")
        let tokens = trimmed.components(separatedBy: separators).filter { !$0.isEmpty }
        guard tokens.count == 2,
              let rawW = Double(tokens[0]),
              let rawH = Double(tokens[1]),
              rawW > 0, rawH > 0,
              rawW.isFinite, rawH.isFinite,
              rawW <= 32_768, rawH <= 32_768 else {
            throw DomainError.invalidSizeExpression(input)
        }
        switch effectiveUnit {
        case .points:
            return DisplaySize(width: rawW, height: rawH)
        case .pixels:
            return DisplaySize(width: rawW / scale.rawValue, height: rawH / scale.rawValue)
        }
    }
}
