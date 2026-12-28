#!/usr/bin/env swift
import AppKit
import CoreGraphics
import CoreText
import Foundation

// High-craft 2880x1800 Mac App Store screenshot compositor combining
// Nano Banana editorial studio art backdrops with real Retina SuperCapture window captures.

let canvasW: CGFloat = 2880
let canvasH: CGFloat = 1800

struct Config {
    let rootDir: URL
    let backdropDir: URL
    let auditDir: URL
}

enum LocaleCode: String, CaseIterable {
    case en = "en"
    case zh = "zh-Hans"
}

func loadImage(_ url: URL) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        fatalError("Failed to load image: \(url.path)")
    }
    return img
}

func makeCanvasContext() -> CGContext {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
        data: nil,
        width: Int(canvasW),
        height: Int(canvasH),
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else {
        fatalError("Failed to create 24-bit opaque RGB CGContext")
    }
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setShouldSmoothFonts(true)
    return ctx
}

func saveOpaquePNG(_ ctx: CGContext, to url: URL) {
    guard let image = ctx.makeImage() else {
        fatalError("Failed to create image from context")
    }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fatalError("Failed to create PNG destination: \(url.path)")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to write PNG: \(url.path)")
    }
}

/// Draws image aspect-fill across canvas (CG coordinate origin = bottom-left)
func drawAspectFill(_ ctx: CGContext, image: CGImage, in rect: CGRect) {
    let imgW = CGFloat(image.width)
    let imgH = CGFloat(image.height)
    let scale = max(rect.width / imgW, rect.height / imgH)
    let drawW = imgW * scale
    let drawH = imgH * scale
    let drawRect = CGRect(
        x: rect.midX - drawW / 2,
        y: rect.midY - drawH / 2,
        width: drawW,
        height: drawH
    )
    ctx.saveGState()
    ctx.clip(to: rect)
    ctx.draw(image, in: drawRect)
    ctx.restoreGState()
}

/// Top-left helper converting top-down coordinates (y=0 at top) into CG bottom-left CGRect
func topRect(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
    CGRect(x: x, y: canvasH - y - height, width: width, height: height)
}

