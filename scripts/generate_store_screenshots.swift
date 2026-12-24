#!/usr/bin/env swift
import AppKit
import CoreGraphics
import CoreImage
import CoreText
import Foundation

struct LocalizedSlideCopy {
    let locale: String
    let slide1Title: String
    let slide1Sub: String
    let slide2Title: String
    let slide2Sub: String
    let slide3Title: String
    let slide3Sub: String
    let slide4Title: String
    let slide4Sub: String
    let slide5Title: String
    let slide5Sub: String
    let trialBadge: String
    let yearlyLabel: String
    let lifetimeLabel: String
    let masLabel: String
    let directLabel: String
}

let copies: [LocalizedSlideCopy] = [
    LocalizedSlideCopy(
        locale: "en",
        slide1Title: "Capture Once.\nPin Everywhere.",
        slide1Sub: "Pixel-exact ScreenCaptureKit capture with Display P3 fidelity and live loupe.",
        slide2Title: "Float References\nOver Full-Screen Apps.",
        slide2Sub: "Non-activating panels follow every Space. Scroll to zoom, Option-scroll for opacity, isolate in Solo Mode.",
        slide3Title: "Every Stroke\nStays Editable.",
        slide3Sub: "Retained-mode vector annotations, live mosaic redaction, magnify lens, and step-by-step history replay.",
        slide4Title: "Extract Text & QR\nOffline in Milliseconds.",
        slide4Sub: "On-device Apple Vision OCR (EN / ZH / JA), barcode decoding, and lazy file promises for Finder and Figma.",
        slide5Title: "Built for macOS.\nSimple, Fair Pricing.",
        slide5Sub: "Zero telemetry. Password-manager privacy exclusions. Start with a 14-day full trial.",
        trialBadge: "14-Day Free Trial",
        yearlyLabel: "$3.99 / year",
        lifetimeLabel: "$9.99 Lifetime",
        masLabel: "Mac App Store · Strict App Sandbox",
        directLabel: "Direct Full Edition · AX Hierarchy + CLI + Hot Corners"
    ),
    LocalizedSlideCopy(
        locale: "zh-Hans",
        slide1Title: "一帧精准捕获，\n随处悬浮参照。",
        slide1Sub: "基于 ScreenCaptureKit 的 Display P3 原生截屏管线，内置高精度放大镜与 1px 微调。",
        slide2Title: "跨全屏空间悬浮，\n毫不打断工作焦点。",
        slide2Sub: "非激活贴图窗跟随每个虚拟桌面；滚轮缩放、调透明度、分组管理与独奏模式一键切换。",
        slide3Title: "每一笔标注，\n随时可二次编辑。",
        slide3Sub: "保留模式矢量场景、动态马赛克打码、放大镜透镜、可排序色板与完整历史步骤回放。",
        slide4Title: "本地离线提取文字，\n毫秒级解码二维码。",
        slide4Sub: "Apple Vision 中英日 OCR 识别、二维码解码，以及不堆垃圾文件的延迟剪贴板与文件承诺。",
        slide5Title: "原生极致设计，\n透明克制定价。",
        slide5Sub: "全程离线无追踪，自动排除密码管理器历史。下载即享 14 天全功能免费试用。",
        trialBadge: "14 天免费试用",
        yearlyLabel: "$3.99 / 年付",
        lifetimeLabel: "$9.99 永久买断",
        masLabel: "Mac App Store · 严格应用沙盒",
        directLabel: "官网直装完整版 · AX 控件层级 + CLI + 触发角"
    )
]

let W = 2880
let H = 1800
let p3Space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: p3Space, components: [r, g, b, a])!
}

func makeOpaqueContext() -> CGContext {
    let ctx = CGContext(
        data: nil,
        width: W,
        height: H,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: p3Space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    return ctx
}

func drawText(
    _ text: String,
    in ctx: CGContext,
    rect: CGRect,
    fontSize: CGFloat,
    weight: NSFont.Weight = .bold,
    color: NSColor,
    alignment: NSTextAlignment = .left,
    lineSpacing: CGFloat = 6,
    monospaced: Bool = false
) {
    let font: NSFont = monospaced
        ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: weight)
        : NSFont.systemFont(ofSize: fontSize, weight: weight)
    let para = NSMutableParagraphStyle()
    para.alignment = alignment
    para.lineSpacing = lineSpacing
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: para,
        .kern: fontSize >= 64 ? -1.4 : -0.2
    ]
    let nsString = NSAttributedString(string: text, attributes: attrs)
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.current = nsCtx
    nsString.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    NSGraphicsContext.restoreGraphicsState()
}

