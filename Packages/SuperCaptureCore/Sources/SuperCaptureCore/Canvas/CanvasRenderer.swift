import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO

public enum CanvasRenderError: Error, Equatable, Sendable {
    case invalidCanvasSize(PixelSize)
    case contextCreationFailed
    case imageCreationFailed
    case invalidCropRect(PixelRect)
    case encodingFailed(ExportImageFormat)
}

private final class SendableCIContextBox: @unchecked Sendable {
    let context: CIContext

    init() {
        self.context = CIContext(options: [.useSoftwareRenderer: false])
    }
}

public struct CanvasRenderer: Sendable {
    private let ciContextBox: SendableCIContextBox

    public init() {
        self.ciContextBox = SendableCIContextBox()
    }

    public func render(
        baseImage: CGImage?,
        document: AnnotationDocument,
        forExport: Bool = false
    ) throws -> CGImage {
        let scale = document.scaleFactor.rawValue
        let colorSpace = Self.cgColorSpace(for: document.colorGamut)

        let pixelSize: PixelSize
        if document.logicalSize.width > 0 && document.logicalSize.height > 0 {
            pixelSize = document.pixelSize
        } else if let baseImage {
            pixelSize = PixelSize(width: baseImage.width, height: baseImage.height)
        } else {
            throw CanvasRenderError.invalidCanvasSize(.zero)
        }

        guard pixelSize.width > 0, pixelSize.height > 0 else {
            throw CanvasRenderError.invalidCanvasSize(pixelSize)
        }

        let logicalSize = DisplayCoordinateSpace.toDisplaySize(pixelSize, scale: document.scaleFactor)
        let baseLayer = try makeBaseImage(
            baseImage: baseImage,
            pixelSize: pixelSize,
            scale: scale,
            presentation: document.presentation,
            colorSpace: colorSpace,
            forExport: forExport
        )

        let annotationContext = try makeBitmapContext(
            width: pixelSize.width,
            height: pixelSize.height,
            colorSpace: colorSpace
        )

        annotationContext.saveGState()
        annotationContext.translateBy(x: 0, y: CGFloat(pixelSize.height))
        annotationContext.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))

        for node in document.orderedNodes {
            try drawNode(
                node,
                into: annotationContext,
                baseLayer: baseLayer,
                logicalSize: logicalSize,
                pixelSize: pixelSize,
                scale: scale,
                colorSpace: colorSpace
            )
        }
        annotationContext.restoreGState()

        guard let annotationImage = annotationContext.makeImage() else {
            throw CanvasRenderError.imageCreationFailed
        }

        let compositeContext = try makeBitmapContext(
            width: pixelSize.width,
            height: pixelSize.height,
            colorSpace: colorSpace
        )
        let fullPixelRect = CGRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height)
        compositeContext.draw(baseLayer, in: fullPixelRect)
        compositeContext.draw(annotationImage, in: fullPixelRect)

        guard var composited = compositeContext.makeImage() else {
            throw CanvasRenderError.imageCreationFailed
        }

        if let cropRect = document.presentation.cropRect {
            let bounds = CGRect(x: 0, y: 0, width: composited.width, height: composited.height)
            let clamped = cropRect.cgRect.intersection(bounds).integral
            guard !clamped.isEmpty, let cropped = composited.cropping(to: clamped) else {
                throw CanvasRenderError.invalidCropRect(cropRect)
            }
            composited = cropped
        }

        if document.presentation.grayscale || document.presentation.colorInverted {
            composited = try applyColorAdjustments(
                to: composited,
                grayscale: document.presentation.grayscale,
                invert: document.presentation.colorInverted,
                colorSpace: colorSpace
            )
        }

        return try applyPresentationChrome(
            to: composited,
            presentation: document.presentation,
            scale: scale,
            colorSpace: colorSpace
        )
    }

    public func encode(
        _ image: CGImage,
        format: ExportImageFormat,
        quality: Double = 0.92
    ) throws -> Data {
        let clampedQuality = min(max(quality, 0.1), 1.0)
        let targetImage: CGImage
        if format == .jpeg {
            targetImage = try flattenAlphaForJPEG(image)
        } else {
            targetImage = image
        }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            format.utiIdentifier as CFString,
            1,
            nil
        ) else {
            throw CanvasRenderError.encodingFailed(format)
        }

        var properties: [CFString: Any] = [:]
        if format == .jpeg || format == .heic {
            properties[kCGImageDestinationLossyCompressionQuality] = clampedQuality
        }

        CGImageDestinationAddImage(destination, targetImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CanvasRenderError.encodingFailed(format)
        }
        return data as Data
    }

    public func samplePixelColor(
        in image: CGImage,
        at pixelPoint: PixelPoint,
        gamut: ColorGamut = .displayP3
    ) -> ManagedColor? {
        guard pixelPoint.x >= 0, pixelPoint.x < image.width,
              pixelPoint.y >= 0, pixelPoint.y < image.height else {
            return nil
        }
        let cropRect = CGRect(x: pixelPoint.x, y: pixelPoint.y, width: 1, height: 1)
        guard let pixelImage = image.cropping(to: cropRect) else {
            return nil
        }

        var bytes = [UInt8](repeating: 0, count: 4)
        let colorSpace = Self.cgColorSpace(for: gamut)
        guard let ctx = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
        ctx.draw(pixelImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))

        let a = Double(bytes[3]) / 255.0
        if bytes[3] == 0 {
            return ManagedColor(red: 0, green: 0, blue: 0, alpha: 0, gamut: gamut)
        }
        let r = min(1.0, (Double(bytes[0]) / 255.0) / a)
        let g = min(1.0, (Double(bytes[1]) / 255.0) / a)
        let b = min(1.0, (Double(bytes[2]) / 255.0) / a)
        return ManagedColor(red: r, green: g, blue: b, alpha: a, gamut: gamut)
    }

    private static func cgColorSpace(for gamut: ColorGamut) -> CGColorSpace {
        let name = gamut == .displayP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB
        return CGColorSpace(name: name) ?? CGColorSpaceCreateDeviceRGB()
    }

    private func makeBitmapContext(
        width: Int,
        height: Int,
        colorSpace: CGColorSpace
    ) throws -> CGContext {
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw CanvasRenderError.contextCreationFailed
        }
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        return ctx
    }

    private func makeBaseImage(
        baseImage: CGImage?,
        pixelSize: PixelSize,
        scale: Double,
        presentation: CanvasPresentation,
        colorSpace: CGColorSpace,
        forExport: Bool
    ) throws -> CGImage {
        let ctx = try makeBitmapContext(width: pixelSize.width, height: pixelSize.height, colorSpace: colorSpace)
        let fullRect = CGRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height)

        switch presentation.whiteboardMode {
        case let .opaque(color):
            ctx.setFillColor(color.cgColor)
            ctx.fill(fullRect)
        case .transparent:
            if !forExport {
                drawAlphaBackground(presentation.alphaBackground, in: fullRect, scale: scale, colorSpace: colorSpace, context: ctx)
            }
        case .none:
            switch presentation.alphaBackground {
            case let .solid(color):
                ctx.setFillColor(color.cgColor)
                ctx.fill(fullRect)
            case .checkerboard:
                if !forExport {
                    drawAlphaBackground(.checkerboard, in: fullRect, scale: scale, colorSpace: colorSpace, context: ctx)
                }
            case .transparent:
                break
            }
            if let baseImage {
                ctx.draw(baseImage, in: fullRect)
            }
        }

        guard let image = ctx.makeImage() else {
            throw CanvasRenderError.imageCreationFailed
        }
        return image
    }

    private func drawAlphaBackground(
        _ mode: AlphaBackgroundMode,
        in rect: CGRect,
        scale: Double,
        colorSpace: CGColorSpace,
        context: CGContext
    ) {
        switch mode {
        case .transparent:
            break
        case let .solid(color):
            context.setFillColor(color.cgColor)
            context.fill(rect)
        case .checkerboard:
            let light = CGColor(colorSpace: colorSpace, components: [0.94, 0.94, 0.95, 1.0])
                ?? CGColor(gray: 0.94, alpha: 1.0)
            let dark = CGColor(colorSpace: colorSpace, components: [0.82, 0.82, 0.84, 1.0])
                ?? CGColor(gray: 0.82, alpha: 1.0)
            let tile = max(4.0, (8.0 * scale).rounded())
            context.setFillColor(light)
            context.fill(rect)
            context.setFillColor(dark)
            let cols = Int(ceil(rect.width / tile))
            let rows = Int(ceil(rect.height / tile))
            for row in 0..<rows {
                for col in 0..<cols where (row + col).isMultiple(of: 2) {
                    context.fill(CGRect(x: Double(col) * tile, y: Double(row) * tile, width: tile, height: tile))
                }
            }
        }
    }

    private func makeCurrentComposite(
        baseLayer: CGImage,
        annotationContext: CGContext,
        pixelSize: PixelSize,
        colorSpace: CGColorSpace
    ) throws -> CGImage {
        let temp = try makeBitmapContext(width: pixelSize.width, height: pixelSize.height, colorSpace: colorSpace)
        let fullRect = CGRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height)
        temp.draw(baseLayer, in: fullRect)
        if let currentAnnotations = annotationContext.makeImage() {
            temp.draw(currentAnnotations, in: fullRect)
        }
        guard let snapshot = temp.makeImage() else {
            throw CanvasRenderError.imageCreationFailed
        }
        return snapshot
    }

    private func drawNode(
        _ node: AnnotationNode,
        into ctx: CGContext,
        baseLayer: CGImage,
        logicalSize: DisplaySize,
        pixelSize: PixelSize,
        scale: Double,
        colorSpace: CGColorSpace
    ) throws {
        let bounds = node.geometry.boundingRect
        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        switch node.geometry {
        case let .mosaic(region, blockSize):
            let snapshot = try makeCurrentComposite(
                baseLayer: baseLayer,
                annotationContext: ctx,
                pixelSize: pixelSize,
                colorSpace: colorSpace
            )
            let filtered = try applyFilter(
                named: "CIPixellate",
                parameters: [
                    kCIInputScaleKey: max(2.0, blockSize * scale),
                    kCIInputCenterKey: CIVector(x: 0, y: 0)
                ],
                to: snapshot,
                colorSpace: colorSpace
            )
            drawMaskedFilteredImage(
                filtered,
                region: region,
                rotationRadians: node.rotationRadians,
                rotationCenter: center,
                opacity: node.opacity,
                logicalSize: logicalSize,
                context: ctx
            )
            return

        case let .blur(region, radius):
            let snapshot = try makeCurrentComposite(
                baseLayer: baseLayer,
                annotationContext: ctx,
                pixelSize: pixelSize,
                colorSpace: colorSpace
            )
            let filtered = try applyFilter(
                named: "CIGaussianBlur",
                parameters: [kCIInputRadiusKey: max(1.0, radius * scale)],
                to: snapshot,
                colorSpace: colorSpace
            )
            drawMaskedFilteredImage(
                filtered,
                region: region,
                rotationRadians: node.rotationRadians,
                rotationCenter: center,
                opacity: node.opacity,
                logicalSize: logicalSize,
                context: ctx
            )
            return

        case let .magnify(lensCenter, radius, zoomFactor, borderColor):
            let snapshot = try makeCurrentComposite(
                baseLayer: baseLayer,
                annotationContext: ctx,
                pixelSize: pixelSize,
                colorSpace: colorSpace
            )
            drawMagnifyLens(
                snapshot: snapshot,
                center: lensCenter,
                radius: radius,
                zoomFactor: max(1.1, zoomFactor),
                borderColor: borderColor,
                opacity: node.opacity,
                logicalSize: logicalSize,
                context: ctx
            )
            return

        case let .eraser(region):
            ctx.saveGState()
            ctx.setBlendMode(.clear)
            fillOrStrokeMaskedRegion(region, color: CGColor(gray: 0, alpha: 1), context: ctx)
            ctx.restoreGState()
            return

        default:
            break
        }

        ctx.saveGState()
        ctx.setAlpha(CGFloat(node.opacity))
        if node.rotationRadians != 0 {
            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: CGFloat(node.rotationRadians))
            ctx.translateBy(x: -center.x, y: -center.y)
        }

        switch node.geometry {
        case let .rectangle(rect, cornerRadius, style, fillColor):
            let r = min(max(0, cornerRadius), min(rect.size.width, rect.size.height) / 2)
            let path = CGPath(roundedRect: rect.cgRect, cornerWidth: r, cornerHeight: r, transform: nil)
            if let fillColor {
                ctx.addPath(path)
                ctx.setFillColor(fillColor.cgColor)
                ctx.fillPath()
            }
            applyStrokeStyle(style, lineJoin: r > 0 ? .round : .miter, context: ctx)
            ctx.addPath(path)
            ctx.strokePath()

        case let .ellipse(rect, style, fillColor):
            let path = CGPath(ellipseIn: rect.cgRect, transform: nil)
            if let fillColor {
                ctx.addPath(path)
                ctx.setFillColor(fillColor.cgColor)
                ctx.fillPath()
            }
            applyStrokeStyle(style, lineJoin: .round, context: ctx)
            ctx.addPath(path)
            ctx.strokePath()

        case let .line(start, end, style):
            applyStrokeStyle(style, lineJoin: .round, context: ctx)
            ctx.move(to: start.cgPoint)
            ctx.addLine(to: end.cgPoint)
            ctx.strokePath()

        case let .lineStrip(points, style):
            drawPolyline(points, style: style, smoothed: false, context: ctx)

        case let .arrow(start, end, headStyle, style):
            drawArrow(start: start, end: end, headStyle: headStyle, style: style, context: ctx)

        case let .pencil(points, style):
            drawPolyline(points, style: style, smoothed: true, context: ctx)

        case let .marker(region, color):
            ctx.saveGState()
            ctx.setAlpha(CGFloat(node.opacity * color.alpha))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            fillOrStrokeMaskedRegion(region, color: color.withAlpha(1.0).cgColor, context: ctx)
            ctx.endTransparencyLayer()
            ctx.restoreGState()

        case let .text(origin, content, style, measuredSize):
            drawText(origin: origin, content: content, style: style, measuredSize: measuredSize, context: ctx)

        case let .counter(badgeCenter, number, radius, fillColor, textColor):
            drawCounterBadge(center: badgeCenter, number: number, radius: radius, fillColor: fillColor, textColor: textColor, context: ctx)

        case .mosaic, .blur, .magnify, .eraser:
            break
        }

        ctx.restoreGState()
    }

    private func applyStrokeStyle(_ style: StrokeStyleSpec, lineJoin: CGLineJoin, context: CGContext) {
        context.setStrokeColor(style.color.cgColor)
        context.setLineWidth(CGFloat(style.lineWidth))
        context.setLineCap(.round)
        context.setLineJoin(lineJoin)
        switch style.pattern {
        case .solid:
            context.setLineDash(phase: 0, lengths: [])
        case let .dashed(dash, gap):
            context.setLineDash(phase: 0, lengths: [CGFloat(max(1, dash)), CGFloat(max(1, gap))])
        }
    }

    private func drawPolyline(_ points: [DisplayPoint], style: StrokeStyleSpec, smoothed: Bool, context: CGContext) {
        guard let first = points.first else { return }
        if points.count == 1 {
            let r = style.lineWidth / 2
            context.setFillColor(style.color.cgColor)
            context.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
            return
        }
        applyStrokeStyle(style, lineJoin: .round, context: context)
        context.move(to: first.cgPoint)
        if smoothed && points.count >= 3 {
            for i in 1..<(points.count - 1) {
                let current = points[i].cgPoint
                let next = points[i + 1].cgPoint
                let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
                context.addQuadCurve(to: mid, control: current)
            }
            if let last = points.last {
                context.addLine(to: last.cgPoint)
            }
        } else {
            for pt in points.dropFirst() {
                context.addLine(to: pt.cgPoint)
            }
        }
        context.strokePath()
    }

    private func drawArrow(
        start: DisplayPoint,
        end: DisplayPoint,
        headStyle: ArrowHeadStyle,
        style: StrokeStyleSpec,
        context: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.001 else { return }

        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux
        let headLen = min(length * 0.45, max(12.0, style.lineWidth * 3.8))
        let headHalfW = headLen * 0.48

        switch headStyle {
        case .singleOpen:
            applyStrokeStyle(style, lineJoin: .round, context: context)
            context.move(to: start.cgPoint)
            context.addLine(to: end.cgPoint)
            context.strokePath()
            drawOpenArrowHead(tip: end, ux: ux, uy: uy, px: px, py: py, headLen: headLen, headHalfW: headHalfW, style: style, context: context)

        case .singleFilled:
            let shaftEnd = CGPoint(x: end.x - ux * headLen * 0.72, y: end.y - uy * headLen * 0.72)
            applyStrokeStyle(style, lineJoin: .round, context: context)
            context.move(to: start.cgPoint)
            context.addLine(to: shaftEnd)
            context.strokePath()
            drawFilledArrowHead(tip: end, ux: ux, uy: uy, px: px, py: py, headLen: headLen, headHalfW: headHalfW, color: style.color.cgColor, context: context)

        case .bidirectionalOpen:
            applyStrokeStyle(style, lineJoin: .round, context: context)
            context.move(to: start.cgPoint)
            context.addLine(to: end.cgPoint)
            context.strokePath()
            drawOpenArrowHead(tip: end, ux: ux, uy: uy, px: px, py: py, headLen: headLen, headHalfW: headHalfW, style: style, context: context)
            drawOpenArrowHead(tip: start, ux: -ux, uy: -uy, px: -px, py: -py, headLen: headLen, headHalfW: headHalfW, style: style, context: context)

        case .bidirectionalFilled:
            let shaftStart = CGPoint(x: start.x + ux * headLen * 0.72, y: start.y + uy * headLen * 0.72)
            let shaftEnd = CGPoint(x: end.x - ux * headLen * 0.72, y: end.y - uy * headLen * 0.72)
            applyStrokeStyle(style, lineJoin: .round, context: context)
            context.move(to: shaftStart)
            context.addLine(to: shaftEnd)
            context.strokePath()
            drawFilledArrowHead(tip: end, ux: ux, uy: uy, px: px, py: py, headLen: headLen, headHalfW: headHalfW, color: style.color.cgColor, context: context)
            drawFilledArrowHead(tip: start, ux: -ux, uy: -uy, px: -px, py: -py, headLen: headLen, headHalfW: headHalfW, color: style.color.cgColor, context: context)

        case .tapered:
            let tailW = max(1.0, style.lineWidth * 0.25)
            let neckW = max(2.5, style.lineWidth * 0.75)
            let wingW = max(headHalfW, neckW * 2.1)
            let neckX = end.x - ux * headLen
            let neckY = end.y - uy * headLen

            context.setFillColor(style.color.cgColor)
            context.move(to: CGPoint(x: start.x + px * tailW, y: start.y + py * tailW))
            context.addLine(to: CGPoint(x: neckX + px * neckW, y: neckY + py * neckW))
            context.addLine(to: CGPoint(x: neckX + px * wingW, y: neckY + py * wingW))
            context.addLine(to: end.cgPoint)
            context.addLine(to: CGPoint(x: neckX - px * wingW, y: neckY - py * wingW))
            context.addLine(to: CGPoint(x: neckX - px * neckW, y: neckY - py * neckW))
            context.addLine(to: CGPoint(x: start.x - px * tailW, y: start.y - py * tailW))
            context.closePath()
            context.fillPath()
        }
    }

    private func drawOpenArrowHead(
        tip: DisplayPoint,
        ux: Double,
        uy: Double,
        px: Double,
        py: Double,
        headLen: Double,
        headHalfW: Double,
        style: StrokeStyleSpec,
        context: CGContext
    ) {
        let left = CGPoint(x: tip.x - ux * headLen + px * headHalfW, y: tip.y - uy * headLen + py * headHalfW)
        let right = CGPoint(x: tip.x - ux * headLen - px * headHalfW, y: tip.y - uy * headLen - py * headHalfW)
        context.setStrokeColor(style.color.cgColor)
        context.setLineWidth(CGFloat(style.lineWidth))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineDash(phase: 0, lengths: [])
        context.move(to: left)
        context.addLine(to: tip.cgPoint)
        context.addLine(to: right)
        context.strokePath()
    }

    private func drawFilledArrowHead(
        tip: DisplayPoint,
        ux: Double,
        uy: Double,
        px: Double,
        py: Double,
        headLen: Double,
        headHalfW: Double,
        color: CGColor,
        context: CGContext
    ) {
        let left = CGPoint(x: tip.x - ux * headLen + px * headHalfW, y: tip.y - uy * headLen + py * headHalfW)
        let right = CGPoint(x: tip.x - ux * headLen - px * headHalfW, y: tip.y - uy * headLen - py * headHalfW)
        context.setFillColor(color)
        context.move(to: tip.cgPoint)
        context.addLine(to: left)
        context.addLine(to: right)
        context.closePath()
        context.fillPath()
    }

    private func makeRegionClipPath(_ region: MaskedRegionGeometry) -> CGPath? {
        switch region {
        case let .rectangle(rect):
            return CGPath(rect: rect.cgRect, transform: nil)
        case let .ellipse(rect):
            return CGPath(ellipseIn: rect.cgRect, transform: nil)
        case let .stroke(points, width):
            guard let first = points.first else { return nil }
            let raw = CGMutablePath()
            if points.count == 1 {
                let r = width / 2
                raw.addEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
                return raw
            }
            raw.move(to: first.cgPoint)
            for pt in points.dropFirst() {
                raw.addLine(to: pt.cgPoint)
            }
            return raw.copy(strokingWithWidth: CGFloat(max(1.0, width)), lineCap: .round, lineJoin: .round, miterLimit: 4)
        }
    }

    private func fillOrStrokeMaskedRegion(_ region: MaskedRegionGeometry, color: CGColor, context: CGContext) {
        switch region {
        case let .rectangle(rect):
            context.setFillColor(color)
            context.fill(rect.cgRect)
        case let .ellipse(rect):
            context.setFillColor(color)
            context.fillEllipse(in: rect.cgRect)
        case let .stroke(points, width):
            guard let first = points.first else { return }
            if points.count == 1 {
                let r = width / 2
                context.setFillColor(color)
                context.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
                return
            }
            context.setStrokeColor(color)
            context.setLineWidth(CGFloat(max(1.0, width)))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineDash(phase: 0, lengths: [])
            context.move(to: first.cgPoint)
            for pt in points.dropFirst() {
                context.addLine(to: pt.cgPoint)
            }
            context.strokePath()
        }
    }

    private func drawMaskedFilteredImage(
        _ filteredImage: CGImage,
        region: MaskedRegionGeometry,
        rotationRadians: Double,
        rotationCenter: CGPoint,
        opacity: Double,
        logicalSize: DisplaySize,
        context: CGContext
    ) {
        guard var clipPath = makeRegionClipPath(region) else { return }
        if rotationRadians != 0 {
            var transform = CGAffineTransform(translationX: rotationCenter.x, y: rotationCenter.y)
                .rotated(by: CGFloat(rotationRadians))
                .translatedBy(x: -rotationCenter.x, y: -rotationCenter.y)
            if let rotated = clipPath.copy(using: &transform) {
                clipPath = rotated
            }
        }
        context.saveGState()
        context.setAlpha(CGFloat(opacity))
        context.addPath(clipPath)
        context.clip()
        drawImageTopLeft(filteredImage, in: CGRect(origin: .zero, size: logicalSize.cgSize), context: context)
        context.restoreGState()
    }

    private func drawMagnifyLens(
        snapshot: CGImage,
        center: DisplayPoint,
        radius: Double,
        zoomFactor: Double,
        borderColor: ManagedColor,
        opacity: Double,
        logicalSize: DisplaySize,
        context: CGContext
    ) {
        let lensRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let lensPath = CGPath(ellipseIn: lensRect, transform: nil)

        context.saveGState()
        context.setAlpha(CGFloat(opacity))

        context.saveGState()
        context.addPath(lensPath)
        context.clip()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: CGFloat(zoomFactor), y: CGFloat(zoomFactor))
        context.translateBy(x: -center.x, y: -center.y)
        drawImageTopLeft(snapshot, in: CGRect(origin: .zero, size: logicalSize.cgSize), context: context)
        context.restoreGState()

        let crossHalf = min(8.0, radius * 0.22)
        context.setStrokeColor(borderColor.cgColor)
        context.setLineWidth(1.25)
        context.setLineDash(phase: 0, lengths: [])
        context.move(to: CGPoint(x: center.x - crossHalf, y: center.y))
        context.addLine(to: CGPoint(x: center.x + crossHalf, y: center.y))
        context.move(to: CGPoint(x: center.x, y: center.y - crossHalf))
        context.addLine(to: CGPoint(x: center.x, y: center.y + crossHalf))
        context.strokePath()

        context.setStrokeColor(borderColor.cgColor)
        context.setLineWidth(CGFloat(max(2.0, radius * 0.06)))
        context.addPath(lensPath)
        context.strokePath()
        context.restoreGState()
    }

    private func drawText(
        origin: DisplayPoint,
        content: String,
        style: TextStyleSpec,
        measuredSize: DisplaySize,
        context: CGContext
    ) {
        guard !content.isEmpty else { return }
        let font = makeFont(size: style.fontSize, isBold: style.isBold)
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let ctLines: [CTLine] = lines.map { lineText in
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorFromContextAttributeName: kCFBooleanTrue as Any
            ]
            let attributed = CFAttributedStringCreate(nil, lineText as CFString, attrs as CFDictionary)!
            return CTLineCreateWithAttributedString(attributed)
        }

        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let leading = CTFontGetLeading(font)
        let lineHeight = max(ascent + descent + leading, CGFloat(style.fontSize) * 1.2)
        let maxLineWidth = ctLines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
        let boxWidth = max(measuredSize.width, maxLineWidth)
        let boxHeight = max(measuredSize.height, Double(lineHeight) * Double(ctLines.count))

        if let fillBackground = style.fillBackground {
            let padX = 6.0
            let padY = 4.0
            let bgRect = CGRect(
                x: origin.x - padX,
                y: origin.y - padY,
                width: boxWidth + padX * 2,
                height: boxHeight + padY * 2
            )
            let bgPath = CGPath(roundedRect: bgRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
            context.setFillColor(fillBackground.cgColor)
            context.addPath(bgPath)
            context.fillPath()
        }

        for (index, ctLine) in ctLines.enumerated() {
            let baselineY = origin.y + Double(ascent) + Double(index) * Double(lineHeight)
            context.saveGState()
            context.translateBy(x: origin.x, y: baselineY)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity

            if let outlineColor = style.outlineColor, style.outlineWidth > 0 {
                context.setTextDrawingMode(.stroke)
                context.setLineWidth(CGFloat(style.outlineWidth * 2.0))
                context.setLineJoin(.round)
                context.setStrokeColor(outlineColor.cgColor)
                context.textPosition = .zero
                CTLineDraw(ctLine, context)
            }

            context.setTextDrawingMode(.fill)
            context.setFillColor(style.textColor.cgColor)
            context.textPosition = .zero
            CTLineDraw(ctLine, context)
            context.restoreGState()
        }
    }

    private func drawCounterBadge(
        center: DisplayPoint,
        number: Int,
        radius: Double,
        fillColor: ManagedColor,
        textColor: ManagedColor,
        context: CGContext
    ) {
        let badgeRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.setFillColor(fillColor.cgColor)
        context.fillEllipse(in: badgeRect)

        let font = makeFont(size: max(10, radius * 1.15), isBold: true)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorFromContextAttributeName: kCFBooleanTrue as Any
        ]
        let attributed = CFAttributedStringCreate(nil, "\(number)" as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attributed)
        let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.setTextDrawingMode(.fill)
        context.setFillColor(textColor.cgColor)
        context.textPosition = CGPoint(
            x: -glyphBounds.midX,
            y: -glyphBounds.midY
        )
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private func makeFont(size: Double, isBold: Bool) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, CGFloat(size), nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, CGFloat(size), nil)
        if isBold,
           let bold = CTFontCreateCopyWithSymbolicTraits(base, CGFloat(size), nil, .boldTrait, .boldTrait) {
            return bold
        }
        return base
    }

    private func drawImageTopLeft(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private func applyFilter(
        named filterName: String,
        parameters: [String: Any],
        to image: CGImage,
        colorSpace: CGColorSpace
    ) throws -> CGImage {
        let source = CIImage(cgImage: image)
        let output = source
            .clampedToExtent()
            .applyingFilter(filterName, parameters: parameters)
            .cropped(to: source.extent)
        guard let result = ciContextBox.context.createCGImage(
            output,
            from: source.extent,
            format: .RGBA8,
            colorSpace: colorSpace
        ) else {
            throw CanvasRenderError.imageCreationFailed
        }
        return result
    }

    private func applyColorAdjustments(
        to image: CGImage,
        grayscale: Bool,
        invert: Bool,
        colorSpace: CGColorSpace
    ) throws -> CGImage {
        let source = CIImage(cgImage: image)
        var current = source
        if grayscale {
            current = current.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.0])
        }
        if invert {
            current = current.applyingFilter("CIColorInvert")
        }
        guard let result = ciContextBox.context.createCGImage(
            current,
            from: source.extent,
            format: .RGBA8,
            colorSpace: colorSpace
        ) else {
            throw CanvasRenderError.imageCreationFailed
        }
        return result
    }

    private func applyPresentationChrome(
        to image: CGImage,
        presentation: CanvasPresentation,
        scale: Double,
        colorSpace: CGColorSpace
    ) throws -> CGImage {
        let padPx = presentation.shadow.isEnabled ? Int((presentation.shadow.padding * scale).rounded()) : 0
        let cornerPx = CGFloat(presentation.cornerRadius * scale)
        let borderPx = presentation.border.isEnabled ? CGFloat(presentation.border.width * scale) : 0

        if padPx == 0 && cornerPx <= 0 && borderPx <= 0 {
            return image
        }

        let outW = image.width + padPx * 2
        let outH = image.height + padPx * 2
        let ctx = try makeBitmapContext(width: outW, height: outH, colorSpace: colorSpace)
        let contentRect = CGRect(x: padPx, y: padPx, width: image.width, height: image.height)
        let r = min(cornerPx, min(contentRect.width, contentRect.height) / 2)
        let clipPath = CGPath(roundedRect: contentRect, cornerWidth: r, cornerHeight: r, transform: nil)

        ctx.saveGState()
        if presentation.shadow.isEnabled {
            let shadowColor = CGColor(
                colorSpace: colorSpace,
                components: [0, 0, 0, CGFloat(presentation.shadow.opacity)]
            ) ?? CGColor(gray: 0, alpha: CGFloat(presentation.shadow.opacity))
            ctx.setShadow(
                offset: CGSize(width: 0, height: -CGFloat(presentation.shadow.offsetY * scale)),
                blur: CGFloat(presentation.shadow.radius * scale),
                color: shadowColor
            )
        }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()
        ctx.draw(image, in: contentRect)
        ctx.restoreGState()
        ctx.endTransparencyLayer()
        ctx.restoreGState()

        if borderPx > 0 {
            let insetRect = contentRect.insetBy(dx: borderPx / 2, dy: borderPx / 2)
            let borderRadius = max(0, r - borderPx / 2)
            let borderPath = CGPath(roundedRect: insetRect, cornerWidth: borderRadius, cornerHeight: borderRadius, transform: nil)
            ctx.setStrokeColor(presentation.border.color.cgColor)
            ctx.setLineWidth(borderPx)
            ctx.addPath(borderPath)
            ctx.strokePath()
        }

        guard let finalImage = ctx.makeImage() else {
            throw CanvasRenderError.imageCreationFailed
        }
        return finalImage
    }

    private func flattenAlphaForJPEG(_ image: CGImage) throws -> CGImage {
        let colorSpace = image.colorSpace ?? Self.cgColorSpace(for: .displayP3)
        guard let ctx = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw CanvasRenderError.contextCreationFailed
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1]) ?? CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        guard let flattened = ctx.makeImage() else {
            throw CanvasRenderError.imageCreationFailed
        }
        return flattened
    }
}
