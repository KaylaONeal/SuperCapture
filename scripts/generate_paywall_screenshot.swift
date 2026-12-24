#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let W = 2880
let H = 1800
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
    colors: [c(0.072, 0.084, 0.115), c(0.036, 0.042, 0.060)] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])

let glow = CGGradient(
    colorsSpace: space,
    colors: [c(0.18, 0.49, 0.98, 0.22), c(0.05, 0.06, 0.09, 0.0)] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 1440, y: 980), startRadius: 0, endCenter: CGPoint(x: 1440, y: 980), endRadius: 960, options: [.drawsAfterEndLocation])

func fillRounded(_ rect: CGRect, radius: CGFloat, fill: CGColor, stroke: CGColor? = nil, lineWidth: CGFloat = 2) {
    let p = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(p)
    ctx.setFillColor(fill)
    ctx.fillPath()
    if let s = stroke {
        ctx.addPath(p)
        ctx.setStrokeColor(s)
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
    }
}

func drawText(_ text: String, rect: CGRect, size: CGFloat, weight: NSFont.Weight, color: NSColor, align: NSTextAlignment = .left, lineSpacing: CGFloat = 8) {
    let para = NSMutableParagraphStyle()
    para.alignment = align
    para.lineSpacing = lineSpacing
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: para
    ]
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSAttributedString(string: text, attributes: attrs).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    NSGraphicsContext.restoreGraphicsState()
}

let cardRect = CGRect(x: 560, y: 150, width: 1760, height: 1500)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 64, color: c(0, 0, 0, 0.55))
fillRounded(cardRect, radius: 36, fill: c(0.102, 0.116, 0.152), stroke: c(1, 1, 1, 0.14), lineWidth: 2)
ctx.restoreGState()

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
if let icon = NSImage(contentsOf: root.appendingPathComponent("Resources/AppIcon-Master.png"))?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
    ctx.draw(icon, in: CGRect(x: 1364, y: 1410, width: 152, height: 152))
}

drawText("SuperCapture Pro", rect: CGRect(x: 680, y: 1298, width: 1520, height: 84), size: 68, weight: .bold, color: .white, align: .center)
drawText("14-Day Free Trial Included. Unlock unlimited floating reference pins, image groups, Solo Mode, retained-mode history re-editing, and offline Vision OCR & QR.", rect: CGRect(x: 740, y: 1170, width: 1400, height: 110), size: 30, weight: .regular, color: NSColor.white.withAlphaComponent(0.76), align: .center, lineSpacing: 10)

let yearlyRect = CGRect(x: 680, y: 690, width: 730, height: 420)
fillRounded(yearlyRect, radius: 24, fill: c(0.14, 0.24, 0.44, 0.48), stroke: c(0.28, 0.58, 1.0, 0.90), lineWidth: 3)
fillRounded(CGRect(x: 724, y: 1034, width: 290, height: 46), radius: 12, fill: c(0.22, 0.53, 1.0, 1.0))
drawText("14-DAY FREE TRIAL", rect: CGRect(x: 724, y: 1043, width: 290, height: 32), size: 20, weight: .bold, color: .white, align: .center)
drawText("Pro Yearly", rect: CGRect(x: 724, y: 952, width: 640, height: 58), size: 42, weight: .bold, color: .white)
drawText("$3.99 / year", rect: CGRect(x: 724, y: 862, width: 640, height: 74), size: 58, weight: .bold, color: .white)
drawText("Auto-renewable subscription via Apple StoreKit 2. Free for 14 days, then $3.99/year. Cancel anytime in System Settings.", rect: CGRect(x: 724, y: 728, width: 640, height: 112), size: 24, weight: .regular, color: NSColor.white.withAlphaComponent(0.80), lineSpacing: 8)

let lifeRect = CGRect(x: 1470, y: 690, width: 730, height: 420)
fillRounded(lifeRect, radius: 24, fill: c(1, 1, 1, 0.05), stroke: c(1, 1, 1, 0.20), lineWidth: 2)
fillRounded(CGRect(x: 1514, y: 1034, width: 260, height: 46), radius: 12, fill: c(0.16, 0.68, 0.44, 0.95))
drawText("ONE-TIME UNLOCK", rect: CGRect(x: 1514, y: 1043, width: 260, height: 32), size: 20, weight: .bold, color: .white, align: .center)
drawText("Pro Lifetime", rect: CGRect(x: 1514, y: 952, width: 640, height: 58), size: 42, weight: .bold, color: .white)
drawText("$9.99 once", rect: CGRect(x: 1514, y: 862, width: 640, height: 74), size: 58, weight: .bold, color: .white)
drawText("Pay once, keep SuperCapture Pro permanently with Family Sharing. No recurring subscription.", rect: CGRect(x: 1514, y: 728, width: 640, height: 112), size: 24, weight: .regular, color: NSColor.white.withAlphaComponent(0.80), lineSpacing: 8)

let btnRect = CGRect(x: 940, y: 500, width: 1000, height: 96)
fillRounded(btnRect, radius: 20, fill: c(0.20, 0.52, 1.0, 1.0))
drawText("Start 14-Day Free Trial ($3.99/year after)", rect: CGRect(x: 940, y: 526, width: 1000, height: 48), size: 32, weight: .semibold, color: .white, align: .center)

let restoreRect = CGRect(x: 1080, y: 392, width: 720, height: 68)
fillRounded(restoreRect, radius: 16, fill: c(1, 1, 1, 0.08), stroke: c(1, 1, 1, 0.18), lineWidth: 1.5)
drawText("Restore Purchases", rect: CGRect(x: 1080, y: 408, width: 720, height: 38), size: 26, weight: .medium, color: NSColor.white.withAlphaComponent(0.92), align: .center)

drawText("Payment is charged to your Apple Account at confirmation of purchase or after the 14-day free trial ends. Subscriptions renew automatically unless canceled at least 24 hours before renewal in System Settings > Apple Account > Subscriptions.\nTerms & Support: kaylaoneal.github.io/SuperCapture/support.html   |   Privacy Policy: kaylaoneal.github.io/SuperCapture/privacy.html", rect: CGRect(x: 680, y: 200, width: 1520, height: 156), size: 22, weight: .regular, color: NSColor.white.withAlphaComponent(0.62), align: .center, lineSpacing: 8)

let outURL = root.appendingPathComponent("AppStore/Screenshots/iap-review-paywall.png")
let dest = CGImageDestinationCreateWithURL(outURL as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
guard CGImageDestinationFinalize(dest) else {
    fputs("Failed writing iap-review-paywall.png\n", stderr)
    exit(1)
}
print("Generated AppStore/Screenshots/iap-review-paywall.png")