func fillRounded(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat, fill: CGColor, stroke: CGColor? = nil, lineWidth: CGFloat = 1.5, shadowBlur: CGFloat = 0, shadowY: CGFloat = 0, shadowAlpha: CGFloat = 0.45) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    if shadowBlur > 0 {
        ctx.setShadow(offset: CGSize(width: 0, height: shadowY), blur: shadowBlur, color: c(0, 0, 0, shadowAlpha))
    }
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
    ctx.restoreGState()
    if let stroke {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

func drawDarkBackdrop(_ ctx: CGContext, accentX: CGFloat, accentY: CGFloat, accentColor: CGColor) {
    let bgGrad = CGGradient(
        colorsSpace: p3Space,
        colors: [c(0.068, 0.080, 0.112), c(0.042, 0.049, 0.068)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])

    let glow = CGGradient(
        colorsSpace: p3Space,
        colors: [accentColor, c(0.05, 0.06, 0.09, 0)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: accentX, y: accentY), startRadius: 0, endCenter: CGPoint(x: accentX, y: accentY), endRadius: 1100, options: [.drawsAfterEndLocation])
}

func drawLightBackdrop(_ ctx: CGContext) {
    let bgGrad = CGGradient(
        colorsSpace: p3Space,
        colors: [c(0.968, 0.968, 0.960), c(0.928, 0.935, 0.952)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])
}

func drawMacWindowChrome(_ ctx: CGContext, rect: CGRect, title: String, dark: Bool = true) {
    let fill = dark ? c(0.095, 0.110, 0.145) : c(1, 1, 1)
    let stroke = dark ? c(1, 1, 1, 0.14) : c(0, 0, 0, 0.10)
    fillRounded(ctx, rect, radius: 24, fill: fill, stroke: stroke, lineWidth: 2, shadowBlur: 65, shadowY: -26, shadowAlpha: dark ? 0.55 : 0.18)

    let barH: CGFloat = 54
    let dotY = rect.maxY - barH / 2
    let dots: [(CGFloat, CGColor)] = [
        (rect.minX + 34, c(0.96, 0.36, 0.34)),
        (rect.minX + 64, c(0.98, 0.74, 0.22)),
        (rect.minX + 94, c(0.19, 0.78, 0.35))
    ]
    for (x, col) in dots {
        ctx.setFillColor(col)
        ctx.fillEllipse(in: CGRect(x: x - 8, y: dotY - 8, width: 16, height: 16))
    }
    drawText(title, in: ctx, rect: CGRect(x: rect.minX + 140, y: dotY - 14, width: rect.width - 280, height: 28), fontSize: 22, weight: .medium, color: dark ? NSColor.white.withAlphaComponent(0.65) : NSColor.black.withAlphaComponent(0.55), alignment: .center)

    ctx.setStrokeColor(dark ? c(1, 1, 1, 0.08) : c(0, 0, 0, 0.08))
    ctx.setLineWidth(1.5)
    ctx.move(to: CGPoint(x: rect.minX, y: rect.maxY - barH))
    ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - barH))
    ctx.strokePath()
}

func drawCodeMockLines(_ ctx: CGContext, inside rect: CGRect) {
    let lines: [(String, NSColor)] = [
        ("struct CapturePipeline: Sendable {", NSColor(red: 0.45, green: 0.72, blue: 1.0, alpha: 1)),
        ("    let colorSpace = CGColorSpace.displayP3", NSColor(red: 0.90, green: 0.93, blue: 0.98, alpha: 0.9)),
        ("    let scaleFactor = window.backingScaleFactor", NSColor(red: 0.90, green: 0.93, blue: 0.98, alpha: 0.9)),
        ("    func snap(_ filter: SCContentFilter) async throws -> CGImage {", NSColor(red: 0.98, green: 0.74, blue: 0.26, alpha: 0.95)),
        ("        try await SCScreenshotManager.captureImage(", NSColor(red: 0.55, green: 0.92, blue: 0.74, alpha: 0.95)),
        ("            contentFilter: filter,", NSColor(red: 0.85, green: 0.88, blue: 0.95, alpha: 0.85)),
        ("            configuration: streamConfig", NSColor(red: 0.85, green: 0.88, blue: 0.95, alpha: 0.85)),
        ("        )", NSColor(red: 0.55, green: 0.92, blue: 0.74, alpha: 0.95)),
        ("    }", NSColor(red: 0.98, green: 0.74, blue: 0.26, alpha: 0.95)),
        ("}", NSColor(red: 0.45, green: 0.72, blue: 1.0, alpha: 1))
    ]
    var y = rect.maxY - 96
    for (idx, item) in lines.enumerated() {
        drawText(String(format: "%2d", idx + 1), in: ctx, rect: CGRect(x: rect.minX + 26, y: y, width: 42, height: 34), fontSize: 23, weight: .regular, color: NSColor.white.withAlphaComponent(0.28), monospaced: true)
        drawText(item.0, in: ctx, rect: CGRect(x: rect.minX + 82, y: y, width: rect.width - 110, height: 34), fontSize: 23, weight: .medium, color: item.1, monospaced: true)
        y -= 48
    }
}

func drawHUDCapsule(_ ctx: CGContext, centerX: CGFloat, y: CGFloat) {
    let w: CGFloat = 1040
    let h: CGFloat = 86
    let rect = CGRect(x: centerX - w / 2, y: y, width: w, height: h)
    fillRounded(ctx, rect, radius: 22, fill: c(0.11, 0.13, 0.18, 0.96), stroke: c(1, 1, 1, 0.22), lineWidth: 2, shadowBlur: 40, shadowY: -16, shadowAlpha: 0.55)

    let pills = ["Select", "Rect", "Arrow", "Mosaic", "Blur", "Text", "1·2·3", "Zoom"]
    var x = rect.minX + 24
    for (i, label) in pills.enumerated() {
        let pillW: CGFloat = 86
        let pillRect = CGRect(x: x, y: rect.minY + 17, width: pillW, height: 52)
        if i == 2 {
            fillRounded(ctx, pillRect, radius: 13, fill: c(0.18, 0.49, 0.97, 0.95))
        }
        drawText(label, in: ctx, rect: CGRect(x: pillRect.minX, y: pillRect.minY + 12, width: pillW, height: 28), fontSize: 20, weight: i == 2 ? .bold : .medium, color: i == 2 ? .white : NSColor.white.withAlphaComponent(0.84), alignment: .center)
        x += pillW + 6
    }

    let pinRect = CGRect(x: rect.maxX - 246, y: rect.minY + 15, width: 104, height: 56)
    fillRounded(ctx, pinRect, radius: 14, fill: c(0.96, 0.62, 0.05, 0.95))
    drawText("Pin", in: ctx, rect: CGRect(x: pinRect.minX, y: pinRect.minY + 14, width: 104, height: 28), fontSize: 22, weight: .bold, color: NSColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1), alignment: .center)

    let copyRect = CGRect(x: rect.maxX - 130, y: rect.minY + 15, width: 106, height: 56)
    fillRounded(ctx, copyRect, radius: 14, fill: c(0.18, 0.49, 0.97, 1.0))
    drawText("Copy", in: ctx, rect: CGRect(x: copyRect.minX, y: copyRect.minY + 14, width: 106, height: 28), fontSize: 22, weight: .bold, color: .white, alignment: .center)
}

