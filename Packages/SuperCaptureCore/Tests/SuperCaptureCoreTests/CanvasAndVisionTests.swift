import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
@testable import SuperCaptureCore

@Suite("Canvas, Renderer, Vision, and Capture Session")
struct CanvasAndVisionTests {
    private let renderer = CanvasRenderer()
    private let analyzer = VisionAnalyzer()

    private func makeDocument(
        width: Double = 200,
        height: Double = 200,
        scale: ScaleFactor = .standard,
        gamut: ColorGamut = .displayP3,
        presentation: CanvasPresentation = CanvasPresentation(),
        nodes: [AnnotationNode] = []
    ) -> AnnotationDocument {
        AnnotationDocument(
            logicalSize: DisplaySize(width: width, height: height),
            scaleFactor: scale,
            colorGamut: gamut,
            sourceMetadata: CaptureSourceMetadata(
                captureKind: .region,
                sourceRect: PointRect(x: 0, y: 0, width: width, height: height)
            ),
            nodes: nodes,
            presentation: presentation
        )
    }

    private func makeSplitBaseImage(
        width: Int,
        height: Int,
        leftColor: ManagedColor,
        rightColor: ManagedColor,
        gamut: ColorGamut = .displayP3
    ) throws -> CGImage {
        let spaceName = gamut == .displayP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB
        let colorSpace = CGColorSpace(name: spaceName)!
        let ctx = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        ctx.setFillColor(leftColor.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        ctx.setFillColor(rightColor.cgColor)
        ctx.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return try #require(ctx.makeImage())
    }

    private func makeSolidBaseImage(
        width: Int,
        height: Int,
        color: ManagedColor,
        gamut: ColorGamut = .displayP3
    ) throws -> CGImage {
        try makeSplitBaseImage(width: width, height: height, leftColor: color, rightColor: color, gamut: gamut)
    }

    @Test("DocumentEditor supports retained-mode editing, undo/redo, history replay, rotated hit-testing, lasso select, and counter auto-increment")
    func documentEditorRetainedModeAndGeometry() throws {
        var editor = DocumentEditor(document: makeDocument(width: 600, height: 400))
        #expect(editor.historyCount == 1)
        #expect(!editor.canUndo)
        #expect(!editor.canRedo)
        #expect(editor.nextCounterNumber() == 1)

        let rectStyle = StrokeStyleSpec(color: .studioCrimson, sizeIndex: 2)
        let wideRectID = editor.addNode(
            AnnotationNode(
                geometry: .rectangle(
                    rect: PointRect(x: 100, y: 100, width: 200, height: 60),
                    cornerRadius: 4,
                    style: rectStyle,
                    fillColor: .studioCobalt
                )
            )
        )
        let counter1ID = editor.addNode(
            AnnotationNode(
                geometry: .counter(
                    center: DisplayPoint(x: 420, y: 120),
                    number: editor.nextCounterNumber(),
                    radius: 16,
                    fillColor: .studioCobalt,
                    textColor: .studioAlabaster
                )
            )
        )
        #expect(editor.nextCounterNumber() == 2)

        let counter2ID = editor.addNode(
            AnnotationNode(
                geometry: .counter(
                    center: DisplayPoint(x: 480, y: 120),
                    number: editor.nextCounterNumber(),
                    radius: 16,
                    fillColor: .studioEmerald,
                    textColor: .studioAlabaster
                )
            )
        )
        #expect(editor.nextCounterNumber() == 3)

        let moved = editor.moveNodes(ids: [wideRectID], dx: 20, dy: 10)
        let rotated = editor.rotateNode(id: wideRectID, radians: .pi / 2)
        let opacityUpdated = editor.setOpacity(id: wideRectID, opacity: 0.6)
        #expect(moved)
        #expect(rotated)
        #expect(opacityUpdated)

        let movedRectNode = try #require(editor.document.nodes.first(where: { $0.id == wideRectID }))
        #expect(abs(movedRectNode.geometry.boundingRect.midX - 220) < 0.001)
        #expect(abs(movedRectNode.geometry.boundingRect.midY - 140) < 0.001)
        #expect(abs(movedRectNode.opacity - 0.6) < 0.001)

        #expect(editor.hitTest(point: DisplayPoint(x: 220, y: 55), tolerance: 2) == wideRectID)
        #expect(editor.hitTest(point: DisplayPoint(x: 305, y: 140), tolerance: 2) == nil)

        let overlappingID = editor.addNode(
            AnnotationNode(
                geometry: .ellipse(
                    rect: PointRect(x: 195, y: 115, width: 50, height: 50),
                    style: StrokeStyleSpec(color: .studioAmber),
                    fillColor: .studioAmber
                )
            )
        )
        #expect(editor.hitTest(point: DisplayPoint(x: 220, y: 140), tolerance: 2) == overlappingID)
        let broughtToFront = editor.bringToFront(id: wideRectID)
        #expect(broughtToFront)
        #expect(editor.hitTest(point: DisplayPoint(x: 220, y: 140), tolerance: 2) == wideRectID)
        let sentToBack = editor.sendToBack(id: wideRectID)
        #expect(sentToBack)
        #expect(editor.hitTest(point: DisplayPoint(x: 220, y: 140), tolerance: 2) == overlappingID)

        let lasso = [
            DisplayPoint(x: 160, y: 20),
            DisplayPoint(x: 280, y: 20),
            DisplayPoint(x: 280, y: 260),
            DisplayPoint(x: 160, y: 260)
        ]
        let lassoSelection = editor.selectNodes(inLassoPolygon: lasso)
        #expect(lassoSelection == Set([wideRectID, overlappingID]))

        let totalSteps = editor.historyCount
        #expect(totalSteps >= 9)
        #expect(editor.snapshot(atStep: 0).nodes.isEmpty)
        #expect(editor.snapshot(atStep: 1).nodes.count == 1)
        #expect(editor.snapshot(atStep: 3).nodes.count == 3)

        let removed = editor.removeNodes(ids: [counter2ID])
        #expect(removed == 1)
        #expect(editor.nextCounterNumber() == 2)
        #expect(editor.canUndo)
        let undone = editor.undo()
        #expect(undone)
        #expect(editor.nextCounterNumber() == 3)
        #expect(editor.canRedo)
        let redone = editor.redo()
        #expect(redone)
        #expect(editor.nextCounterNumber() == 2)

        var updatedCounter = try #require(editor.document.nodes.first(where: { $0.id == counter1ID }))
        updatedCounter.geometry = .counter(
            center: DisplayPoint(x: 420, y: 120),
            number: 5,
            radius: 18,
            fillColor: .studioCrimson,
            textColor: .studioAlabaster
        )
        let counterUpdated = editor.updateNode(updatedCounter)
        #expect(counterUpdated)
        #expect(editor.nextCounterNumber() == 6)
    }

    @Test("CanvasRenderer preserves Display P3 and alters real rendered pixels for mosaic, blur, grayscale, and color inversion")
    func rendererEffectsAndColorSpace() throws {
        let pureRed = ManagedColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0, gamut: .displayP3)
        let pureBlue = ManagedColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0, gamut: .displayP3)
        let base = try makeSplitBaseImage(width: 200, height: 200, leftColor: pureRed, rightColor: pureBlue, gamut: .displayP3)