/// Draws a real macOS app screenshot cleanly framed with rounded corners, multi-layer soft shadow, and subtle rim highlight.
func drawFramedWindow(
    _ ctx: CGContext,
    image: CGImage,
    topLeftRect: CGRect,
    cornerRadius: CGFloat = 24,
    isDarkBackdrop: Bool,
    shadowElevation: CGFloat = 1.0
) {
    let cgRect = topRect(x: topLeftRect.origin.x, y: topLeftRect.origin.y, width: topLeftRect.width, height: topLeftRect.height)
    let path = CGPath(roundedRect: cgRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Layer 1: Wide ambient shadow
    ctx.saveGState()
    let ambientAlpha: CGFloat = isDarkBackdrop ? 0.56 : 0.22
    ctx.setShadow(
        offset: CGSize(width: 0, height: -28 * shadowElevation),
        blur: 76 * shadowElevation,
        color: CGColor(srgbRed: 0.02, green: 0.03, blue: 0.06, alpha: ambientAlpha)
    )
    ctx.addPath(path)
    ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.06, blue: 0.09, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Layer 2: Tight contact shadow
    ctx.saveGState()
    let contactAlpha: CGFloat = isDarkBackdrop ? 0.42 : 0.14
    ctx.setShadow(
        offset: CGSize(width: 0, height: -8 * shadowElevation),
        blur: 20 * shadowElevation,
        color: CGColor(srgbRed: 0.02, green: 0.03, blue: 0.06, alpha: contactAlpha)
    )
    ctx.addPath(path)
    ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.06, blue: 0.09, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clipped real Retina screenshot
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.draw(image, in: cgRect)
    ctx.restoreGState()

    // Subtle specular glass border rim
    ctx.saveGState()
    let strokeRect = cgRect.insetBy(dx: 0.75, dy: 0.75)
    let strokePath = CGPath(roundedRect: strokeRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.addPath(strokePath)
    ctx.setLineWidth(1.5)
    let rimColor = isDarkBackdrop
        ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.20)
        : CGColor(srgbRed: 0.08, green: 0.10, blue: 0.16, alpha: 0.12)
    ctx.setStrokeColor(rimColor)
    ctx.strokePath()
    ctx.restoreGState()
}

func aspectFittedRect(image: CGImage, maxWidth: CGFloat, maxHeight: CGFloat, centerX: CGFloat, topY: CGFloat) -> CGRect {
    let imgW = CGFloat(image.width)
    let imgH = CGFloat(image.height)
    let scale = min(maxWidth / imgW, maxHeight / imgH)
    let w = (imgW * scale).rounded()
    let h = (imgH * scale).rounded()
    return CGRect(x: (centerX - w / 2).rounded(), y: topY.rounded(), width: w, height: h)
}

func drawText(
    _ ctx: CGContext,
    _ text: String,
    topLeftRect: CGRect,
    fontSize: CGFloat,
    weight: NSFont.Weight,
    color: NSColor,
    alignment: NSTextAlignment = .left,
    lineSpacing: CGFloat = 8,
    kern: CGFloat = -0.5,
    isChinese: Bool = false
) {
    let font: NSFont
    if isChinese {
        let name = weight == .bold || weight == .semibold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
        font = NSFont(name: name, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize, weight: weight)
    } else {
        font = NSFont.systemFont(ofSize: fontSize, weight: weight)
    }

    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineSpacing = lineSpacing

    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: style,
        .kern: kern
    ]
    let attributed = NSAttributedString(string: text, attributes: attrs)

    let cgRect = topRect(x: topLeftRect.origin.x, y: topLeftRect.origin.y, width: topLeftRect.width, height: topLeftRect.height)
    ctx.saveGState()
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    attributed.draw(with: cgRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    NSGraphicsContext.restoreGraphicsState()
    ctx.restoreGState()
}

func drawPill(
    _ ctx: CGContext,
    text: String,
    topLeftOrigin: CGPoint,
    fontSize: CGFloat = 22,
    isDarkBackdrop: Bool,
    isChinese: Bool = false,
    accentDotColor: NSColor? = nil
) -> CGFloat {
    let font = isChinese
        ? (NSFont(name: "PingFangSC-Medium", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize, weight: .medium))
        : NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    let textColor = isDarkBackdrop ? NSColor(white: 1.0, alpha: 0.90) : NSColor(srgbRed: 0.10, green: 0.12, blue: 0.18, alpha: 0.88)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor, .kern: isChinese ? 0.2 : 0.4]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let measured = attrStr.size()

    let dotSpace: CGFloat = accentDotColor != nil ? 22 : 0
    let padH: CGFloat = 24
    let pillH: CGFloat = 50
    let pillW = ceil(measured.width) + padH * 2 + dotSpace
    let cgRect = topRect(x: topLeftOrigin.x, y: topLeftOrigin.y, width: pillW, height: pillH)
    let pillPath = CGPath(roundedRect: cgRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)

    ctx.saveGState()
    ctx.addPath(pillPath)
    let fillColor = isDarkBackdrop
        ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.10)
        : CGColor(srgbRed: 0.08, green: 0.10, blue: 0.16, alpha: 0.065)
    ctx.setFillColor(fillColor)
    ctx.fillPath()

    ctx.addPath(pillPath)
    ctx.setLineWidth(1.25)
    let strokeColor = isDarkBackdrop
        ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.20)
        : CGColor(srgbRed: 0.08, green: 0.10, blue: 0.16, alpha: 0.13)
    ctx.setStrokeColor(strokeColor)
    ctx.strokePath()

    if let dot = accentDotColor {
        let dotRect = CGRect(x: cgRect.minX + padH, y: cgRect.midY - 6, width: 12, height: 12)
        ctx.setFillColor(dot.cgColor)
        ctx.fillEllipse(in: dotRect)
    }

    let textX = cgRect.minX + padH + dotSpace
    let textY = cgRect.midY - measured.height / 2 + 1
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    attrStr.draw(at: NSPoint(x: textX, y: textY))
    NSGraphicsContext.restoreGraphicsState()
    ctx.restoreGState()

    return pillW
}