func renderSlide1(_ copy: LocalizedSlideCopy) -> CGImage {
    let ctx = makeOpaqueContext()
    drawDarkBackdrop(ctx, accentX: 1960, accentY: 1120, accentColor: c(0.18, 0.49, 0.97, 0.28))

    drawText(copy.slide1Title, in: ctx, rect: CGRect(x: 150, y: 1110, width: 980, height: 390), fontSize: 108, weight: .bold, color: .white, lineSpacing: 14)
    drawText(copy.slide1Sub, in: ctx, rect: CGRect(x: 150, y: 840, width: 880, height: 220), fontSize: 38, weight: .regular, color: NSColor.white.withAlphaComponent(0.76), lineSpacing: 12)

    let badges = ["Display P3", "120Hz HUD", "1px Nudge", "0ms Focus Loss"]
    var bx: CGFloat = 150
    for b in badges {
        let bw: CGFloat = 200
        fillRounded(ctx, CGRect(x: bx, y: 690, width: bw, height: 58), radius: 14, fill: c(1, 1, 1, 0.07), stroke: c(1, 1, 1, 0.16), lineWidth: 1.5)
        drawText(b, in: ctx, rect: CGRect(x: bx, y: 704, width: bw, height: 30), fontSize: 22, weight: .semibold, color: NSColor.white.withAlphaComponent(0.88), alignment: .center, monospaced: true)
        bx += bw + 18
    }

    let winRect = CGRect(x: 1180, y: 420, width: 1520, height: 1140)
    drawMacWindowChrome(ctx, rect: winRect, title: "SuperCaptureCore — CapturePipeline.swift", dark: true)
    drawCodeMockLines(ctx, inside: CGRect(x: winRect.minX + 46, y: winRect.minY + 190, width: winRect.width - 92, height: winRect.height - 375))

    let selRect = CGRect(x: 1260, y: 740, width: 1160, height: 620)
    fillRounded(ctx, selRect, radius: 10, fill: c(0.18, 0.49, 0.97, 0.09), stroke: c(0.24, 0.56, 1.0, 1.0), lineWidth: 4)

    fillRounded(ctx, CGRect(x: selRect.minX, y: selRect.maxY + 20, width: 320, height: 50), radius: 12, fill: c(0.08, 0.10, 0.14, 0.96), stroke: c(0.24, 0.56, 1.0, 0.8), lineWidth: 1.5)
    drawText("2320 × 1180 px · 2x", in: ctx, rect: CGRect(x: selRect.minX + 16, y: selRect.maxY + 32, width: 288, height: 28), fontSize: 22, weight: .semibold, color: .white, alignment: .center, monospaced: true)

    let loupeRect = CGRect(x: selRect.maxX - 90, y: selRect.minY - 190, width: 320, height: 340)
    fillRounded(ctx, loupeRect, radius: 22, fill: c(0.08, 0.10, 0.14, 0.98), stroke: c(1, 1, 1, 0.25), lineWidth: 2, shadowBlur: 42, shadowY: -16, shadowAlpha: 0.65)
    let gridRect = CGRect(x: loupeRect.minX + 16, y: loupeRect.minY + 106, width: 288, height: 218)
    fillRounded(ctx, gridRect, radius: 14, fill: c(0.12, 0.17, 0.26, 1.0))
    ctx.saveGState()
    ctx.clip(to: gridRect)
    for row in 0..<8 {
        for col in 0..<10 {
            let cell = CGRect(x: gridRect.minX + CGFloat(col) * 28.8, y: gridRect.minY + CGFloat(row) * 27.25, width: 28.8, height: 27.25)
            let isAccent = (row == 3 || row == 4) && col >= 3 && col <= 7
            ctx.setFillColor(isAccent ? c(0.18, 0.49, 0.97, 0.9) : ((row + col) % 2 == 0 ? c(0.11, 0.14, 0.20) : c(0.13, 0.16, 0.23)))
            ctx.fill(cell)
        }
    }
    ctx.setStrokeColor(c(0.98, 0.65, 0.08, 0.95))
    ctx.setLineWidth(3)
    ctx.move(to: CGPoint(x: gridRect.midX, y: gridRect.minY)); ctx.addLine(to: CGPoint(x: gridRect.midX, y: gridRect.maxY))
    ctx.move(to: CGPoint(x: gridRect.minX, y: gridRect.midY)); ctx.addLine(to: CGPoint(x: gridRect.maxX, y: gridRect.midY))
    ctx.strokePath()
    ctx.restoreGState()
    fillRounded(ctx, CGRect(x: loupeRect.minX + 20, y: loupeRect.minY + 54, width: 28, height: 28), radius: 7, fill: c(0.18, 0.49, 0.97))
    drawText("#2E7CF6  P3", in: ctx, rect: CGRect(x: loupeRect.minX + 60, y: loupeRect.minY + 54, width: 240, height: 30), fontSize: 23, weight: .bold, color: .white, monospaced: true)
    drawText("(2420, 820) · 8×", in: ctx, rect: CGRect(x: loupeRect.minX + 20, y: loupeRect.minY + 18, width: 280, height: 26), fontSize: 20, weight: .medium, color: NSColor(red: 0.98, green: 0.67, blue: 0.12, alpha: 1), monospaced: true)

    drawHUDCapsule(ctx, centerX: 1860, y: 210)
    return ctx.makeImage()!
}