        let baselineDoc = makeDocument(width: 200, height: 200)
        let baselineImage = try renderer.render(baseImage: base, document: baselineDoc, forExport: true)
        #expect(baselineImage.width == 200)
        #expect(baselineImage.height == 200)
        #expect(baselineImage.colorSpace?.name == CGColorSpace.displayP3)

        let baselineLeft = try #require(renderer.samplePixelColor(in: baselineImage, at: PixelPoint(x: 96, y: 100), gamut: .displayP3))
        #expect(baselineLeft.red > 0.9 && baselineLeft.blue < 0.05)

        let mosaicNode = AnnotationNode(
            geometry: .mosaic(
                region: .rectangle(PointRect(x: 60, y: 60, width: 80, height: 80)),
                blockSize: 24
            )
        )
        let mosaicImage = try renderer.render(
            baseImage: base,
            document: makeDocument(width: 200, height: 200, nodes: [mosaicNode]),
            forExport: true
        )
        var changedPixelCount = 0
        for x in 86...114 {
            let before = try #require(renderer.samplePixelColor(in: baselineImage, at: PixelPoint(x: x, y: 100), gamut: .displayP3))
            let after = try #require(renderer.samplePixelColor(in: mosaicImage, at: PixelPoint(x: x, y: 100), gamut: .displayP3))
            if abs(before.red - after.red) > 0.5 || abs(before.blue - after.blue) > 0.5 {
                changedPixelCount += 1
            }
        }
        #expect(changedPixelCount >= 4)
        let outsideMosaic = try #require(renderer.samplePixelColor(in: mosaicImage, at: PixelPoint(x: 10, y: 10), gamut: .displayP3))
        #expect(outsideMosaic.red > 0.9 && outsideMosaic.blue < 0.05)

        let blurNode = AnnotationNode(
            geometry: .blur(
                region: .ellipse(PointRect(x: 60, y: 60, width: 80, height: 80)),
                radius: 12
            )
        )
        let blurImage = try renderer.render(
            baseImage: base,
            document: makeDocument(width: 200, height: 200, nodes: [blurNode]),
            forExport: true
        )
        let blurredEdge = try #require(renderer.samplePixelColor(in: blurImage, at: PixelPoint(x: 97, y: 100), gamut: .displayP3))
        #expect(blurredEdge.red > 0.25 && blurredEdge.blue > 0.15)
        let unblurredCorner = try #require(renderer.samplePixelColor(in: blurImage, at: PixelPoint(x: 10, y: 10), gamut: .displayP3))
        #expect(unblurredCorner.red > 0.9 && unblurredCorner.blue < 0.05)

        let grayDoc = makeDocument(width: 200, height: 200, presentation: CanvasPresentation(grayscale: true))
        let grayImage = try renderer.render(baseImage: base, document: grayDoc, forExport: true)
        let graySample = try #require(renderer.samplePixelColor(in: grayImage, at: PixelPoint(x: 40, y: 100), gamut: .displayP3))
        #expect(abs(graySample.red - graySample.green) < 0.04)
        #expect(abs(graySample.green - graySample.blue) < 0.04)

