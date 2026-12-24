#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

struct IconSpec {
    let size: Int
    let scale: Int
    let filename: String
}

let specs: [IconSpec] = [
    IconSpec(size: 16, scale: 1, filename: "icon_16x16.png"),
    IconSpec(size: 16, scale: 2, filename: "icon_16x16@2x.png"),
    IconSpec(size: 32, scale: 1, filename: "icon_32x32.png"),
    IconSpec(size: 32, scale: 2, filename: "icon_32x32@2x.png"),
    IconSpec(size: 128, scale: 1, filename: "icon_128x128.png"),
    IconSpec(size: 128, scale: 2, filename: "icon_128x128@2x.png"),
    IconSpec(size: 256, scale: 1, filename: "icon_256x256.png"),
    IconSpec(size: 256, scale: 2, filename: "icon_256x256@2x.png"),
    IconSpec(size: 512, scale: 1, filename: "icon_512x512.png"),
    IconSpec(size: 512, scale: 2, filename: "icon_512x512@2x.png")
]

func p3Color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    return CGColor(colorSpace: space, components: [r, g, b, a])!
}

func renderMasterIcon(pixelSize: Int) -> CGImage {
    let s = CGFloat(pixelSize)
    let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let inset = s * 0.097
    let tileRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = tileRect.width * 0.225
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.036, color: p3Color(0, 0, 0, 0.42))
    ctx.addPath(tilePath)
    ctx.setFillColor(p3Color(0.055, 0.068, 0.095, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    let bgGrad = CGGradient(
        colorsSpace: space,
        colors: [
            p3Color(0.15, 0.18, 0.245, 1.0),
            p3Color(0.082, 0.098, 0.138, 1.0),
            p3Color(0.044, 0.052, 0.072, 1.0)
        ] as CFArray,
        locations: [0.0, 0.56, 1.0]
    )!
    ctx.drawRadialGradient(
        bgGrad,
        startCenter: CGPoint(x: s * 0.34, y: s * 0.74),
        startRadius: s * 0.02,
        endCenter: CGPoint(x: s * 0.5, y: s * 0.5),
        endRadius: s * 0.62,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    let glowGrad = CGGradient(
        colorsSpace: space,
        colors: [
            p3Color(0.18, 0.48, 0.96, 0.22),
            p3Color(0.18, 0.48, 0.96, 0.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        glowGrad,
        startCenter: CGPoint(x: s * 0.28, y: s * 0.78),
        startRadius: 0,
        endCenter: CGPoint(x: s * 0.28, y: s * 0.78),
        endRadius: s * 0.48,
        options: []
    )

    let apertureRect = CGRect(x: s * 0.23, y: s * 0.23, width: s * 0.54, height: s * 0.54)
    ctx.saveGState()
    ctx.setStrokeColor(p3Color(1, 1, 1, 0.05))
    ctx.setLineWidth(max(1.0, s * 0.002))
    for i in 1...2 {
        let frac = CGFloat(i) / 3.0
        let x = apertureRect.minX + apertureRect.width * frac
        let y = apertureRect.minY + apertureRect.height * frac
        ctx.move(to: CGPoint(x: x, y: apertureRect.minY + s * 0.04))
        ctx.addLine(to: CGPoint(x: x, y: apertureRect.maxY - s * 0.04))
        ctx.move(to: CGPoint(x: apertureRect.minX + s * 0.04, y: y))
        ctx.addLine(to: CGPoint(x: apertureRect.maxX - s * 0.04, y: y))
    }
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    let backCard = CGRect(x: s * 0.305, y: s * 0.285, width: s * 0.405, height: s * 0.36)
    let backPath = CGPath(roundedRect: backCard, cornerWidth: s * 0.050, cornerHeight: s * 0.050, transform: nil)
    ctx.translateBy(x: s * 0.52, y: s * 0.47)
    ctx.rotate(by: -0.15)
    ctx.translateBy(x: -s * 0.52, y: -s * 0.47)
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.016), blur: s * 0.034, color: p3Color(0, 0, 0, 0.50))
    ctx.addPath(backPath)
    ctx.setFillColor(p3Color(0.22, 0.27, 0.37, 0.80))
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(backPath)
    ctx.setStrokeColor(p3Color(0.85, 0.92, 1.0, 0.22))
    ctx.setLineWidth(max(1.0, s * 0.0045))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    let frontCard = CGRect(x: s * 0.295, y: s * 0.32, width: s * 0.41, height: s * 0.36)
    let frontPath = CGPath(roundedRect: frontCard, cornerWidth: s * 0.054, cornerHeight: s * 0.054, transform: nil)
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.024), blur: s * 0.052, color: p3Color(0.01, 0.02, 0.06, 0.68))
    ctx.addPath(frontPath)
    ctx.setFillColor(p3Color(0.14, 0.19, 0.28, 0.95))
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)

    ctx.saveGState()
    ctx.addPath(frontPath)
    ctx.clip()

    let cardGrad = CGGradient(
        colorsSpace: space,
        colors: [
            p3Color(0.46, 0.68, 1.0, 0.25),
            p3Color(0.15, 0.20, 0.30, 0.08),
            p3Color(0.06, 0.09, 0.14, 0.40)
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawLinearGradient(
        cardGrad,
        start: CGPoint(x: frontCard.minX, y: frontCard.maxY),
        end: CGPoint(x: frontCard.maxX, y: frontCard.minY),
        options: []
    )

    let ringCenter = CGPoint(x: frontCard.midX, y: frontCard.midY)
    let barrelOuterR = s * 0.128
    let barrelInnerR = s * 0.100
    let glassR = s * 0.080

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.010), blur: s * 0.022, color: p3Color(0, 0, 0, 0.62))
    ctx.addArc(center: ringCenter, radius: barrelOuterR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.setFillColor(p3Color(0.10, 0.12, 0.16, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    let bezelPath = CGMutablePath()
    bezelPath.addArc(center: ringCenter, radius: barrelOuterR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    bezelPath.addArc(center: ringCenter, radius: barrelInnerR, startAngle: 0, endAngle: .pi * 2, clockwise: true)
    ctx.addPath(bezelPath)
    ctx.clip(using: .evenOdd)
    let bezelGrad = CGGradient(
        colorsSpace: space,
        colors: [
            p3Color(0.92, 0.95, 1.0, 0.96),
            p3Color(0.50, 0.56, 0.66, 0.95),
            p3Color(0.24, 0.28, 0.36, 0.98),
            p3Color(0.70, 0.78, 0.90, 0.92)
        ] as CFArray,
        locations: [0.0, 0.35, 0.72, 1.0]
    )!
    ctx.drawLinearGradient(
        bezelGrad,
        start: CGPoint(x: ringCenter.x - barrelOuterR, y: ringCenter.y + barrelOuterR),
        end: CGPoint(x: ringCenter.x + barrelOuterR, y: ringCenter.y - barrelOuterR),
        options: []
    )
    ctx.restoreGState()

    ctx.setFillColor(p3Color(0.03, 0.05, 0.09, 1.0))
    ctx.fillEllipse(in: CGRect(x: ringCenter.x - barrelInnerR, y: ringCenter.y - barrelInnerR, width: barrelInnerR * 2, height: barrelInnerR * 2))

    ctx.saveGState()
    ctx.addArc(center: ringCenter, radius: glassR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.clip()
    let lensGrad = CGGradient(
        colorsSpace: space,
        colors: [
            p3Color(0.36, 0.72, 1.0, 1.0),
            p3Color(0.14, 0.42, 0.95, 1.0),
            p3Color(0.05, 0.14, 0.36, 1.0),
            p3Color(0.02, 0.04, 0.10, 1.0)
        ] as CFArray,
        locations: [0.0, 0.35, 0.72, 1.0]
    )!
    ctx.drawRadialGradient(
        lensGrad,
        startCenter: CGPoint(x: ringCenter.x - glassR * 0.28, y: ringCenter.y + glassR * 0.28),
        startRadius: glassR * 0.05,
        endCenter: ringCenter,
        endRadius: glassR * 1.15,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    let coatingGrad = CGGradient(
        colorsSpace: space,
        colors: [
            p3Color(0.15, 0.85, 0.78, 0.45),
            p3Color(0.15, 0.85, 0.78, 0.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        coatingGrad,
        startCenter: CGPoint(x: ringCenter.x + glassR * 0.42, y: ringCenter.y - glassR * 0.40),
        startRadius: 0,
        endCenter: CGPoint(x: ringCenter.x + glassR * 0.42, y: ringCenter.y - glassR * 0.40),
        endRadius: glassR * 0.55,
        options: []
    )

    let pupilR = glassR * 0.40
    ctx.setFillColor(p3Color(0.02, 0.05, 0.13, 0.88))
    ctx.fillEllipse(in: CGRect(x: ringCenter.x - pupilR, y: ringCenter.y - pupilR, width: pupilR * 2, height: pupilR * 2))

    ctx.setFillColor(p3Color(1.0, 1.0, 1.0, 0.88))
    ctx.fillEllipse(in: CGRect(
        x: ringCenter.x - glassR * 0.50,
        y: ringCenter.y + glassR * 0.18,
        width: glassR * 0.30,
        height: glassR * 0.24
    ))
    ctx.setFillColor(p3Color(0.85, 0.96, 1.0, 0.55))
    ctx.fillEllipse(in: CGRect(
        x: ringCenter.x + glassR * 0.24,
        y: ringCenter.y - glassR * 0.34,
        width: glassR * 0.12,
        height: glassR * 0.12
    ))
    ctx.restoreGState()

    let pipR = s * 0.022
    let pipCenter = CGPoint(x: frontCard.maxX - s * 0.054, y: frontCard.maxY - s * 0.054)
    ctx.setShadow(offset: .zero, blur: s * 0.020, color: p3Color(0.98, 0.64, 0.08, 0.85))
    ctx.setFillColor(p3Color(0.99, 0.67, 0.12, 1.0))
    ctx.fillEllipse(in: CGRect(x: pipCenter.x - pipR, y: pipCenter.y - pipR, width: pipR * 2, height: pipR * 2))
    ctx.setShadow(offset: .zero, blur: 0, color: nil)

    ctx.restoreGState()

    ctx.addPath(frontPath)
    ctx.setStrokeColor(p3Color(0.88, 0.94, 1.0, 0.44))
    ctx.setLineWidth(max(1.2, s * 0.0055))
    ctx.strokePath()
    ctx.restoreGState()

    let bracketRect = CGRect(x: s * 0.205, y: s * 0.205, width: s * 0.59, height: s * 0.59)
    let armLen = s * 0.112
    let bracketR = s * 0.042
    let strokeW = s * 0.028

    let bracketPath = CGMutablePath()
    bracketPath.move(to: CGPoint(x: bracketRect.minX, y: bracketRect.minY + armLen))
    bracketPath.addArc(tangent1End: CGPoint(x: bracketRect.minX, y: bracketRect.minY), tangent2End: CGPoint(x: bracketRect.minX + armLen, y: bracketRect.minY), radius: bracketR)
    bracketPath.addLine(to: CGPoint(x: bracketRect.minX + armLen, y: bracketRect.minY))

    bracketPath.move(to: CGPoint(x: bracketRect.maxX - armLen, y: bracketRect.minY))
    bracketPath.addArc(tangent1End: CGPoint(x: bracketRect.maxX, y: bracketRect.minY), tangent2End: CGPoint(x: bracketRect.maxX, y: bracketRect.minY + armLen), radius: bracketR)
    bracketPath.addLine(to: CGPoint(x: bracketRect.maxX, y: bracketRect.minY + armLen))

    bracketPath.move(to: CGPoint(x: bracketRect.maxX, y: bracketRect.maxY - armLen))
    bracketPath.addArc(tangent1End: CGPoint(x: bracketRect.maxX, y: bracketRect.maxY), tangent2End: CGPoint(x: bracketRect.maxX - armLen, y: bracketRect.maxY), radius: bracketR)
    bracketPath.addLine(to: CGPoint(x: bracketRect.maxX - armLen, y: bracketRect.maxY))

    bracketPath.move(to: CGPoint(x: bracketRect.minX + armLen, y: bracketRect.maxY))
    bracketPath.addArc(tangent1End: CGPoint(x: bracketRect.minX, y: bracketRect.maxY), tangent2End: CGPoint(x: bracketRect.minX, y: bracketRect.maxY - armLen), radius: bracketR)
    bracketPath.addLine(to: CGPoint(x: bracketRect.minX, y: bracketRect.maxY - armLen))

    let strokedBrackets = bracketPath.copy(strokingWithWidth: strokeW, lineCap: .round, lineJoin: .round, miterLimit: 4)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.024, color: p3Color(0.18, 0.50, 0.98, 0.50))
    ctx.addPath(strokedBrackets)
    ctx.setFillColor(p3Color(0.24, 0.56, 1.0, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(strokedBrackets)
    ctx.clip()
    let bracketGrad = CGGradient(
        colorsSpace: space,
        colors: [
            p3Color(0.45, 0.74, 1.0, 1.0),
            p3Color(0.18, 0.49, 0.97, 1.0),
            p3Color(0.11, 0.36, 0.86, 1.0)
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    )!
    ctx.drawLinearGradient(
        bracketGrad,
        start: CGPoint(x: s * 0.5, y: bracketRect.maxY + strokeW),
        end: CGPoint(x: s * 0.5, y: bracketRect.minY - strokeW),
        options: []
    )
    ctx.restoreGState()

    let innerTilePath = CGPath(roundedRect: tileRect.insetBy(dx: s * 0.004, dy: s * 0.004), cornerWidth: cornerRadius - s * 0.004, cornerHeight: cornerRadius - s * 0.004, transform: nil)
    ctx.addPath(innerTilePath)
    ctx.setStrokeColor(p3Color(1, 1, 1, 0.14))
    ctx.setLineWidth(max(1.0, s * 0.005))
    ctx.strokePath()

    ctx.restoreGState()
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed writing \(url.path)"])
    }
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let assetsDir = root.appendingPathComponent("Resources/Assets.xcassets", isDirectory: true)
let iconSetDir = assetsDir.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconSetDir, withIntermediateDirectories: true)

let rootContents = """
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
"""
try rootContents.write(to: assetsDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

let master = renderMasterIcon(pixelSize: 1024)
try writePNG(master, to: root.appendingPathComponent("Resources/AppIcon-Master.png"))

var imagesJSON: [[String: String]] = []
for spec in specs {
    let px = spec.size * spec.scale
    let img = renderMasterIcon(pixelSize: px)
    try writePNG(img, to: iconSetDir.appendingPathComponent(spec.filename))
    imagesJSON.append([
        "filename": spec.filename,
        "idiom": "mac",
        "scale": "\(spec.scale)x",
        "size": "\(spec.size)x\(spec.size)"
    ])
}

let iconContents: [String: Any] = [
    "images": imagesJSON,
    "info": ["author": "xcode", "version": 1]
]
let jsonData = try JSONSerialization.data(withJSONObject: iconContents, options: [.prettyPrinted, .sortedKeys])
try jsonData.write(to: iconSetDir.appendingPathComponent("Contents.json"))
print("Generated refined AppIcon.appiconset (10 sizes) and Resources/AppIcon-Master.png")