func renderSlide2(_ copy: LocalizedSlideCopy) -> CGImage {
    let ctx = makeOpaqueContext()
    drawLightBackdrop(ctx)

    drawText(copy.slide2Title, in: ctx, rect: CGRect(x: 160, y: 1320, width: 2560, height: 320), fontSize: 102, weight: .bold, color: NSColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1), alignment: .center, lineSpacing: 12)
    drawText(copy.slide2Sub, in: ctx, rect: CGRect(x: 420, y: 1185, width: 2040, height: 120), fontSize: 36, weight: .regular, color: NSColor(red: 0.25, green: 0.29, blue: 0.36, alpha: 1), alignment: .center, lineSpacing: 10)

    let workspace = CGRect(x: 240, y: 140, width: 2400, height: 980)
    drawMacWindowChrome(ctx, rect: workspace, title: "Design System Spec — Full-Screen Space 2", dark: false)

    let pin1 = CGRect(x: 360, y: 310, width: 820, height: 640)
    fillRounded(ctx, pin1, radius: 22, fill: c(0.10, 0.12, 0.16, 0.94), stroke: c(0.18, 0.49, 0.97, 0.95), lineWidth: 3.5, shadowBlur: 55, shadowY: -22, shadowAlpha: 0.32)
    drawText("Pinned Reference · 125% · Opacity 92%", in: ctx, rect: CGRect(x: pin1.minX + 34, y: pin1.maxY - 66, width: 740, height: 34), fontSize: 22, weight: .semibold, color: NSColor(red: 0.45, green: 0.72, blue: 1.0, alpha: 1), monospaced: true)
    fillRounded(ctx, CGRect(x: pin1.minX + 34, y: pin1.minY + 120, width: 752, height: 420), radius: 16, fill: c(0.14, 0.18, 0.25))
    drawText("Header Spacing  24pt\nCard Radius     14pt\nBorder Alpha    14%\nFocus Accent    #2E7CF6", in: ctx, rect: CGRect(x: pin1.minX + 74, y: pin1.minY + 185, width: 670, height: 290), fontSize: 32, weight: .medium, color: .white, lineSpacing: 22, monospaced: true)
    drawText("All Spaces · Topmost · Non-Activating", in: ctx, rect: CGRect(x: pin1.minX + 34, y: pin1.minY + 42, width: 740, height: 32), fontSize: 21, weight: .medium, color: NSColor.white.withAlphaComponent(0.65), monospaced: true)

    let pin2 = CGRect(x: 1260, y: 520, width: 640, height: 460)
    fillRounded(ctx, pin2, radius: 22, fill: c(0.10, 0.12, 0.16, 0.98), stroke: c(1, 1, 1, 0.18), lineWidth: 2, shadowBlur: 50, shadowY: -20, shadowAlpha: 0.28)
    fillRounded(ctx, CGRect(x: pin2.minX + 26, y: pin2.maxY - 230, width: 588, height: 204), radius: 16, fill: c(0.18, 0.49, 0.97))
    drawText("Studio Cobalt", in: ctx, rect: CGRect(x: pin2.minX + 34, y: pin2.minY + 150, width: 560, height: 42), fontSize: 34, weight: .bold, color: .white)
    drawText("Display P3  #2E7CF6\nsRGB        #387DF2\nHSL         217°, 92%, 57%", in: ctx, rect: CGRect(x: pin2.minX + 34, y: pin2.minY + 34, width: 560, height: 112), fontSize: 22, weight: .medium, color: NSColor.white.withAlphaComponent(0.78), lineSpacing: 10, monospaced: true)

    let pin3 = CGRect(x: 1960, y: 290, width: 580, height: 610)
    fillRounded(ctx, pin3, radius: 22, fill: c(1, 1, 1, 0.97), stroke: c(0, 0, 0, 0.12), lineWidth: 2, shadowBlur: 48, shadowY: -18, shadowAlpha: 0.18)
    drawText("Image Groups", in: ctx, rect: CGRect(x: pin3.minX + 36, y: pin3.maxY - 82, width: 500, height: 44), fontSize: 34, weight: .bold, color: NSColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1))
    let groups: [(String, String, CGColor, Bool)] = [
        ("UI Audit", "4 pins", c(0.18, 0.49, 0.97), true),
        ("Color Tokens", "3 pins", c(0.96, 0.62, 0.05), true),
        ("Release QA", "2 pins", c(0.06, 0.72, 0.51), false)
    ]
    var gy = pin3.maxY - 190
    for g in groups {
        fillRounded(ctx, CGRect(x: pin3.minX + 32, y: gy, width: 516, height: 86), radius: 16, fill: c(0.95, 0.96, 0.98), stroke: c(0, 0, 0, 0.07), lineWidth: 1.5)
        ctx.setFillColor(g.2)
        ctx.fillEllipse(in: CGRect(x: pin3.minX + 58, y: gy + 31, width: 24, height: 24))
        drawText(g.0, in: ctx, rect: CGRect(x: pin3.minX + 100, y: gy + 26, width: 250, height: 34), fontSize: 27, weight: .semibold, color: NSColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 1))
        drawText(g.1, in: ctx, rect: CGRect(x: pin3.minX + 360, y: gy + 28, width: 160, height: 30), fontSize: 22, weight: .medium, color: NSColor(red: 0.40, green: 0.45, blue: 0.54, alpha: 1), alignment: .right, monospaced: true)
        gy -= 104
    }
    fillRounded(ctx, CGRect(x: pin3.minX + 32, y: pin3.minY + 42, width: 516, height: 78), radius: 16, fill: c(0.96, 0.62, 0.05, 0.16), stroke: c(0.96, 0.62, 0.05, 0.75), lineWidth: 2)
    drawText("Solo Mode Active · 1 of 9 visible", in: ctx, rect: CGRect(x: pin3.minX + 48, y: pin3.minY + 64, width: 484, height: 34), fontSize: 24, weight: .bold, color: NSColor(red: 0.72, green: 0.42, blue: 0.02, alpha: 1), alignment: .center)

    return ctx.makeImage()!
}