        let invertDoc = makeDocument(width: 200, height: 200, presentation: CanvasPresentation(colorInverted: true))
        let invertImage = try renderer.render(baseImage: base, document: invertDoc, forExport: true)
        let invertedRed = try #require(renderer.samplePixelColor(in: invertImage, at: PixelPoint(x: 40, y: 100), gamut: .displayP3))
        #expect(invertedRed.red < 0.1)
        #expect(invertedRed.green > 0.85 && invertedRed.blue > 0.85)
    }

    @Test("CanvasRenderer handles rounded corners, shadow padding, whiteboard modes, arrows, outlined text, magnify lens, eraser, and PNG/JPEG encoding")
    func rendererChromeShapesAndEncoding() throws {
        let solidCobalt = try makeSolidBaseImage(width: 120, height: 120, color: .studioCobalt)

        let chromePresentation = CanvasPresentation(
            cornerRadius: 24,
            shadow: ShadowSpec(isEnabled: true, radius: 14, offsetY: 8, opacity: 0.5, padding: 24),
            border: BorderSpec(isEnabled: true, width: 3, color: .studioAmber)
        )
        let chromeDoc = makeDocument(width: 120, height: 120, presentation: chromePresentation)
        let chromeImage = try renderer.render(baseImage: solidCobalt, document: chromeDoc, forExport: true)
        #expect(chromeImage.width == 168)
        #expect(chromeImage.height == 168)
        #expect(chromeImage.colorSpace?.name == CGColorSpace.displayP3)

        let farCorner = try #require(renderer.samplePixelColor(in: chromeImage, at: PixelPoint(x: 0, y: 0), gamut: .displayP3))
        #expect(farCorner.alpha < 0.05)
        let roundedClipCorner = try #require(renderer.samplePixelColor(in: chromeImage, at: PixelPoint(x: 25, y: 25), gamut: .displayP3))
        #expect(roundedClipCorner.blue < 0.5)
        let shadowUnderneath = try #require(renderer.samplePixelColor(in: chromeImage, at: PixelPoint(x: 84, y: 150), gamut: .displayP3))
        #expect(shadowUnderneath.alpha > 0.05)
        let centerCobalt = try #require(renderer.samplePixelColor(in: chromeImage, at: PixelPoint(x: 84, y: 84), gamut: .displayP3))
        #expect(centerCobalt.blue > 0.7 && centerCobalt.alpha > 0.95)

        let arrowStyle = StrokeStyleSpec(color: .studioCrimson, sizeIndex: 3)
        let bidirArrow = AnnotationNode(
            geometry: .arrow(
                start: DisplayPoint(x: 20, y: 30),
                end: DisplayPoint(x: 180, y: 30),
                headStyle: .bidirectionalFilled,
                style: arrowStyle
            )
        )
        let taperedArrow = AnnotationNode(
            geometry: .arrow(
                start: DisplayPoint(x: 20, y: 70),
                end: DisplayPoint(x: 180, y: 70),
                headStyle: .tapered,
                style: StrokeStyleSpec(color: .studioEmerald, sizeIndex: 3)
            )
        )
        let outlinedText = AnnotationNode(
            geometry: .text(
                origin: DisplayPoint(x: 20, y: 110),
                content: "PIN",
                style: TextStyleSpec(
                    fontSize: 34,
                    isBold: true,
                    textColor: .studioAlabaster,
                    fillBackground: .studioObsidian,
                    outlineColor: .studioAmber,
                    outlineWidth: 2.5
                ),
                measuredSize: DisplaySize(width: 90, height: 42)
            )
        )

        let opaqueWhiteboardDoc = makeDocument(
            width: 220,
            height: 180,
            presentation: CanvasPresentation(whiteboardMode: .opaque(.studioAlabaster)),
            nodes: [bidirArrow, taperedArrow, outlinedText]
        )
        let wbImage = try renderer.render(baseImage: nil, document: opaqueWhiteboardDoc, forExport: true)
        let bgSample = try #require(renderer.samplePixelColor(in: wbImage, at: PixelPoint(x: 210, y: 170), gamut: .displayP3))
        #expect(bgSample.red > 0.9 && bgSample.green > 0.9 && bgSample.blue > 0.9)

        let startHead = try #require(renderer.samplePixelColor(in: wbImage, at: PixelPoint(x: 25, y: 30), gamut: .displayP3))
        let endHead = try #require(renderer.samplePixelColor(in: wbImage, at: PixelPoint(x: 175, y: 30), gamut: .displayP3))
        #expect(startHead.red > 0.7 && startHead.blue < 0.4)
        #expect(endHead.red > 0.7 && endHead.blue < 0.4)

        let taperedSample = try #require(renderer.samplePixelColor(in: wbImage, at: PixelPoint(x: 165, y: 70), gamut: .displayP3))
        #expect(taperedSample.green > 0.55 && taperedSample.red < 0.3)

        var sawAmberOutline = false
        var sawDarkBg = false
        for y in 110..<152 {
            for x in 18..<112 {
                let c = try #require(renderer.samplePixelColor(in: wbImage, at: PixelPoint(x: x, y: y), gamut: .displayP3))
                if c.red > 0.7 && c.green > 0.45 && c.blue < 0.25 {
                    sawAmberOutline = true
                }
                if c.red < 0.15 && c.green < 0.15 && c.blue < 0.2 {
                    sawDarkBg = true
                }
            }
        }
        #expect(sawAmberOutline)
        #expect(sawDarkBg)

        let transparentDoc = makeDocument(
            width: 120,
            height: 120,
            presentation: CanvasPresentation(whiteboardMode: .transparent),
            nodes: [
                AnnotationNode(
                    geometry: .counter(
                        center: DisplayPoint(x: 60, y: 60),
                        number: 1,
                        radius: 20,
                        fillColor: .studioCrimson,
                        textColor: .studioAlabaster
                    )
                )
            ]
        )
        let transparentImage = try renderer.render(baseImage: nil, document: transparentDoc, forExport: true)
        let clearCorner = try #require(renderer.samplePixelColor(in: transparentImage, at: PixelPoint(x: 5, y: 5), gamut: .displayP3))
        #expect(clearCorner.alpha < 0.01)
        let badgePixel = try #require(renderer.samplePixelColor(in: transparentImage, at: PixelPoint(x: 46, y: 60), gamut: .displayP3))
        #expect(badgePixel.alpha > 0.95 && badgePixel.red > 0.7)

        let splitForMagnify = try makeSplitBaseImage(width: 200, height: 200, leftColor: .studioAlabaster, rightColor: .studioCobalt)
        let magnifyNode = AnnotationNode(
            geometry: .magnify(
                center: DisplayPoint(x: 85, y: 100),
                radius: 40,
                zoomFactor: 3.0,
                borderColor: .studioCrimson
            )
        )
        let magnifiedImage = try renderer.render(
            baseImage: splitForMagnify,
            document: makeDocument(width: 200, height: 200, nodes: [magnifyNode]),
            forExport: true
        )
        let zoomedSample = try #require(renderer.samplePixelColor(in: magnifiedImage, at: PixelPoint(x: 112, y: 100), gamut: .displayP3))
        #expect(zoomedSample.red > 0.85 && zoomedSample.green > 0.85)
        let lensBorderSample = try #require(renderer.samplePixelColor(in: magnifiedImage, at: PixelPoint(x: 85, y: 60), gamut: .displayP3))
        #expect(lensBorderSample.red > 0.7 && lensBorderSample.blue < 0.4)

        let eraserDoc = makeDocument(
            width: 120,
            height: 120,
            nodes: [
                AnnotationNode(
                    zIndex: 0,
                    geometry: .rectangle(
                        rect: PointRect(x: 20, y: 20, width: 80, height: 80),
                        cornerRadius: 0,
                        style: StrokeStyleSpec(color: .studioCrimson),
                        fillColor: .studioCrimson
                    )
                ),
                AnnotationNode(
                    zIndex: 1,
                    geometry: .eraser(region: .rectangle(PointRect(x: 40, y: 40, width: 40, height: 40)))
                )
            ]
        )
        let erasedImage = try renderer.render(baseImage: solidCobalt, document: eraserDoc, forExport: true)
        let erasedCenter = try #require(renderer.samplePixelColor(in: erasedImage, at: PixelPoint(x: 60, y: 60), gamut: .displayP3))
        #expect(erasedCenter.alpha > 0.95 && erasedCenter.blue > 0.75 && erasedCenter.red < 0.35)
        let remainingAnnotation = try #require(renderer.samplePixelColor(in: erasedImage, at: PixelPoint(x: 28, y: 28), gamut: .displayP3))
        #expect(remainingAnnotation.red > 0.75 && remainingAnnotation.blue < 0.4)

        let pngData = try renderer.encode(chromeImage, format: .png)
        #expect(pngData.count > 100)
        let pngSource = try #require(CGImageSourceCreateWithData(pngData as CFData, nil))
        let decodedPNG = try #require(CGImageSourceCreateImageAtIndex(pngSource, 0, nil))
        #expect(decodedPNG.width == chromeImage.width)
        #expect(decodedPNG.height == chromeImage.height)
        #expect(decodedPNG.colorSpace?.name == CGColorSpace.displayP3)

        let jpegData = try renderer.encode(chromeImage, format: .jpeg, quality: 0.9)
        #expect(jpegData.count > 100)
        let jpegSource = try #require(CGImageSourceCreateWithData(jpegData as CFData, nil))
        let decodedJPEG = try #require(CGImageSourceCreateImageAtIndex(jpegSource, 0, nil))
        #expect(decodedJPEG.width == chromeImage.width)
        #expect(decodedJPEG.height == chromeImage.height)
        #expect(decodedJPEG.colorSpace?.name == CGColorSpace.displayP3)

        let cropAndStrokeDoc = makeDocument(
            width: 160,
            height: 160,
            presentation: CanvasPresentation(
                cropRect: PixelRect(x: 10, y: 10, width: 140, height: 140),
                whiteboardMode: .transparent,
                alphaBackground: .checkerboard
            ),
            nodes: [
                AnnotationNode(geometry: .line(start: DisplayPoint(x: 20, y: 25), end: DisplayPoint(x: 130, y: 25), style: StrokeStyleSpec(color: .studioCrimson, sizeIndex: 2, pattern: .defaultDashed))),
                AnnotationNode(geometry: .lineStrip(points: [DisplayPoint(x: 20, y: 50), DisplayPoint(x: 70, y: 50), DisplayPoint(x: 120, y: 65)], style: StrokeStyleSpec(color: .studioCobalt, sizeIndex: 2))),
                AnnotationNode(geometry: .pencil(points: [DisplayPoint(x: 20, y: 80), DisplayPoint(x: 60, y: 95), DisplayPoint(x: 110, y: 82)], style: StrokeStyleSpec(color: .studioObsidian, sizeIndex: 2))),
                AnnotationNode(geometry: .marker(region: .stroke([DisplayPoint(x: 20, y: 115), DisplayPoint(x: 120, y: 115)], width: 14), color: ManagedColor.studioAmber.withAlpha(0.45))),
                AnnotationNode(geometry: .arrow(start: DisplayPoint(x: 20, y: 135), end: DisplayPoint(x: 70, y: 135), headStyle: .singleOpen, style: StrokeStyleSpec(color: .studioEmerald, sizeIndex: 2))),
                AnnotationNode(geometry: .arrow(start: DisplayPoint(x: 80, y: 135), end: DisplayPoint(x: 130, y: 135), headStyle: .bidirectionalOpen, style: StrokeStyleSpec(color: .studioCoral, sizeIndex: 2)))
            ]
        )
        let previewCropped = try renderer.render(baseImage: nil, document: cropAndStrokeDoc, forExport: false)
        #expect(previewCropped.width == 140)
        #expect(previewCropped.height == 140)
        let previewChecker = try #require(renderer.samplePixelColor(in: previewCropped, at: PixelPoint(x: 2, y: 2), gamut: .displayP3))
        #expect(previewChecker.alpha > 0.95)
        let exportedCropped = try renderer.render(baseImage: nil, document: cropAndStrokeDoc, forExport: true)
        let exportedCorner = try #require(renderer.samplePixelColor(in: exportedCropped, at: PixelPoint(x: 2, y: 2), gamut: .displayP3))
        #expect(exportedCorner.alpha < 0.01)
        let markerPixel = try #require(renderer.samplePixelColor(in: exportedCropped, at: PixelPoint(x: 60, y: 105), gamut: .displayP3))
        #expect(markerPixel.alpha > 0.3 && markerPixel.alpha < 0.65 && markerPixel.red > 0.7)
    }

    @Test("VisionAnalyzer decodes real QR code generated with CIQRCodeGenerator")
    func visionDecodesQRCode() async throws {
        let payload = "https://kaylaoneal.github.io/SuperCapture/"
        let qrFilter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        qrFilter.setValue(Data(payload.utf8), forKey: "inputMessage")
        qrFilter.setValue("M", forKey: "inputCorrectionLevel")

        let rawQR = try #require(qrFilter.outputImage)
        let scaledQR = rawQR.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let ciContext = CIContext()
        let qrCG = try #require(ciContext.createCGImage(scaledQR, from: scaledQR.extent))

        let quietZone = 32
        let canvasW = qrCG.width + quietZone * 2
        let canvasH = qrCG.height + quietZone * 2
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(
            CGContext(
                data: nil,
                width: canvasW,
                height: canvasH,
                bitsPerComponent: 8,
                bytesPerRow: canvasW * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        ctx.interpolationQuality = .none
        ctx.setFillColor(CGColor(gray: 1.0, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        ctx.draw(qrCG, in: CGRect(x: quietZone, y: quietZone, width: qrCG.width, height: qrCG.height))
        let finalQR = try #require(ctx.makeImage())

        let decoded = try await analyzer.decodeBarcodes(from: finalQR)
        #expect(decoded.contains(where: { $0.payload == payload }))
        let qrMatch = try #require(decoded.first(where: { $0.payload == payload }))
        #expect(qrMatch.symbology.localizedCaseInsensitiveContains("QR"))
        #expect(qrMatch.normalizedBoundingBox.size.width > 0.2)
    }

    @Test("VisionAnalyzer extracts real text from CoreGraphics-rendered high-contrast image")
    func visionExtractsRenderedText() async throws {
        let textNode = AnnotationNode(
            geometry: .text(
                origin: DisplayPoint(x: 40, y: 70),
                content: "SUPER CAPTURE 2026",
                style: TextStyleSpec(
                    fontSize: 48,
                    isBold: true,
                    textColor: .studioObsidian
                ),
                measuredSize: DisplaySize(width: 560, height: 64)
            )
        )
        let doc = makeDocument(
            width: 640,
            height: 200,
            scale: .retina2x,
            presentation: CanvasPresentation(whiteboardMode: .opaque(.studioAlabaster)),
            nodes: [textNode]
        )
        let rendered = try renderer.render(baseImage: nil, document: doc, forExport: true)

        let ocr = try await analyzer.extractText(from: rendered, recognitionLanguages: ["en-US"])
        #expect(!ocr.blocks.isEmpty)
        #expect(ocr.fullText.localizedCaseInsensitiveContains("SUPER"))
        #expect(ocr.fullText.contains("2026"))
    }

    @Test("VisionAnalyzer isolated warmup starts cold, warms via prewarm and extractText, and coalesces concurrent prewarms")
    func visionWarmupLifecycleAndCoalescing() async throws {
        let isolatedPrewarmAnalyzer = VisionAnalyzer(isolatedWarmup: true)
        #expect(await !isolatedPrewarmAnalyzer.isWarmed())
        #expect(await !isolatedPrewarmAnalyzer.isWarmed(for: ["en-US"]))

        async let firstPrewarm: Void = isolatedPrewarmAnalyzer.prewarm()
        async let secondPrewarm: Void = isolatedPrewarmAnalyzer.prewarm()
        _ = await (firstPrewarm, secondPrewarm)

        #expect(await isolatedPrewarmAnalyzer.isWarmed())
        #expect(await !isolatedPrewarmAnalyzer.isWarmed(for: ["en-US"]))

        await isolatedPrewarmAnalyzer.prewarm()
        #expect(await isolatedPrewarmAnalyzer.isWarmed())

        let isolatedExtractAnalyzer = VisionAnalyzer(isolatedWarmup: true)
        #expect(await !isolatedExtractAnalyzer.isWarmed(for: ["en-US"]))

        let textNode = AnnotationNode(
            geometry: .text(
                origin: DisplayPoint(x: 40, y: 70),
                content: "WARMUP OCR 2026",
                style: TextStyleSpec(fontSize: 44, isBold: true, textColor: .studioObsidian),
                measuredSize: DisplaySize(width: 520, height: 60)
            )
        )
        let doc = makeDocument(
            width: 600,
            height: 200,
            scale: .retina2x,
            presentation: CanvasPresentation(whiteboardMode: .opaque(.studioAlabaster)),
            nodes: [textNode]
        )
        let rendered = try renderer.render(baseImage: nil, document: doc, forExport: true)
        let ocr = try await isolatedExtractAnalyzer.extractText(from: rendered, recognitionLanguages: ["en-US"])
        #expect(ocr.fullText.localizedCaseInsensitiveContains("WARMUP"))
        #expect(ocr.fullText.contains("2026"))
        #expect(await isolatedExtractAnalyzer.isWarmed(for: ["en-US"]))

        actor WarmupProbe {
            private(set) var invocations = 0
            private(set) var finished = false
            private var startWaiters: [CheckedContinuation<Void, Never>] = []
            private var releaseContinuation: CheckedContinuation<Bool, Never>?

            func run() async -> Bool {
                invocations += 1
                let waiters = startWaiters
                startWaiters.removeAll()
                for waiter in waiters {
                    waiter.resume()
                }
                let result = await withCheckedContinuation { continuation in
                    releaseContinuation = continuation
                }
                finished = true
                return result
            }

            func waitUntilStarted() async {
                if invocations > 0 { return }
                await withCheckedContinuation { continuation in
                    startWaiters.append(continuation)
                }
            }

            func release(success: Bool) {
                releaseContinuation?.resume(returning: success)
                releaseContinuation = nil
            }
        }

        let probe = WarmupProbe()
        let coordinator = VisionWarmupCoordinator { _ in
            await probe.run()
        }
        let langs = VisionAnalyzer.defaultRecognitionLanguages

        let taskA = Task { await coordinator.prewarm(recognitionLanguages: langs) }
        await probe.waitUntilStarted()

        let taskB = Task { await coordinator.prewarm(recognitionLanguages: langs) }
        let awaiter = Task { () -> Bool in
            await coordinator.awaitInFlightIfNeeded(for: langs)
            return await probe.finished
        }

        try await Task.sleep(for: .milliseconds(25))
        #expect(await probe.invocations == 1)
        #expect(await !coordinator.isWarmed(for: langs))

        await probe.release(success: true)
        _ = await (taskA.value, taskB.value)
        let sawFinishedBeforeProceeding = await awaiter.value

        #expect(sawFinishedBeforeProceeding)
        #expect(await probe.invocations == 1)
        #expect(await coordinator.isWarmed(for: langs))

        await coordinator.prewarm(recognitionLanguages: langs)
        #expect(await probe.invocations == 1)

        actor RetryCounter {
            private(set) var attempts = 0
            func nextResult() -> Bool {
                attempts += 1
                return attempts >= 2
            }
        }
        let retryCounter = RetryCounter()
        let retryCoordinator = VisionWarmupCoordinator { _ in
            await retryCounter.nextResult()
        }
        await retryCoordinator.prewarm(recognitionLanguages: ["en-US"])
        #expect(await !retryCoordinator.isWarmed(for: ["en-US"]))
        #expect(await retryCounter.attempts == 1)

        await retryCoordinator.prewarm(recognitionLanguages: ["en-US"])
        #expect(await retryCoordinator.isWarmed(for: ["en-US"]))
        #expect(await retryCounter.attempts == 2)
    }

    @Test("AnnotationDocument.requiresRenderingForAnalysis skips decorative chrome and triggers on content or pixel transforms")
    func annotationDocumentRequiresRenderingForAnalysis() {
        let rawDoc = makeDocument()
        #expect(!rawDoc.requiresRenderingForAnalysis)

        let decorativeChromeDoc = makeDocument(
            presentation: CanvasPresentation(
                cornerRadius: 16,
                shadow: ShadowSpec(isEnabled: true),
                border: BorderSpec(isEnabled: true, width: 2, color: .studioCobalt),
                alphaBackground: .solid(.studioAlabaster)
            )
        )
        #expect(!decorativeChromeDoc.requiresRenderingForAnalysis)

        let withNode = makeDocument(
            nodes: [
                AnnotationNode(
                    geometry: .line(
                        start: DisplayPoint(x: 0, y: 0),
                        end: DisplayPoint(x: 40, y: 40),
                        style: StrokeStyleSpec(color: .studioCrimson)
                    )
                )
            ]
        )
        #expect(withNode.requiresRenderingForAnalysis)

        let withCrop = makeDocument(
            presentation: CanvasPresentation(cropRect: PixelRect(x: 10, y: 10, width: 100, height: 100))
        )
        #expect(withCrop.requiresRenderingForAnalysis)

        let withGrayscale = makeDocument(
            presentation: CanvasPresentation(grayscale: true)
        )
        #expect(withGrayscale.requiresRenderingForAnalysis)

        let withColorInvert = makeDocument(
            presentation: CanvasPresentation(colorInverted: true)
        )
        #expect(withColorInvert.requiresRenderingForAnalysis)

        let withOpaqueWhiteboard = makeDocument(
            presentation: CanvasPresentation(whiteboardMode: .opaque(.studioAlabaster))
        )
        #expect(withOpaqueWhiteboard.requiresRenderingForAnalysis)

        let withTransparentWhiteboard = makeDocument(
            presentation: CanvasPresentation(whiteboardMode: .transparent)
        )
        #expect(withTransparentWhiteboard.requiresRenderingForAnalysis)
    }

    @Test("CaptureSession state machine handles countdown, hierarchy cycling, custom size, nudge, repeat last, refresh, and whiteboard")
    func captureSessionTransitions() throws {
        let display = DisplayDescriptor(
            id: 1,
            logicalFrame: PointRect(x: 0, y: 0, width: 1440, height: 900),
            scaleFactor: .retina2x,
            colorSpaceName: "Display P3",
            isPrimary: true
        )
        let buttonTarget = DetectedTarget(
            id: "btn-save",
            kind: .element,
            title: "Save Button",
            ownerBundleID: "com.apple.Safari",
            windowID: 42,
            frame: PointRect(x: 140, y: 120, width: 80, height: 32)
        )
        let toolbarTarget = DetectedTarget(
            id: "toolbar",
            kind: .element,
            title: "Toolbar",
            ownerBundleID: "com.apple.Safari",
            windowID: 42,
            frame: PointRect(x: 100, y: 100, width: 600, height: 60),
            hierarchy: [buttonTarget]
        )
        let windowTarget = DetectedTarget(
            id: "win-42",
            kind: .window,
            title: "Safari — SuperCapture",
            ownerBundleID: "com.apple.Safari",
            windowID: 42,
            frame: PointRect(x: 100, y: 100, width: 800, height: 600),
            hierarchy: [toolbarTarget]
        )

        var state = CaptureSessionState(display: display, channel: .direct, detectedTargets: [windowTarget])

        let startEffect = try CaptureSessionReducer.reduce(
            &state,
            action: .start(CaptureConfig(mode: .superSnip, delaySeconds: 2, includeCursor: true))
        )
        #expect(startEffect == .startCountdownTimer(seconds: 2))
        if case let .countdown(remaining, _) = state.phase {
            #expect(remaining == 2)
        } else {
            Issue.record("Expected countdown phase")
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .countdownTick())
        if case let .countdown(remaining, _) = state.phase {
            #expect(remaining == 1)
        } else {
            Issue.record("Expected remaining == 1")
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .countdownTick())
        guard case .selecting = state.phase else {
            Issue.record("Expected selecting phase after final tick")
            return
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .hover(DisplayPoint(x: 160, y: 130)))
        if case let .selecting(sel) = state.phase {
            #expect(sel.targetChain.map(\.id) == ["win-42", "toolbar", "btn-save"])
            #expect(sel.activeTarget?.id == "btn-save")
            #expect(sel.rect == buttonTarget.frame)
        } else {
            Issue.record("Expected selecting phase after hover")
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .cycleTarget(step: -1))
        if case let .selecting(sel) = state.phase {
            #expect(sel.activeTarget?.id == "toolbar")
            #expect(sel.rect == toolbarTarget.frame)
        } else {
            Issue.record("Expected selecting phase after first cycleTarget")
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .cycleTarget(step: -1))
        if case let .selecting(sel) = state.phase {
            #expect(sel.activeTarget?.id == "win-42")
            #expect(sel.rect == windowTarget.frame)
        } else {
            Issue.record("Expected selecting phase after second cycleTarget")
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .applyCustomSize("800x400"))
        if case let .selecting(sel) = state.phase {
            #expect(abs(sel.rect.size.width - 400) < 0.001)
            #expect(abs(sel.rect.size.height - 200) < 0.001)
            #expect(sel.formattedDimensions(scale: .retina2x) == "800 × 400 px")
        } else {
            Issue.record("Expected selecting phase after applyCustomSize")
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .toggleUnit)
        if case let .selecting(sel) = state.phase {
            #expect(sel.unit == .points)
            #expect(sel.formattedDimensions(scale: .retina2x) == "400 × 200 dip")
        } else {
            Issue.record("Expected selecting phase after toggleUnit")
        }

        _ = try CaptureSessionReducer.reduce(&state, action: .toggleFixedAspectRatio(.square))
        if case let .selecting(sel) = state.phase {
            #expect(sel.aspectRatio == .square)
            #expect(abs(sel.rect.size.width - sel.rect.size.height) < 0.001)
        } else {
            Issue.record("Expected selecting phase after toggleFixedAspectRatio")
        }

        let originBeforeNudge: DisplayPoint
        if case let .selecting(sel) = state.phase {
            originBeforeNudge = sel.rect.origin
        } else {
            Issue.record("Expected selecting phase before nudgeSelection")
            originBeforeNudge = .zero
        }
        _ = try CaptureSessionReducer.reduce(&state, action: .nudgeSelection(dxPixels: 1, dyPixels: -2))
        if case let .selecting(sel) = state.phase {
            #expect(abs(sel.rect.origin.x - (originBeforeNudge.x + 0.5)) < 0.001)
            #expect(abs(sel.rect.origin.y - (originBeforeNudge.y - 1.0)) < 0.001)
        } else {
            Issue.record("Expected selecting phase after nudgeSelection")
        }

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let confirmEffect = try CaptureSessionReducer.reduce(&state, action: .confirmSelection(now: t1))
        guard case let .requestScreenCapture(confirmedMeta) = confirmEffect,
              case let .annotating(doc1) = state.phase else {
            Issue.record("Expected annotating document and capture effect")
            return
        }
        #expect(doc1.sourceMetadata == confirmedMeta)
        #expect(confirmedMeta.includedCursor == true)

        _ = try CaptureSessionReducer.reduce(&state, action: .cancel)
        #expect(state.phase == .idle)

        let t2 = Date(timeIntervalSince1970: 1_700_000_120)
        let repeatEffect = try CaptureSessionReducer.reduce(&state, action: .repeatLastCapture(now: t2))
        guard case let .requestScreenCapture(repeatedMeta) = repeatEffect else {
            Issue.record("Expected repeat capture effect")
            return
        }
        #expect(repeatedMeta.sourceRect == confirmedMeta.sourceRect)
        #expect(repeatedMeta.capturedAt == t2)

        let windowMeta = CaptureSourceMetadata(
            captureKind: .window,
            windowID: 42,
            windowTitle: "Safari — SuperCapture",
            ownerBundleID: "com.apple.Safari",
            sourceRect: windowTarget.frame,
            includedCursor: false,
            capturedAt: t1
        )
        let refreshEffect = try CaptureSessionReducer.reduce(&state, action: .refreshCapture(metadata: windowMeta, now: t2))
        guard case let .requestScreenCapture(refreshedMeta) = refreshEffect else {
            Issue.record("Expected refresh capture effect")
            return
        }
        #expect(refreshedMeta.windowID == 42)
        #expect(refreshedMeta.windowTitle == "Safari — SuperCapture")
        #expect(refreshedMeta.ownerBundleID == "com.apple.Safari")
        #expect(refreshedMeta.sourceRect == windowTarget.frame)
        #expect(refreshedMeta.capturedAt == t2)

        var masState = CaptureSessionState(display: display, channel: .macAppStore, detectedTargets: [windowTarget])
        _ = try CaptureSessionReducer.reduce(&masState, action: .start(CaptureConfig(mode: .superSnip)))
        _ = try CaptureSessionReducer.reduce(&masState, action: .hover(DisplayPoint(x: 160, y: 130)))
        if case let .selecting(masSel) = masState.phase {
            #expect(masSel.targetChain.map(\.id) == ["win-42"])
            #expect(masSel.activeTarget?.kind == .window)
        } else {
            Issue.record("Expected selecting phase in MAS hover check")
        }

        let wbEffect = try CaptureSessionReducer.reduce(
            &state,
            action: .launchWhiteboard(transparent: true, size: DisplaySize(width: 800, height: 500))
        )
        guard case let .openedWhiteboard(wbDoc) = wbEffect else {
            Issue.record("Expected whiteboard document")
            return
        }
        #expect(wbDoc.presentation.whiteboardMode == .transparent)
        #expect(wbDoc.logicalSize == DisplaySize(width: 800, height: 500))
    }

    @Test("CanvasPresentation.layoutMetrics matches rendered Backdrop + Shadow + Window Chrome content origin at Retina 2x")
    func presentationLayoutMetricsMatchesRenderedBackdropAndShadowOrigin() throws {
        let contentLogicalSize = DisplaySize(width: 120, height: 100)
        let pixelWidth = 240
        let pixelHeight = 200
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let ctx = try #require(
            CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: pixelWidth * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let pureBlue = ManagedColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0, gamut: .displayP3)
        let brightGreen = ManagedColor(red: 0.0, green: 1.0, blue: 0.0, alpha: 1.0, gamut: .displayP3)
        ctx.setFillColor(pureBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        ctx.setFillColor(brightGreen.cgColor)
        ctx.fill(CGRect(x: 0, y: pixelHeight - 4, width: 4, height: 4))
        let baseImage = try #require(ctx.makeImage())

        let presentation = CanvasPresentation(
            cornerRadius: 12,
            shadow: ShadowSpec(isEnabled: true, padding: 48),
            backdrop: BackdropSpec(isEnabled: true, preset: .cobaltDusk, padding: 44, showWindowChrome: true)
        )
        let metrics = presentation.layoutMetrics
        #expect(metrics.outerPadding == 48)
        #expect(metrics.windowChromeHeight == 28)
        #expect(metrics.contentOriginOffset == DisplayPoint(x: 48, y: 76))

        let expectedLogicalTotal = metrics.totalLogicalSize(for: contentLogicalSize)
        #expect(expectedLogicalTotal == DisplaySize(width: 216, height: 224))

        let doc = makeDocument(
            width: contentLogicalSize.width,
            height: contentLogicalSize.height,
            scale: .retina2x,
            gamut: .displayP3,
            presentation: presentation
        )
        let rendered = try renderer.render(baseImage: baseImage, document: doc, forExport: true)
        #expect(rendered.width == Int((expectedLogicalTotal.width * 2).rounded()))
        #expect(rendered.height == Int((expectedLogicalTotal.height * 2).rounded()))

        let expectedOriginPixel = try #require(
            renderer.samplePixelColor(in: rendered, at: PixelPoint(x: 96, y: 152), gamut: .displayP3)
        )
        #expect(expectedOriginPixel.green > 0.9 && expectedOriginPixel.red < 0.1 && expectedOriginPixel.blue < 0.1)

        let driftedPixel = try #require(
            renderer.samplePixelColor(in: rendered, at: PixelPoint(x: 184, y: 240), gamut: .displayP3)
        )
        #expect(driftedPixel.blue > 0.9 && driftedPixel.green < 0.1)

        let chromeBarAboveOrigin = try #require(
            renderer.samplePixelColor(in: rendered, at: PixelPoint(x: 96, y: 151), gamut: .displayP3)
        )
        #expect(chromeBarAboveOrigin.green < 0.3)

        let backdropLeftOfOrigin = try #require(
            renderer.samplePixelColor(in: rendered, at: PixelPoint(x: 95, y: 152), gamut: .displayP3)
        )
        #expect(backdropLeftOfOrigin.green < 0.6)
    }
}