func drawCenteredPill(
    _ ctx: CGContext,
    text: String,
    centerX: CGFloat,
    topY: CGFloat,
    isDarkBackdrop: Bool,
    isChinese: Bool,
    accentDotColor: NSColor? = nil
) {
    let font = isChinese
        ? (NSFont(name: "PingFangSC-Medium", size: 22) ?? NSFont.systemFont(ofSize: 22, weight: .medium))
        : NSFont.systemFont(ofSize: 21, weight: .semibold)
    let measured = NSAttributedString(string: text, attributes: [.font: font, .kern: isChinese ? 0.3 : 1.4]).size()
    let dotSpace: CGFloat = accentDotColor != nil ? 22 : 0
    let pillW = ceil(measured.width) + 48 + dotSpace
    _ = drawPill(
        ctx,
        text: text,
        topLeftOrigin: CGPoint(x: centerX - pillW / 2, y: topY),
        fontSize: isChinese ? 22 : 21,
        isDarkBackdrop: isDarkBackdrop,
        isChinese: isChinese,
        accentDotColor: accentDotColor
    )
}

func drawAppIconBadge(_ ctx: CGContext, icon: CGImage, topLeft: CGPoint, size: CGFloat) {
    let cgRect = topRect(x: topLeft.x, y: topLeft.y, width: size, height: size)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -10),
        blur: 28,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)
    )
    ctx.draw(icon, in: cgRect)
    ctx.restoreGState()
}

// MARK: - Slide Generators

func generateSlide1(cfg: Config, locale: LocaleCode, icon: CGImage, bg: CGImage, output: URL) {
    let ctx = makeCanvasContext()
    let zh = (locale == .zh)
    drawAspectFill(ctx, image: bg, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

    // Left subtle dark readability scrim
    let scrimColors = [
        CGColor(srgbRed: 0.03, green: 0.04, blue: 0.07, alpha: 0.52),
        CGColor(srgbRed: 0.03, green: 0.04, blue: 0.07, alpha: 0.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: scrimColors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: canvasH / 2), end: CGPoint(x: 1300, y: canvasH / 2), options: [])
    }

    // App Icon + Brand Name
    drawAppIconBadge(ctx, icon: icon, topLeft: CGPoint(x: 136, y: 292), size: 120)
    drawText(
        ctx,
        "SuperCapture",
        topLeftRect: CGRect(x: 278, y: 318, width: 480, height: 50),
        fontSize: 36,
        weight: .semibold,
        color: NSColor(white: 1.0, alpha: 0.92),
        kern: -0.4,
        isChinese: false
    )
    drawText(
        ctx,
        zh ? "macOS 光学级截屏与贴图工作区" : "Optical Screenshot Studio for macOS",
        topLeftRect: CGRect(x: 278, y: 362, width: 620, height: 34),
        fontSize: 21,
        weight: .medium,
        color: NSColor(white: 1.0, alpha: 0.56),
        kern: 0,
        isChinese: zh
    )

    // Hero Headline
    drawText(
        ctx,
        zh ? "一框即达，\n所见即所得。" : "Capture Once.\nAct Instantly.",
        topLeftRect: CGRect(x: 136, y: 472, width: 920, height: 300),
        fontSize: zh ? 104 : 108,
        weight: .bold,
        color: .white,
        lineSpacing: zh ? 16 : 6,
        kern: zh ? -1.0 : -2.6,
        isChinese: zh
    )

    // Subtitle
    drawText(
        ctx,
        zh
            ? "选区下方弹出快捷操作栏：一键悬浮贴图、离线 OCR 识字、扫码、保存或直接进入矢量标注，全链路 Display P3 精准还原。"
            : "A compact action bar docks right beneath your selection for one-click Pin, Vision OCR, QR decode, Save, Copy, or instant vector markup.",
        topLeftRect: CGRect(x: 136, y: zh ? 798 : 780, width: 820, height: 220),
        fontSize: zh ? 32 : 33,
        weight: .regular,
        color: NSColor(white: 1.0, alpha: 0.78),
        lineSpacing: 12,
        kern: -0.2,
        isChinese: zh
    )

    // Feature pills row 1 + row 2
    let pills: [(String, NSColor)] = zh
        ? [("选区快捷栏", NSColor(srgbRed: 0.25, green: 0.56, blue: 1.0, alpha: 1)),
           ("离线 OCR", NSColor(srgbRed: 0.12, green: 0.80, blue: 0.56, alpha: 1)),
           ("Display P3", NSColor(srgbRed: 0.98, green: 0.65, blue: 0.14, alpha: 1))]
        : [("Quick Action Bar", NSColor(srgbRed: 0.25, green: 0.56, blue: 1.0, alpha: 1)),
           ("Offline OCR", NSColor(srgbRed: 0.12, green: 0.80, blue: 0.56, alpha: 1)),
           ("Display P3", NSColor(srgbRed: 0.98, green: 0.65, blue: 0.14, alpha: 1))]

    var px: CGFloat = 136
    var py: CGFloat = 1048
    for (label, dot) in pills {
        let w = drawPill(ctx, text: label, topLeftOrigin: CGPoint(x: px, y: py), fontSize: 22, isDarkBackdrop: true, isChinese: zh, accentDotColor: dot)
        px += w + 16
        if px > 780 {
            px = 136
            py += 68
        }
    }

    // Real Retina capture overlay with Snipaste quick bar
    let captureShot = loadImage(cfg.auditDir.appendingPathComponent("09-capture-snipaste-bar.png"))
    let winRect = aspectFittedRect(image: captureShot, maxWidth: 1690, maxHeight: 1120, centerX: 1900, topY: 345)
    drawFramedWindow(ctx, image: captureShot, topLeftRect: winRect, cornerRadius: 24, isDarkBackdrop: true, shadowElevation: 1.25)

    saveOpaquePNG(ctx, to: output)
}