func renderSlide3(_ copy: LocalizedSlideCopy) -> CGImage {
    let ctx = makeOpaqueContext()
    drawDarkBackdrop(ctx, accentX: 980, accentY: 700, accentColor: c(0.96, 0.62, 0.05, 0.22))

    drawText(copy.slide3Title, in: ctx, rect: CGRect(x: 150, y: 1320, width: 1120, height: 320), fontSize: 102, weight: .bold, color: .white, lineSpacing: 12)
    drawText(copy.slide3Sub, in: ctx, rect: CGRect(x: 1320, y: 1360, width: 1410, height: 220), fontSize: 36, weight: .regular, color: NSColor.white.withAlphaComponent(0.76), lineSpacing: 12)

    let canvas = CGRect(x: 180, y: 240, width: 2520, height: 1010)
    fillRounded(ctx, canvas, radius: 28, fill: c(0.11, 0.13, 0.17), stroke: c(1, 1, 1, 0.16), lineWidth: 2, shadowBlur: 65, shadowY: -24, shadowAlpha: 0.58)

    let inner = CGRect(x: canvas.minX + 120, y: canvas.minY + 210, width: 2280, height: 670)
    fillRounded(ctx, inner, radius: 22, fill: c(0.97, 0.97, 0.96), stroke: c(0, 0, 0, 0.10), lineWidth: 2)
    drawText("Production Deployment Console", in: ctx, rect: CGRect(x: inner.minX + 64, y: inner.maxY - 108, width: 920, height: 52), fontSize: 40, weight: .bold, color: NSColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1))
    drawText("Endpoint:    https://kaylaoneal.github.io/SuperCapture/", in: ctx, rect: CGRect(x: inner.minX + 64, y: inner.minY + 430, width: 1560, height: 48), fontSize: 32, weight: .medium, color: NSColor(red: 0.22, green: 0.26, blue: 0.34, alpha: 1), monospaced: true)
    drawText("Signing Key: demo_key_9482_REDACTED_TOKEN_8831", in: ctx, rect: CGRect(x: inner.minX + 64, y: inner.minY + 324, width: 1560, height: 48), fontSize: 32, weight: .medium, color: NSColor(red: 0.22, green: 0.26, blue: 0.34, alpha: 1), monospaced: true)
    drawText("Region:      us-west-2   Latency: 14.2 ms   Status: Healthy", in: ctx, rect: CGRect(x: inner.minX + 64, y: inner.minY + 218, width: 1560, height: 48), fontSize: 32, weight: .medium, color: NSColor(red: 0.22, green: 0.26, blue: 0.34, alpha: 1), monospaced: true)

    let mosaicRect = CGRect(x: inner.minX + 314, y: inner.minY + 324, width: 720, height: 50)
    let tile: CGFloat = 18
    ctx.saveGState()
    ctx.clip(to: mosaicRect)
    for row in 0..<3 {
        for col in 0..<40 {
            let shade = CGFloat(((row * 17 + col * 31) % 7)) * 0.06 + 0.24
            ctx.setFillColor(c(shade, shade + 0.03, shade + 0.08))
            ctx.fill(CGRect(x: mosaicRect.minX + CGFloat(col) * tile, y: mosaicRect.minY + CGFloat(row) * tile, width: tile, height: tile))
        }
    }
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(c(0.94, 0.27, 0.27))
    ctx.setLineWidth(5)
    ctx.setLineDash(phase: 0, lengths: [16, 10])
    let annoRect = mosaicRect.insetBy(dx: -12, dy: -12)
    ctx.addPath(CGPath(roundedRect: annoRect, cornerWidth: 14, cornerHeight: 14, transform: nil))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(c(0.18, 0.49, 0.97))
    ctx.setFillColor(c(0.18, 0.49, 0.97))
    ctx.setLineWidth(7)
    ctx.setLineCap(.round)
    let a1 = CGPoint(x: annoRect.maxX + 24, y: annoRect.midY)
    let a2 = CGPoint(x: inner.minX + 1458, y: inner.minY + 468)
    ctx.move(to: a1); ctx.addLine(to: a2); ctx.strokePath()
    let angle = atan2(a2.y - a1.y, a2.x - a1.x)
    func drawHead(at tip: CGPoint, dir: CGFloat) {
        let len: CGFloat = 24
        let spread: CGFloat = 0.46
        let p = CGMutablePath()
        p.move(to: tip)
        p.addLine(to: CGPoint(x: tip.x - len * cos(dir - spread), y: tip.y - len * sin(dir - spread)))
        p.addLine(to: CGPoint(x: tip.x - len * cos(dir + spread), y: tip.y - len * sin(dir + spread)))
        p.closeSubpath()
        ctx.addPath(p)
        ctx.fillPath()
    }
    drawHead(at: a2, dir: angle)
    drawHead(at: a1, dir: angle + .pi)
    ctx.restoreGState()

    let callout = CGRect(x: inner.minX + 1480, y: inner.minY + 432, width: 540, height: 74)
    fillRounded(ctx, callout, radius: 14, fill: c(0.18, 0.49, 0.97), stroke: c(1, 1, 1, 0.9), lineWidth: 3)
    drawText("Baked Mosaic Redaction", in: ctx, rect: CGRect(x: callout.minX + 20, y: callout.minY + 18, width: 500, height: 38), fontSize: 30, weight: .bold, color: .white, alignment: .center)

    let lensCenter = CGPoint(x: inner.minX + 1960, y: inner.minY + 210)
    let lensR: CGFloat = 134
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: c(0, 0, 0, 0.35))
    ctx.setFillColor(c(0.99, 0.99, 0.99))
    ctx.fillEllipse(in: CGRect(x: lensCenter.x - lensR, y: lensCenter.y - lensR, width: lensR * 2, height: lensR * 2))
    ctx.restoreGState()
    ctx.setStrokeColor(c(0.96, 0.62, 0.05))
    ctx.setLineWidth(6)
    ctx.strokeEllipse(in: CGRect(x: lensCenter.x - lensR, y: lensCenter.y - lensR, width: lensR * 2, height: lensR * 2))
    drawText("14.2 ms", in: ctx, rect: CGRect(x: lensCenter.x - 110, y: lensCenter.y - 26, width: 220, height: 52), fontSize: 44, weight: .bold, color: NSColor(red: 0.06, green: 0.62, blue: 0.42, alpha: 1), alignment: .center, monospaced: true)

    let steps: [(CGPoint, String, CGColor)] = [
        (CGPoint(x: annoRect.minX - 2, y: annoRect.maxY + 4), "1", c(0.94, 0.27, 0.27)),
        (CGPoint(x: callout.minX - 6, y: callout.maxY + 4), "2", c(0.18, 0.49, 0.97)),
        (CGPoint(x: lensCenter.x - lensR * 0.72, y: lensCenter.y + lensR * 0.72), "3", c(0.96, 0.62, 0.05))
    ]
    for st in steps {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: c(0, 0, 0, 0.35))
        ctx.setFillColor(st.2)
        ctx.fillEllipse(in: CGRect(x: st.0.x - 28, y: st.0.y - 28, width: 56, height: 56))
        ctx.restoreGState()
        ctx.setStrokeColor(c(1, 1, 1, 0.9))
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: CGRect(x: st.0.x - 28, y: st.0.y - 28, width: 56, height: 56))
        drawText(st.1, in: ctx, rect: CGRect(x: st.0.x - 28, y: st.0.y - 19, width: 56, height: 38), fontSize: 30, weight: .bold, color: .white, alignment: .center)
    }

    let bar = CGRect(x: canvas.minX + 120, y: canvas.minY + 56, width: 2280, height: 100)
    fillRounded(ctx, bar, radius: 22, fill: c(0.08, 0.10, 0.14, 0.96), stroke: c(1, 1, 1, 0.18), lineWidth: 1.5)
    drawText("History Replay  7 / 9", in: ctx, rect: CGRect(x: bar.minX + 34, y: bar.minY + 32, width: 320, height: 34), fontSize: 24, weight: .semibold, color: .white, monospaced: true)
    fillRounded(ctx, CGRect(x: bar.minX + 380, y: bar.minY + 44, width: 760, height: 12), radius: 6, fill: c(1, 1, 1, 0.15))
    fillRounded(ctx, CGRect(x: bar.minX + 380, y: bar.minY + 44, width: 590, height: 12), radius: 6, fill: c(0.18, 0.49, 0.97))
    ctx.setFillColor(c(1, 1, 1))
    ctx.fillEllipse(in: CGRect(x: bar.minX + 958, y: bar.minY + 34, width: 32, height: 32))

    let swatchCols = [
        c(0.94, 0.27, 0.27), c(0.18, 0.49, 0.97), c(0.96, 0.62, 0.05),
        c(0.06, 0.72, 0.51), c(0.98, 0.45, 0.09), c(0.95, 0.95, 0.94)
    ]
    var sx = bar.maxX - 380
    for (idx, sc) in swatchCols.enumerated() {
        ctx.setFillColor(sc)
        ctx.fillEllipse(in: CGRect(x: sx, y: bar.minY + 28, width: 44, height: 44))
        if idx == 1 {
            ctx.setStrokeColor(c(1, 1, 1))
            ctx.setLineWidth(4)
            ctx.strokeEllipse(in: CGRect(x: sx - 5, y: bar.minY + 23, width: 54, height: 54))
        }
        sx += 58
    }

    return ctx.makeImage()!
}

