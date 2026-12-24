import AppKit
import SuperCaptureCore
import SwiftUI

public enum StudioTheme {
    public static let cobalt = Color(red: 0.18, green: 0.486, blue: 0.965)
    public static let amber = Color(red: 0.961, green: 0.620, blue: 0.043)
    public static let crimson = Color(red: 0.937, green: 0.267, blue: 0.267)
    public static let emerald = Color(red: 0.063, green: 0.725, blue: 0.506)

    public static let obsidianSurface = Color(red: 0.067, green: 0.078, blue: 0.102)
    public static let obsidianElevated = Color(red: 0.102, green: 0.118, blue: 0.153)
    public static let obsidianStroke = Color.white.opacity(0.14)

    public static let alabasterSurface = Color(red: 0.969, green: 0.969, blue: 0.961)
    public static let alabasterElevated = Color.white
    public static let alabasterStroke = Color.black.opacity(0.10)

    public static let hudCornerRadius: CGFloat = 14
    public static let controlCornerRadius: CGFloat = 8
    public static let pillPaddingH: CGFloat = 10
    public static let pillPaddingV: CGFloat = 6

    public static func nsColor(from managed: ManagedColor) -> NSColor {
        NSColor(cgColor: managed.cgColor) ?? NSColor(
            calibratedRed: managed.red,
            green: managed.green,
            blue: managed.blue,
            alpha: managed.alpha
        )
    }

    public static func color(from managed: ManagedColor) -> Color {
        Color(nsColor: nsColor(from: managed))
    }

    @MainActor
    public static func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

public struct VisualEffectGlass: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode
    public let cornerRadius: CGFloat

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        cornerRadius: CGFloat = StudioTheme.hudCornerRadius
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.cornerRadius = cornerRadius
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.layer?.cornerRadius = cornerRadius
    }
}
