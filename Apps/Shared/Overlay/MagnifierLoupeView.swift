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
                ZStack {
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
                .frame(width: 132, height: 108)
                .clipShape(loupeClipShape)
                .overlay(
                    loupeOverlayStroke
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(StudioTheme.color(from: sampledColor))
                            .frame(width: 12, height: 12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(Color.white.opacity(0.35), lineWidth: 0.75)
                            )
                        Text(formattedColorText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    if config.showCoordinates {
                        HStack(spacing: 8) {
                            Text("(\(cursorPixel.x), \(cursorPixel.y))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.76))
                                .monospacedDigit()
                            if let selectionSizeLabel {
                                Text(selectionSizeLabel)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(StudioTheme.amber)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(width: 132, alignment: .leading)
                .background(StudioTheme.obsidianSurface.opacity(0.95))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        }
    }

    @ViewBuilder
    private var loupeOverlayStroke: some View {
        switch config.shape {
        case .circle:
            Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
        case .roundedSquare:
            Rectangle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        }
    }

    private var loupeClipShape: AnyShape {
        switch config.shape {
        case .circle:
            AnyShape(Circle())
        case .roundedSquare:
            AnyShape(Rectangle())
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
        let span = max(9, 132 / max(1, config.zoomFactor))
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
                .stroke(StudioTheme.amber.opacity(0.75), lineWidth: 1)

                Rectangle()
                    .stroke(StudioTheme.amber, lineWidth: 1.5)
                    .frame(width: 9, height: 9)
                    .position(x: midX, y: midY)
            }
        }
    }
}