func generateSlide2(cfg: Config, locale: LocaleCode, bg: CGImage, output: URL) {
    let ctx = makeCanvasContext()
    let zh = (locale == .zh)
    drawAspectFill(ctx, image: bg, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

    let ink = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.13, alpha: 1.0)
    let subInk = NSColor(srgbRed: 0.14, green: 0.16, blue: 0.22, alpha: 0.72)

    drawCenteredPill(
        ctx,
        text: zh ? "4 位 PIN 码 · 局域网与点对点 WI-FI" : "4-DIGIT PIN · LAN & PEER-TO-PEER WI-FI",
        centerX: canvasW / 2,
        topY: 96,
        isDarkBackdrop: false,
        isChinese: zh,
        accentDotColor: NSColor(srgbRed: 0.05, green: 0.65, blue: 0.44, alpha: 1)
    )

    drawText(
        ctx,
        zh ? "附近 Mac 实时协同白板。" : "Draw Together on Any Nearby Mac.",
        topLeftRect: CGRect(x: 160, y: 168, width: canvasW - 320, height: 120),
        fontSize: zh ? 90 : 92,
        weight: .bold,
        color: ink,
        alignment: .center,
        kern: zh ? -1.0 : -2.2,
        isChinese: zh
    )

    drawText(
        ctx,
        zh
            ? "生成 4 位会话 PIN 码即刻邀请身边设备实时共绘，多端无冲突同步与实时光标，无需云端上传。"
            : "Share a live studio whiteboard with a 4-digit PIN — encrypted peer-to-peer vector sync and live collaborator cursors.",
        topLeftRect: CGRect(x: 340, y: 294, width: canvasW - 680, height: 96),
        fontSize: zh ? 30 : 31,
        weight: .regular,
        color: subInk,
        alignment: .center,
        lineSpacing: 8,
        kern: -0.2,
        isChinese: zh
    )

    // Left-center primary whiteboard studio + overlapping Share Host PIN popover
    let wbShot = loadImage(cfg.auditDir.appendingPathComponent("10-whiteboard-collab-studio.png"))
    let hostShot = loadImage(cfg.auditDir.appendingPathComponent("11-whiteboard-share-host-dark.png"))

    let wbRect = aspectFittedRect(image: wbShot, maxWidth: 1860, maxHeight: 1240, centerX: 1140, topY: 440)
    drawFramedWindow(ctx, image: wbShot, topLeftRect: wbRect, cornerRadius: 24, isDarkBackdrop: false, shadowElevation: 1.15)

    let hostRect = aspectFittedRect(image: hostShot, maxWidth: 660, maxHeight: 860, centerX: 2345, topY: 660)
    drawFramedWindow(ctx, image: hostShot, topLeftRect: hostRect, cornerRadius: 24, isDarkBackdrop: false, shadowElevation: 1.45)

    saveOpaquePNG(ctx, to: output)
}

