#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let W = 1200
let H = 630
let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

let ctx = CGContext(
    data: nil,
    width: W,
    height: H,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: space,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
)!
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

let bg = CGGradient(
    colorsSpace: space,
    colors: [c(0.066, 0.080, 0.115), c(0.039, 0.046, 0.066)] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])

let glow = CGGradient(
    colorsSpace: space,
    colors: [c(0.18, 0.49, 0.97, 0.30), c(0.05, 0.06, 0.09, 0.0)] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 930, y: 340), startRadius: 0, endCenter: CGPoint(x: 930, y: 340), endRadius: 520, options: [.drawsAfterEndLocation])

func drawText(_ text: String, rect: CGRect, size: CGFloat, weight: NSFont.Weight, color: NSColor, mono: Bool = false, lineSpacing: CGFloat = 4) {
    let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    let para = NSMutableParagraphStyle()
    para.lineSpacing = lineSpacing
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: para,
        .kern: size >= 44 ? -1.0 : -0.15
    ]
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSAttributedString(string: text, attributes: attrs).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    NSGraphicsContext.restoreGraphicsState()
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
if let iconImg = NSImage(contentsOf: root.appendingPathComponent("Resources/AppIcon-Master.png"))?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
    ctx.draw(iconImg, in: CGRect(x: 72, y: 452, width: 108, height: 108))
}

drawText("SuperCapture", rect: CGRect(x: 196, y: 482, width: 420, height: 52), size: 42, weight: .bold, color: .white)
drawText("Capture Once.\nPin Everywhere on macOS.", rect: CGRect(x: 74, y: 242, width: 660, height: 175), size: 52, weight: .bold, color: .white, lineSpacing: 8)
drawText("ScreenCaptureKit Display P3 capture, non-activating floating panels across Spaces, retained-mode annotations, and offline Vision OCR & QR.", rect: CGRect(x: 74, y: 128, width: 610, height: 94), size: 21, weight: .regular, color: NSColor.white.withAlphaComponent(0.78), lineSpacing: 6)

let tags = ["macOS 14+", "14-Day Trial", "$3.99/yr", "$9.99 Lifetime"]
var tx: CGFloat = 74
for t in tags {
    let tw: CGFloat = t.count > 12 ? 174 : 138
    let r = CGRect(x: tx, y: 54, width: tw, height: 40)
    let p = CGPath(roundedRect: r, cornerWidth: 10, cornerHeight: 10, transform: nil)
    ctx.addPath(p)
    ctx.setFillColor(c(1, 1, 1, 0.08))
    ctx.fillPath()
    ctx.addPath(p)
    ctx.setStrokeColor(c(1, 1, 1, 0.18))
    ctx.setLineWidth(1.2)
    ctx.strokePath()
    drawText(t, rect: CGRect(x: tx + 14, y: 63, width: tw - 28, height: 24), size: 15, weight: .semibold, color: NSColor.white.withAlphaComponent(0.92), mono: true)
    tx += tw + 12
}

if let hero = NSImage(contentsOf: root.appendingPathComponent("AppStore/Screenshots/en/01_hero_capture_action_bar.png"))?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
    let previewRect = CGRect(x: 726, y: 120, width: 424, height: 396)
    let path = CGPath(roundedRect: previewRect, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: c(0, 0, 0, 0.55))
    ctx.addPath(path)
    ctx.setFillColor(c(0.09, 0.11, 0.15))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let crop = hero.cropping(to: CGRect(x: 1120, y: 180, width: 1620, height: 1510)) ?? hero
    ctx.draw(crop, in: previewRect)
    ctx.restoreGState()

    ctx.addPath(path)
    ctx.setStrokeColor(c(0.24, 0.56, 1.0, 0.55))
    ctx.setLineWidth(2)
    ctx.strokePath()
}

let outURL = root.appendingPathComponent("docs/assets/og-card.jpg")
let dest = CGImageDestinationCreateWithURL(outURL as CFURL, "public.jpeg" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.90] as CFDictionary)
guard CGImageDestinationFinalize(dest) else {
    fputs("Failed writing og-card.jpg\n", stderr)
    exit(1)
}
print("Generated docs/assets/og-card.jpg (1200x630)")
