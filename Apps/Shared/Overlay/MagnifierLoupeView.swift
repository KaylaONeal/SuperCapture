import AppKit
import CoreGraphics
import SuperCaptureCore
import SwiftUI

public struct MagnifierLoupeView: View {
    public let sourceImage: CGImage?
    public let cursorPixel: PixelPoint
    public let sampledColor: ManagedColor
    public let config: MagnifierConfig
    public let unit: SizeUnit
    public let selectionSizeLabel: String?

    private let loupeWidth: CGFloat = 148
    private let loupeViewportHeight: CGFloat = 112

    public init(
        sourceImage: CGImage?,
        cursorPixel: PixelPoint,
        sampledColor: ManagedColor,
        config: MagnifierConfig,
        unit: SizeUnit,
        selectionSizeLabel: String? = nil
    ) {
        self.sourceImage = sourceImage
        self.cursorPixel = cursorPixel
        self.sampledColor = sampledColor
        self.config = config
        self.unit = unit
        self.selectionSizeLabel = selectionSizeLabel
    }

    public var body: some View {
        if config.isHidden {
            EmptyView()
        } else {
            VStack(spacing: 0) {
                viewportSection
                    .frame(width: loupeWidth, height: loupeViewportHeight)

                Rectangle()
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 0.5)

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(StudioTheme.color(from: sampledColor))
                            .frame(width: 12, height: 12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.38), lineWidth: 0.75)
                            )
                        Text(formattedColorText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 2)
                        Text("\(config.zoomFactor)×")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.55))
                    }

                    if config.showCoordinates {
                        HStack(spacing: 6) {
                            Text("X \(cursorPixel.x)  Y \(cursorPixel.y)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.74))
                                .monospacedDigit()
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }

                    if let selectionSizeLabel {
                        HStack(spacing: 4) {
                            Image(systemName: "viewfinder")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(StudioTheme.amber)
                            Text(selectionSizeLabel)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(StudioTheme.amber)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(width: loupeWidth, alignment: .leading)
                .background(StudioTheme.obsidianSurface.opacity(0.92))
            }
            .clipShape(RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: StudioTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.42), radius: 14, y: 6)
        }
    }

    @ViewBuilder
    private var viewportSection: some View {
        let content = ZStack {
            if let cropped = croppedLoupeImage() {
                Image(decorative: cropped, scale: 1.0)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFill()
            } else {
                StudioTheme.obsidianSurface
            }

            if config.showCrosshair {
                CrosshairOverlay()
            }
        }

        switch config.shape {
        case .circle:
            ZStack {
                StudioTheme.obsidianSurface
                content
                    .frame(width: 96, height: 96)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
            }
        case .roundedSquare:
            content
                .clipped()
        }
    }

    private var formattedColorText: String {
        switch config.colorFormat {
        case .hex:
            sampledColor.converted(to: .sRGB).hexString
        case .rgb:
            sampledColor.converted(to: .sRGB).rgbString
        case .hsl:
            sampledColor.converted(to: .sRGB).hslString
        }
    }

    private func croppedLoupeImage() -> CGImage? {
        guard let sourceImage else { return nil }
        let span = max(9, Int(loupeWidth) / max(1, config.zoomFactor))
        let half = span / 2
        let rect = CGRect(
            x: max(0, min(sourceImage.width - span, cursorPixel.x - half)),
            y: max(0, min(sourceImage.height - span, cursorPixel.y - half)),
            width: min(span, sourceImage.width),
            height: min(span, sourceImage.height)
        )
        return sourceImage.cropping(to: rect)
    }
}

private struct CrosshairOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let midX = geo.size.width / 2
            let midY = geo.size.height / 2
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: midX, y: 0))
                    p.addLine(to: CGPoint(x: midX, y: geo.size.height))
                    p.move(to: CGPoint(x: 0, y: midY))
                    p.addLine(to: CGPoint(x: geo.size.width, y: midY))
                }
                .stroke(StudioTheme.amber.opacity(0.68), lineWidth: 0.75)

                Rectangle()
                    .stroke(StudioTheme.amber, lineWidth: 1.5)
                    .frame(width: 9, height: 9)
                    .position(x: midX, y: midY)
            }
        }
    }
}
