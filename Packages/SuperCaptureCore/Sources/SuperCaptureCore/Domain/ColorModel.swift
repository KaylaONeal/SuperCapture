import CoreGraphics
import Foundation

public enum ColorGamut: String, Codable, Hashable, Sendable {
    case displayP3
    case sRGB
}

public struct ManagedColor: Codable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double
    public let gamut: ColorGamut

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0, gamut: ColorGamut = .displayP3) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
        self.gamut = gamut
    }

    public init?(hex: String, gamut: ColorGamut = .sRGB) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6 || cleaned.count == 8,
              let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        if cleaned.count == 6 {
            self.init(
                red: Double((value >> 16) & 0xFF) / 255.0,
                green: Double((value >> 8) & 0xFF) / 255.0,
                blue: Double(value & 0xFF) / 255.0,
                alpha: 1.0,
                gamut: gamut
            )
        } else {
            self.init(
                red: Double((value >> 24) & 0xFF) / 255.0,
                green: Double((value >> 16) & 0xFF) / 255.0,
                blue: Double((value >> 8) & 0xFF) / 255.0,
                alpha: Double(value & 0xFF) / 255.0,
                gamut: gamut
            )
        }
    }

    public func withAlpha(_ newAlpha: Double) -> ManagedColor {
        ManagedColor(red: red, green: green, blue: blue, alpha: newAlpha, gamut: gamut)
    }

    public func converted(to target: ColorGamut) -> ManagedColor {
        if gamut == target { return self }
        let lr = Self.sRGBToLinear(red)
        let lg = Self.sRGBToLinear(green)
        let lb = Self.sRGBToLinear(blue)
        let out: (Double, Double, Double)
        switch (gamut, target) {
        case (.displayP3, .sRGB):
            out = (
                1.2249401 * lr - 0.2249404 * lg + 0.0 * lb,
                -0.0420569 * lr + 1.0420571 * lg + 0.0 * lb,
                -0.0196376 * lr - 0.0786361 * lg + 1.0982735 * lb
            )
        case (.sRGB, .displayP3):
            out = (
                0.8224621 * lr + 0.1775380 * lg + 0.0 * lb,
                0.0331941 * lr + 0.9668058 * lg + 0.0 * lb,
                0.0170827 * lr + 0.0723974 * lg + 0.9105199 * lb
            )
        default:
            out = (lr, lg, lb)
        }
        return ManagedColor(
            red: Self.linearToSRGB(min(max(out.0, 0), 1)),
            green: Self.linearToSRGB(min(max(out.1, 0), 1)),
            blue: Self.linearToSRGB(min(max(out.2, 0), 1)),
            alpha: alpha,
            gamut: target
        )
    }

    public var hexString: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public var hexWithAlphaString: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        let a = Int((alpha * 255).rounded())
        return String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }

    public var rgbString: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        if alpha < 0.999 {
            return String(format: "rgba(%d, %d, %d, %.2f)", r, g, b, alpha)
        }
        return "rgb(\(r), \(g), \(b))"
    }

    public var hslString: String {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0
        let s: Double
        if delta == 0 {
            s = 0
        } else {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
        }
        var h: Double = 0
        if delta > 0 {
            if maxC == red {
                h = 60.0 * (((green - blue) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == green {
                h = 60.0 * (((blue - red) / delta) + 2.0)
            } else {
                h = 60.0 * (((red - green) / delta) + 4.0)
            }
        }
        if h < 0 { h += 360.0 }
        return String(format: "hsl(%d, %d%%, %d%%)", Int(h.rounded()), Int((s * 100).rounded()), Int((l * 100).rounded()))
    }

    public var cgColor: CGColor {
        let spaceName = gamut == .displayP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB
        let space = CGColorSpace(name: spaceName) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: [red, green, blue, alpha])
            ?? CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func sRGBToLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func linearToSRGB(_ c: Double) -> Double {
        c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1.0 / 2.4) - 0.055
    }

    public static let studioCobalt = ManagedColor(hex: "#2E7CF6", gamut: .displayP3)!
    public static let studioAmber = ManagedColor(hex: "#F59E0B", gamut: .displayP3)!
    public static let studioCrimson = ManagedColor(hex: "#EF4444", gamut: .displayP3)!
    public static let studioEmerald = ManagedColor(hex: "#10B981", gamut: .displayP3)!
    public static let studioObsidian = ManagedColor(hex: "#14171D", gamut: .displayP3)!
    public static let studioAlabaster = ManagedColor(hex: "#F8F8F6", gamut: .displayP3)!
    public static let studioSlate = ManagedColor(hex: "#64748B", gamut: .displayP3)!
    public static let studioCoral = ManagedColor(hex: "#F97316", gamut: .displayP3)!
}

public enum AlphaBackgroundMode: Codable, Hashable, Sendable {
    case checkerboard
    case transparent
    case solid(ManagedColor)
}

public struct ColorSwatch: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var color: ManagedColor

    public init(id: UUID = UUID(), name: String, color: ManagedColor) {
        self.id = id
        self.name = name
        self.color = color
    }
}