func renderSlide4(_ copy: LocalizedSlideCopy) -> CGImage {
    let ctx = makeOpaqueContext()
    drawDarkBackdrop(ctx, accentX: 720, accentY: 900, accentColor: c(0.06, 0.72, 0.51, 0.24))

    drawText(copy.slide4Title, in: ctx, rect: CGRect(x: 160, y: 1320, width: 2560, height: 320), fontSize: 102, weight: .bold, color: .white, alignment: .center, lineSpacing: 12)
    drawText(copy.slide4Sub, in: ctx, rect: CGRect(x: 380, y: 1185, width: 2120, height: 120), fontSize: 36, weight: .regular, color: NSColor.white.withAlphaComponent(0.75), alignment: .center, lineSpacing: 10)

    let leftCard = CGRect(x: 180, y: 180, width: 1220, height: 930)
    fillRounded(ctx, leftCard, radius: 28, fill: c(0.10, 0.12, 0.16), stroke: c(1, 1, 1, 0.16), lineWidth: 2, shadowBlur: 56, shadowY: -22, shadowAlpha: 0.55)
    drawText("Apple Vision · On-Device OCR & QR", in: ctx, rect: CGRect(x: leftCard.minX + 48, y: leftCard.maxY - 88, width: 900, height: 40), fontSize: 30, weight: .semibold, color: NSColor(red: 0.25, green: 0.88, blue: 0.68, alpha: 1), monospaced: true)

    let ocrBox = CGRect(x: leftCard.minX + 48, y: leftCard.minY + 370, width: 1124, height: 420)
    fillRounded(ctx, ocrBox, radius: 18, fill: c(0.97, 0.97, 0.96))
    let highlight1 = CGRect(x: ocrBox.minX + 36, y: ocrBox.maxY - 124, width: 880, height: 64)
    fillRounded(ctx, highlight1, radius: 10, fill: c(0.18, 0.49, 0.97, 0.18), stroke: c(0.18, 0.49, 0.97, 0.9), lineWidth: 2.5)
    drawText("Invoice #SC-2026-0841 · Total $9.99", in: ctx, rect: CGRect(x: highlight1.minX + 20, y: highlight1.minY + 12, width: 840, height: 40), fontSize: 34, weight: .bold, color: NSColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1))

    let highlight2 = CGRect(x: ocrBox.minX + 36, y: ocrBox.maxY - 220, width: 960, height: 64)
    fillRounded(ctx, highlight2, radius: 10, fill: c(0.06, 0.72, 0.51, 0.16), stroke: c(0.06, 0.72, 0.51, 0.9), lineWidth: 2.5)
    drawText("精准提取中英日混排文本，一键复制或贴图", in: ctx, rect: CGRect(x: highlight2.minX + 20, y: highlight2.minY + 12, width: 920, height: 40), fontSize: 32, weight: .semibold, color: NSColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1))

    let qrFilter = CIFilter(name: "CIQRCodeGenerator")!
    qrFilter.setValue("https://kaylaoneal.github.io/SuperCapture/".data(using: .utf8), forKey: "inputMessage")
    if let out = qrFilter.outputImage {
        let scaled = out.transformed(by: CGAffineTransform(scaleX: 11, y: 11))
        let ciCtx = CIContext()
        if let qrCG = ciCtx.createCGImage(scaled, from: scaled.extent) {
            let qrFrame = CGRect(x: leftCard.minX + 56, y: leftCard.minY + 56, width: 256, height: 256)
            fillRounded(ctx, qrFrame.insetBy(dx: -14, dy: -14), radius: 18, fill: c(1, 1, 1))
            ctx.interpolationQuality = .none
            ctx.draw(qrCG, in: qrFrame)
            ctx.interpolationQuality = .high
        }
    }
    fillRounded(ctx, CGRect(x: leftCard.minX + 356, y: leftCard.minY + 112, width: 810, height: 146), radius: 18, fill: c(0.06, 0.72, 0.51, 0.14), stroke: c(0.06, 0.72, 0.51, 0.7), lineWidth: 2)
    drawText("QR Decoded · Copied to Clipboard", in: ctx, rect: CGRect(x: leftCard.minX + 388, y: leftCard.minY + 196, width: 740, height: 34), fontSize: 25, weight: .bold, color: NSColor(red: 0.25, green: 0.92, blue: 0.70, alpha: 1))
    drawText("kaylaoneal.github.io/SuperCapture", in: ctx, rect: CGRect(x: leftCard.minX + 388, y: leftCard.minY + 140, width: 740, height: 40), fontSize: 30, weight: .medium, color: .white, monospaced: true)

    let rightCard = CGRect(x: 1480, y: 180, width: 1220, height: 930)
    fillRounded(ctx, rightCard, radius: 28, fill: c(0.10, 0.12, 0.16), stroke: c(1, 1, 1, 0.16), lineWidth: 2, shadowBlur: 56, shadowY: -22, shadowAlpha: 0.55)
    drawText("Lazy Pasteboard & File Promises", in: ctx, rect: CGRect(x: rightCard.minX + 48, y: rightCard.maxY - 88, width: 920, height: 40), fontSize: 30, weight: .semibold, color: NSColor(red: 0.45, green: 0.72, blue: 1.0, alpha: 1), monospaced: true)

    let targets: [(String, String, CGColor)] = [
        ("Copy Image (UTI public.png)", "Zero-latency paste into Figma, Notes, Slack", c(0.18, 0.49, 0.97)),
        ("Copy Image as File (File Promise)", "Drop straight into Finder or browser uploads", c(0.96, 0.62, 0.05)),
        ("Security-Scoped Auto Save", "Custom templates with ICC Display P3 preserved", c(0.06, 0.72, 0.51)),
        ("Native macOS Share & Send to App", "One click to Preview, AirDrop, Mail, WeChat", c(0.94, 0.27, 0.27))
    ]
    var ty = rightCard.maxY - 260
    for item in targets {
        fillRounded(ctx, CGRect(x: rightCard.minX + 48, y: ty, width: 1124, height: 152), radius: 20, fill: c(0.14, 0.17, 0.23), stroke: c(1, 1, 1, 0.10), lineWidth: 1.5)
        ctx.setFillColor(item.2)
        ctx.fillEllipse(in: CGRect(x: rightCard.minX + 86, y: ty + 62, width: 28, height: 28))
        drawText(item.0, in: ctx, rect: CGRect(x: rightCard.minX + 140, y: ty + 84, width: 980, height: 40), fontSize: 31, weight: .bold, color: .white)
        drawText(item.1, in: ctx, rect: CGRect(x: rightCard.minX + 140, y: ty + 34, width: 980, height: 34), fontSize: 25, weight: .regular, color: NSColor.white.withAlphaComponent(0.70))
        ty -= 182
    }

    return ctx.makeImage()!
}