func generateSlide3(cfg: Config, locale: LocaleCode, bg: CGImage, output: URL) {
    let ctx = makeCanvasContext()
    let zh = (locale == .zh)
    drawAspectFill(ctx, image: bg, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

    drawText(
        ctx,
        zh ? "每一笔矢量标注，\n随时可再编辑。" : "Every Stroke\nStays Editable.",
        topLeftRect: CGRect(x: 156, y: 108, width: 1160, height: 260),
        fontSize: zh ? 86 : 90,
        weight: .bold,
        color: .white,
        lineSpacing: zh ? 12 : 4,
        kern: zh ? -1.0 : -2.2,
        isChinese: zh
    )

    drawText(
        ctx,
        zh
            ? "保留模式矢量画布支持选中、旋转、套索多选、动态马赛克打码、放大镜透镜与步进历史回放。"
            : "Retained-mode vector engine with click & lasso selection, dynamic mosaic redaction, zoom loupe, and step-by-step history replay.",
        topLeftRect: CGRect(x: 1380, y: 126, width: 1340, height: 150),
        fontSize: zh ? 30 : 31,
        weight: .regular,
        color: NSColor(white: 1.0, alpha: 0.78),
        lineSpacing: 10,
        kern: -0.2,
        isChinese: zh
    )

    let pills = zh ? ["矢量保留模式", "动态马赛克", "历史步骤回放"] : ["Retained Vector", "Live Mosaic", "History Replay"]
    var px: CGFloat = 1380
    for label in pills {
        let w = drawPill(ctx, text: label, topLeftOrigin: CGPoint(x: px, y: 274), fontSize: 21, isDarkBackdrop: true, isChinese: zh)
        px += w + 14
    }

    let studioShot = loadImage(cfg.auditDir.appendingPathComponent("06-annotation-studio.png"))
    let studioRect = aspectFittedRect(image: studioShot, maxWidth: 1960, maxHeight: 1290, centerX: canvasW / 2, topY: 416)
    drawFramedWindow(ctx, image: studioShot, topLeftRect: studioRect, cornerRadius: 24, isDarkBackdrop: true, shadowElevation: 1.3)

    saveOpaquePNG(ctx, to: output)
}

func generateSlide4(cfg: Config, locale: LocaleCode, bg: CGImage, output: URL) {
    let ctx = makeCanvasContext()
    let zh = (locale == .zh)
    drawAspectFill(ctx, image: bg, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

    let ink = NSColor(srgbRed: 0.08, green: 0.10, blue: 0.15, alpha: 1.0)
    let subInk = NSColor(srgbRed: 0.14, green: 0.17, blue: 0.24, alpha: 0.74)

    drawCenteredPill(
        ctx,
        text: zh ? "悬浮贴图分组 · 本地历史检索" : "FLOATING PINS · SOLO MODE · LOCAL HISTORY",
        centerX: canvasW / 2,
        topY: 96,
        isDarkBackdrop: false,
        isChinese: zh,
        accentDotColor: NSColor(srgbRed: 0.18, green: 0.49, blue: 0.96, alpha: 1)
    )

    drawText(
        ctx,
        zh ? "跨全屏悬浮参考与历史复编辑。" : "Pin References Above Every Space.",
        topLeftRect: CGRect(x: 160, y: 168, width: canvasW - 320, height: 120),
        fontSize: zh ? 88 : 90,
        weight: .bold,
        color: ink,
        alignment: .center,
        kern: zh ? -1.0 : -2.2,
        isChinese: zh
    )

    drawText(
        ctx,
        zh
            ? "非激活悬浮参考窗随全屏桌面同步停留，支持分组独奏、穿透点击与历史记录一键恢复二次编辑。"
            : "Keep captures, notes, and color cards floating across full-screen Spaces without stealing focus — plus instant search across history.",
        topLeftRect: CGRect(x: 320, y: 294, width: canvasW - 640, height: 96),
        fontSize: zh ? 30 : 31,
        weight: .regular,
        color: subInk,
        alignment: .center,
        lineSpacing: 8,
        kern: -0.2,
        isChinese: zh
    )

    let historyShot = loadImage(cfg.auditDir.appendingPathComponent("02-history-light.png"))
    let pinsShot = loadImage(cfg.auditDir.appendingPathComponent("03-pingroups-light.png"))

    let histRect = aspectFittedRect(image: historyShot, maxWidth: 1640, maxHeight: 1090, centerX: 1020, topY: 438)
    drawFramedWindow(ctx, image: historyShot, topLeftRect: histRect, cornerRadius: 22, isDarkBackdrop: false, shadowElevation: 1.05)

    let pinRect = aspectFittedRect(image: pinsShot, maxWidth: 1420, maxHeight: 990, centerX: 2020, topY: 660)
    drawFramedWindow(ctx, image: pinsShot, topLeftRect: pinRect, cornerRadius: 22, isDarkBackdrop: false, shadowElevation: 1.4)

    saveOpaquePNG(ctx, to: output)
}

func generateSlide5(cfg: Config, locale: LocaleCode, bg: CGImage, output: URL) {
    let ctx = makeCanvasContext()
    let zh = (locale == .zh)
    drawAspectFill(ctx, image: bg, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

    drawCenteredPill(
        ctx,
        text: zh ? "100% 本地离线 · 14 天全功能免费试用" : "100% ON-DEVICE PRIVACY · 14-DAY FREE TRIAL",
        centerX: canvasW / 2,
        topY: 94,
        isDarkBackdrop: true,
        isChinese: zh,
        accentDotColor: NSColor(srgbRed: 0.96, green: 0.62, blue: 0.05, alpha: 1)
    )

    drawText(
        ctx,
        zh ? "原生 macOS 质感与透明定价。" : "Native macOS Craft. Fair Pricing.",
        topLeftRect: CGRect(x: 160, y: 164, width: canvasW - 320, height: 118),
        fontSize: zh ? 88 : 90,
        weight: .bold,
        color: .white,
        alignment: .center,
        kern: zh ? -1.0 : -2.2,
        isChinese: zh
    )

    drawText(
        ctx,
        zh
            ? "拖拽应用图标即刻完成系统权限配置，本地离线 Vision 识字，年付 $3.99 或 $9.99 永久买断。"
            : "Guided drag-to-grant setup, offline Apple Vision OCR, and simple Pro plans — $3.99/year or $9.99 once forever.",
        topLeftRect: CGRect(x: 340, y: 288, width: canvasW - 680, height: 96),
        fontSize: zh ? 30 : 31,
        weight: .regular,
        color: NSColor(white: 1.0, alpha: 0.78),
        alignment: .center,
        lineSpacing: 8,
        kern: -0.2,
        isChinese: zh
    )

    let permShot = loadImage(cfg.auditDir.appendingPathComponent("04b-permissions-drag-guide-dark.png"))
    let paywallShot = loadImage(cfg.auditDir.appendingPathComponent("05-paywall-dark.png"))

    let permRect = aspectFittedRect(image: permShot, maxWidth: 1020, maxHeight: 1180, centerX: 880, topY: 454)
    drawFramedWindow(ctx, image: permShot, topLeftRect: permRect, cornerRadius: 24, isDarkBackdrop: true, shadowElevation: 1.25)

    let payRect = aspectFittedRect(image: paywallShot, maxWidth: 1060, maxHeight: 1180, centerX: 2010, topY: 462)
    drawFramedWindow(ctx, image: paywallShot, topLeftRect: payRect, cornerRadius: 24, isDarkBackdrop: true, shadowElevation: 1.35)

    saveOpaquePNG(ctx, to: output)
}

func generateIAPReviewPaywall(cfg: Config, bg: CGImage, output: URL) {
    let ctx = makeCanvasContext()
    drawAspectFill(ctx, image: bg, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

    drawText(
        ctx,
        "SuperCapture Pro — StoreKit 2 Plans",
        topLeftRect: CGRect(x: 160, y: 110, width: canvasW - 320, height: 100),
        fontSize: 72,
        weight: .bold,
        color: .white,
        alignment: .center,
        kern: -1.8,
        isChinese: false
    )
    drawText(
        ctx,
        "Pro Yearly ($3.99/yr with 14-day free trial) · Pro Lifetime ($9.99 one-time) · Restore Purchases",
        topLeftRect: CGRect(x: 240, y: 214, width: canvasW - 480, height: 64),
        fontSize: 28,
        weight: .regular,
        color: NSColor(white: 1.0, alpha: 0.78),
        alignment: .center,
        kern: -0.2,
        isChinese: false
    )

    let lightShot = loadImage(cfg.auditDir.appendingPathComponent("05-paywall-light.png"))
    let darkShot = loadImage(cfg.auditDir.appendingPathComponent("05-paywall-dark.png"))

    let leftRect = aspectFittedRect(image: lightShot, maxWidth: 1080, maxHeight: 1240, centerX: 860, topY: 360)
    drawFramedWindow(ctx, image: lightShot, topLeftRect: leftRect, cornerRadius: 24, isDarkBackdrop: true, shadowElevation: 1.2)

    let rightRect = aspectFittedRect(image: darkShot, maxWidth: 1080, maxHeight: 1240, centerX: 2020, topY: 360)
    drawFramedWindow(ctx, image: darkShot, topLeftRect: rightRect, cornerRadius: 24, isDarkBackdrop: true, shadowElevation: 1.35)

    saveOpaquePNG(ctx, to: output)
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count >= 4 else {
    fputs("Usage: generate_store_screenshots.swift <repo-root> <backdrops-dir> <ui-audit-dir>\n", stderr)
    exit(2)
}

let cfg = Config(
    rootDir: URL(fileURLWithPath: args[1], isDirectory: true),
    backdropDir: URL(fileURLWithPath: args[2], isDirectory: true),
    auditDir: URL(fileURLWithPath: args[3], isDirectory: true)
)

let icon = loadImage(cfg.rootDir.appendingPathComponent("Resources/AppIcon-Master.png"))
let bg1 = loadImage(cfg.backdropDir.appendingPathComponent("bg-01.jpg"))
let bg2 = loadImage(cfg.backdropDir.appendingPathComponent("bg-02.jpg"))
let bg3 = loadImage(cfg.backdropDir.appendingPathComponent("bg-03.jpg"))
let bg4 = loadImage(cfg.backdropDir.appendingPathComponent("bg-04.jpg"))
let bg5 = loadImage(cfg.backdropDir.appendingPathComponent("bg-05.jpg"))

for locale in LocaleCode.allCases {
    let dir = cfg.rootDir.appendingPathComponent("AppStore/Screenshots/\(locale.rawValue)", isDirectory: true)
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    generateSlide1(cfg: cfg, locale: locale, icon: icon, bg: bg1, output: dir.appendingPathComponent("01_hero_capture_action_bar.png"))
    generateSlide2(cfg: cfg, locale: locale, bg: bg2, output: dir.appendingPathComponent("02_collaborative_whiteboard_pin.png"))
    generateSlide3(cfg: cfg, locale: locale, bg: bg3, output: dir.appendingPathComponent("03_retained_mode_annotations.png"))
    generateSlide4(cfg: cfg, locale: locale, bg: bg4, output: dir.appendingPathComponent("04_floating_pins_and_history.png"))
    generateSlide5(cfg: cfg, locale: locale, bg: bg5, output: dir.appendingPathComponent("05_native_craft_and_pricing.png"))
    print("Generated 5 screenshots for \(locale.rawValue)")
}

generateIAPReviewPaywall(
    cfg: cfg,
    bg: bg5,
    output: cfg.rootDir.appendingPathComponent("AppStore/Screenshots/iap-review-paywall.png")
)
print("Generated iap-review-paywall.png")