public struct ColorPalette: Codable, Hashable, Sendable {
    public var name: String
    public var swatches: [ColorSwatch]
    public var perToolColors: [AnnotationToolKind: ManagedColor]

    public init(
        name: String = "Swiss Optical Studio",
        swatches: [ColorSwatch] = ColorPalette.defaultSwatches,
        perToolColors: [AnnotationToolKind: ManagedColor] = ColorPalette.defaultPerToolColors
    ) {
        self.name = name
        self.swatches = swatches
        self.perToolColors = perToolColors
    }

    public static let defaultSwatches: [ColorSwatch] = [
        ColorSwatch(name: "Crimson", color: .studioCrimson),
        ColorSwatch(name: "Cobalt", color: .studioCobalt),
        ColorSwatch(name: "Amber", color: .studioAmber),
        ColorSwatch(name: "Emerald", color: .studioEmerald),
        ColorSwatch(name: "Coral", color: .studioCoral),
        ColorSwatch(name: "Obsidian", color: .studioObsidian),
        ColorSwatch(name: "Alabaster", color: .studioAlabaster),
        ColorSwatch(name: "Slate", color: .studioSlate)
    ]

    public static let defaultPerToolColors: [AnnotationToolKind: ManagedColor] = [
        .rectangle: .studioCrimson,
        .roundedRectangle: .studioCrimson,
        .ellipse: .studioCobalt,
        .line: .studioCrimson,
        .lineStrip: .studioCobalt,
        .arrow: .studioCrimson,
        .pencil: .studioObsidian,
        .marker: ManagedColor.studioAmber.withAlpha(0.42),
        .text: .studioCrimson,
        .counter: .studioCobalt
    ]

    public func color(for tool: AnnotationToolKind) -> ManagedColor {
        perToolColors[tool] ?? swatches.first?.color ?? .studioCrimson
    }

    public mutating func setColor(_ color: ManagedColor, for tool: AnnotationToolKind) {
        perToolColors[tool] = color
    }

    public mutating func reorderSwatch(from sourceIndex: Int, to destinationIndex: Int) {
        guard swatches.indices.contains(sourceIndex),
              destinationIndex >= 0,
              destinationIndex <= swatches.count else {
            return
        }
        let item = swatches.remove(at: sourceIndex)
        let target = destinationIndex > sourceIndex ? destinationIndex - 1 : destinationIndex
        swatches.insert(item, at: min(max(0, target), swatches.count))
    }

    public mutating func adjustSwatchOpacity(id: UUID, delta: Double) {
        guard let index = swatches.firstIndex(where: { $0.id == id }) else { return }
        let updated = min(max(swatches[index].color.alpha + delta, 0.05), 1.0)
        swatches[index].color = swatches[index].color.withAlpha(updated)
    }

    public func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func importJSON(_ data: Data) throws -> ColorPalette {
        guard let decoded = try? JSONDecoder().decode(ColorPalette.self, from: data),
              !decoded.swatches.isEmpty else {
            throw DomainError.invalidPaletteJSON
        }
        return decoded
    }
}
