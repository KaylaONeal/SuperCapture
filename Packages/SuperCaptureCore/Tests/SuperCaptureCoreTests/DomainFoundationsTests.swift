import Foundation
import Testing
@testable import SuperCaptureCore

@Suite("Domain Foundations")
struct DomainFoundationsTests {
    @Test("Coordinate space converts points and pixels across Retina and 1x displays")
    func coordinateConversion() throws {
        let scale2x = try ScaleFactor(2.0)
        let rect = PointRect(x: 100.5, y: 200.25, width: 300, height: 150)
        let px = DisplayCoordinateSpace.toPixelRect(rect, scale: scale2x)
        #expect(px.origin.x == 201)
        #expect(px.origin.y == 400)
        #expect(px.size.width == 600)
        #expect(px.size.height == 301)

        let aligned = DisplayCoordinateSpace.pixelAligned(PointRect(x: 10.3, y: 20.7, width: 50.2, height: 40.8), scale: scale2x)
        #expect(aligned.origin.x == 10.5)
        #expect(aligned.origin.y == 20.5)

        let nudged = DisplayCoordinateSpace.nudge(DisplayPoint(x: 10, y: 20), dxPixels: 1, dyPixels: -2, scale: scale2x)
        #expect(nudged.x == 10.5)
        #expect(nudged.y == 19.0)
    }

    @Test("Invalid scale factor and invalid custom size expressions throw typed errors")
    func invalidBoundaryValues() {
        #expect(throws: DomainError.invalidScaleFactor(0)) {
            _ = try ScaleFactor(0)
        }
        #expect(throws: DomainError.invalidSizeExpression("abc")) {
            _ = try DisplayCoordinateSpace.parseRegionSize("abc", unit: .pixels, scale: .retina2x)
        }
    }

    @Test("Custom size parser handles px and dip units")
    func parseCustomSize() throws {
        let sizePx = try DisplayCoordinateSpace.parseRegionSize("1920x1080", unit: .pixels, scale: .retina2x)
        #expect(sizePx.width == 960)
        #expect(sizePx.height == 540)

        let sizeDip = try DisplayCoordinateSpace.parseRegionSize("800, 600", unit: .points, scale: .retina2x)
        #expect(sizeDip.width == 800)
        #expect(sizeDip.height == 600)
    }

    @Test("Fixed aspect ratio constrains dragged rectangles cleanly")
    func aspectConstraint() {
        let rect = DisplayCoordinateSpace.constrainedRect(
            anchor: DisplayPoint(x: 100, y: 100),
            current: DisplayPoint(x: 260, y: 140),
            constraint: .widescreen16x9
        )
        #expect(abs(rect.size.width - 160) < 0.001)
        #expect(abs(rect.size.height - 90) < 0.001)
    }

    @Test("Color management preserves P3 and converts round-trip with sRGB")
    func colorManagementConversion() {
        let p3 = ManagedColor(red: 0.9, green: 0.25, blue: 0.15, alpha: 0.8, gamut: .displayP3)
        let srgb = p3.converted(to: .sRGB)
        #expect(srgb.gamut == .sRGB)
        #expect(srgb.alpha == 0.8)
        #expect(srgb.red >= p3.red)

        let inGamutP3 = ManagedColor(red: 0.65, green: 0.42, blue: 0.30, alpha: 0.8, gamut: .displayP3)
        let roundTrip = inGamutP3.converted(to: .sRGB).converted(to: .displayP3)
        #expect(roundTrip.gamut == .displayP3)
        #expect(abs(roundTrip.red - inGamutP3.red) < 0.01)
        #expect(abs(roundTrip.green - inGamutP3.green) < 0.01)
        #expect(abs(roundTrip.blue - inGamutP3.blue) < 0.01)
        #expect(roundTrip.alpha == inGamutP3.alpha)

        let parsed = ManagedColor(hex: "#2E7CF6", gamut: .sRGB)
        #expect(parsed?.hexString == "#2E7CF6")
    }

    @Test("Palette supports drag reordering, scroll opacity adjustment, and JSON sharing")
    func paletteOperations() throws {
        var palette = ColorPalette()
        let firstID = palette.swatches[0].id
        palette.reorderSwatch(from: 0, to: 3)
        #expect(palette.swatches[2].id == firstID)

        palette.adjustSwatchOpacity(id: firstID, delta: -0.3)
        #expect(abs(palette.swatches[2].color.alpha - 0.7) < 0.001)

        palette.setColor(.studioEmerald, for: .arrow)
        let data = try palette.exportJSON()
        let restored = try ColorPalette.importJSON(data)
        #expect(restored.color(for: .arrow) == .studioEmerald)
        #expect(restored.swatches[2].id == firstID)
    }

    @Test("Distribution policy enforces Mac App Store sandbox boundaries")
    func distributionPolicy() {
        #expect(DistributionPolicy.isSupported(.screenCaptureKitWindows, in: .macAppStore))
        #expect(DistributionPolicy.isSupported(.carbonGlobalHotkeys, in: .macAppStore))
        #expect(DistributionPolicy.isSupported(.perAppHotkeyIgnore, in: .macAppStore))
        #expect(DistributionPolicy.isSupported(.storeKit2Monetization, in: .macAppStore))

        #expect(!DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: .macAppStore))
        #expect(!DistributionPolicy.isSupported(.eventTapHotCorners, in: .macAppStore))
        #expect(!DistributionPolicy.isSupported(.cliAutomation, in: .macAppStore))

        #expect(DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: .direct))
        #expect(DistributionPolicy.isSupported(.eventTapHotCorners, in: .direct))
        #expect(DistributionPolicy.isSupported(.cliAutomation, in: .direct))
        #expect(!DistributionPolicy.isSupported(.storeKit2Monetization, in: .direct))
    }
}