func renderSlide5(_ copy: LocalizedSlideCopy, masterIcon: CGImage?) -> CGImage {
    let ctx = makeOpaqueContext()
    drawDarkBackdrop(ctx, accentX: 1440, accentY: 1260, accentColor: c(0.18, 0.49, 0.97, 0.30))

    if let masterIcon {
        ctx.draw(masterIcon, in: CGRect(x: 1310, y: 1440, width: 260, height: 260))
    }

    drawText(copy.slide5Title, in: ctx, rect: CGRect(x: 240, y: 1120, width: 2400, height: 290), fontSize: 98, weight: .bold, color: .white, alignment: .center, lineSpacing: 12)
    drawText(copy.slide5Sub, in: ctx, rect: CGRect(x: 420, y: 990, width: 2040, height: 110), fontSize: 36, weight: .regular, color: NSColor.white.withAlphaComponent(0.76), alignment: .center)

    let cardW: CGFloat = 760
    let cardH: CGFloat = 390
    let y: CGFloat = 490
    let xs: [CGFloat] = [240, 1060, 1880]

    let isZH = copy.locale == "zh-Hans"

    fillRounded(ctx, CGRect(x: xs[0], y: y, width: cardW, height: cardH), radius: 26, fill: c(0.11, 0.13, 0.18), stroke: c(1, 1, 1, 0.16), lineWidth: 2, shadowBlur: 44, shadowY: -18, shadowAlpha: 0.48)
    drawText(copy.trialBadge, in: ctx, rect: CGRect(x: xs[0] + 44, y: y + 224, width: cardW - 88, height: 90), fontSize: 56, weight: .bold, color: .white)
    drawText(isZH ? "下载首日即解锁全部 Pro 能力。\n无需注册账号，零打扰体验。" : "Full Pro access from day one.\nNo account required.", in: ctx, rect: CGRect(x: xs[0] + 44, y: y + 74, width: cardW - 88, height: 110), fontSize: 28, weight: .regular, color: NSColor.white.withAlphaComponent(0.74), lineSpacing: 12)

    fillRounded(ctx, CGRect(x: xs[1], y: y, width: cardW, height: cardH), radius: 26, fill: c(0.11, 0.13, 0.18), stroke: c(1, 1, 1, 0.16), lineWidth: 2, shadowBlur: 44, shadowY: -18, shadowAlpha: 0.48)
    drawText(copy.yearlyLabel, in: ctx, rect: CGRect(x: xs[1] + 44, y: y + 224, width: cardW - 88, height: 90), fontSize: 58, weight: .bold, color: .white, monospaced: true)
    drawText(isZH ? "StoreKit 2 自动续期订阅。\n随时可在系统设置中一键取消。" : "StoreKit 2 auto-renewable plan.\nCancel anytime in System Settings.", in: ctx, rect: CGRect(x: xs[1] + 44, y: y + 74, width: cardW - 88, height: 110), fontSize: 28, weight: .regular, color: NSColor.white.withAlphaComponent(0.74), lineSpacing: 12)

    fillRounded(ctx, CGRect(x: xs[2], y: y, width: cardW, height: cardH), radius: 26, fill: c(0.13, 0.24, 0.44), stroke: c(0.28, 0.60, 1.0, 0.95), lineWidth: 3.5, shadowBlur: 54, shadowY: -22, shadowAlpha: 0.55)
    drawText(copy.lifetimeLabel, in: ctx, rect: CGRect(x: xs[2] + 44, y: y + 224, width: cardW - 88, height: 90), fontSize: 58, weight: .bold, color: .white, monospaced: true)
    drawText(isZH ? "一次买断，支持家人共享。\n永久拥有全部 Pro 专业功能。" : "One-time purchase, Family Sharing.\nOwn every Pro feature forever.", in: ctx, rect: CGRect(x: xs[2] + 44, y: y + 74, width: cardW - 88, height: 110), fontSize: 28, weight: .regular, color: NSColor.white.withAlphaComponent(0.88), lineSpacing: 12)

    let strip = CGRect(x: 240, y: 180, width: 2400, height: 220)
    fillRounded(ctx, strip, radius: 24, fill: c(0.09, 0.11, 0.15), stroke: c(1, 1, 1, 0.14), lineWidth: 2)
    fillRounded(ctx, CGRect(x: strip.minX + 36, y: strip.minY + 42, width: 1140, height: 136), radius: 18, fill: c(0.18, 0.49, 0.97, 0.14), stroke: c(0.18, 0.49, 0.97, 0.5), lineWidth: 1.5)
    drawText(copy.masLabel, in: ctx, rect: CGRect(x: strip.minX + 68, y: strip.minY + 90, width: 1080, height: 42), fontSize: 30, weight: .bold, color: .white, alignment: .center)

    fillRounded(ctx, CGRect(x: strip.minX + 1224, y: strip.minY + 42, width: 1140, height: 136), radius: 18, fill: c(0.96, 0.62, 0.05, 0.14), stroke: c(0.96, 0.62, 0.05, 0.5), lineWidth: 1.5)
    drawText(copy.directLabel, in: ctx, rect: CGRect(x: strip.minX + 1256, y: strip.minY + 90, width: 1080, height: 42), fontSize: 30, weight: .bold, color: .white, alignment: .center)

    return ctx.makeImage()!
}

func saveOpaquePNG(_ image: CGImage, to url: URL) throws {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "StoreShot", code: 1)
    }
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconURL = root.appendingPathComponent("Resources/AppIcon-Master.png")
let masterIcon = NSImage(contentsOf: iconURL)?.cgImage(forProposedRect: nil, context: nil, hints: nil)

for copy in copies {
    let dir = root.appendingPathComponent("AppStore/Screenshots/\(copy.locale)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    let slides: [(String, CGImage)] = [
        ("01_hero_capture_pin.png", renderSlide1(copy)),
        ("02_floating_pins_groups.png", renderSlide2(copy)),
        ("03_retained_mode_annotations.png", renderSlide3(copy)),
        ("04_vision_ocr_qr_workflow.png", renderSlide4(copy)),
        ("05_pricing_privacy_dual.png", renderSlide5(copy, masterIcon: masterIcon))
    ]

    for (name, img) in slides {
        try saveOpaquePNG(img, to: dir.appendingPathComponent(name))
    }
    print("Generated 5 Mac App Store screenshots (2880x1800 opaque RGB) for locale \(copy.locale)")
}
