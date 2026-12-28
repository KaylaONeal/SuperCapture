import AppKit
import SuperCaptureCore
import SwiftUI

public enum StudioTheme {
    // Brand semantic accents anchored to the SuperCapture optical App Icon
    public static let cobalt = Color(red: 0.180, green: 0.486, blue: 0.965)
    public static let amber = Color(red: 0.961, green: 0.620, blue: 0.043)
    public static let crimson = Color(red: 0.937, green: 0.267, blue: 0.267)
    public static let emerald = Color(red: 0.063, green: 0.725, blue: 0.506)

    // Optical darkroom surfaces (used for color-accurate capture/annotation stages)
    public static let obsidianSurface = Color(red: 0.067, green: 0.078, blue: 0.098)
    public static let obsidianElevated = Color(red: 0.110, green: 0.125, blue: 0.153)
    public static let obsidianStroke = Color.white.opacity(0.13)

    // Legacy light constants preserved for compatibility
    public static let alabasterSurface = Color(red: 0.969, green: 0.969, blue: 0.961)
    public static let alabasterElevated = Color.white
    public static let alabasterStroke = Color.black.opacity(0.10)

    // Native macOS semantic utility surfaces (Light/Dark + High Contrast adaptive)
    public static var windowCanvas: Color { Color(nsColor: .windowBackgroundColor) }
    public static var controlSurface: Color { Color(nsColor: .controlBackgroundColor) }
    public static var underPageCanvas: Color { Color(nsColor: .underPageBackgroundColor) }
    public static var hairline: Color { Color(nsColor: .separatorColor) }

    // Concentric corner radii (outer = inner + padding)
    public static let hudCornerRadius: CGFloat = 14
    public static let cardCornerRadius: CGFloat = 12
    public static let controlCornerRadius: CGFloat = 8
    public static let chipCornerRadius: CGFloat = 6
    public static let pillPaddingH: CGFloat = 10
    public static let pillPaddingV: CGFloat = 6

    public static func activeTint(_ accent: Color = cobalt, for state: ControlActiveState) -> Color {
        state == .inactive ? Color.secondary.opacity(0.55) : accent
    }

    public static func selectionFill(_ accent: Color = cobalt, for state: ControlActiveState) -> Color {
        state == .inactive ? Color.primary.opacity(0.06) : accent.opacity(0.12)
    }

    public static func selectionStroke(_ accent: Color = cobalt, for state: ControlActiveState) -> Color {
        state == .inactive ? Color.primary.opacity(0.16) : accent.opacity(0.75)
    }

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
    public static func appIconImage() -> NSImage {
        if let icon = NSApp?.applicationIconImage {
            return icon
        }
        return NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "SuperCapture") ?? NSImage()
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
    public let state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        cornerRadius: CGFloat = StudioTheme.hudCornerRadius,
        state: NSVisualEffectView.State = .active
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.cornerRadius = cornerRadius
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
        nsView.layer?.cornerRadius = cornerRadius
    }
}

/// Adaptive floating chrome container: uses Liquid Glass on macOS 26+ (Tahoe)
/// and crisp NSVisualEffectView HUD material on macOS 14–15.
/// Strictly reserved for floating navigation/HUD chrome — never behind scrollable content lists.
public struct StudioFloatingChromeModifier: ViewModifier {
    public let cornerRadius: CGFloat
    public let darkroomBacked: Bool
    public let interactive: Bool

    public init(cornerRadius: CGFloat = StudioTheme.hudCornerRadius, darkroomBacked: Bool = true, interactive: Bool = false) {
        self.cornerRadius = cornerRadius
        self.darkroomBacked = darkroomBacked
        self.interactive = interactive
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            content
                .background(
                    shape.fill(darkroomBacked ? StudioTheme.obsidianElevated.opacity(0.68) : Color.clear)
                )
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: .rect(cornerRadius: cornerRadius)
                )
                .overlay(
                    shape.strokeBorder(
                        darkroomBacked ? Color.white.opacity(0.18) : Color.primary.opacity(0.10),
                        lineWidth: 0.75
                    )
                )
        } else {
            content
                .background(
                    VisualEffectGlass(
                        material: darkroomBacked ? .hudWindow : .popover,
                        blendingMode: .withinWindow,
                        cornerRadius: cornerRadius
                    )
                    .overlay(darkroomBacked ? StudioTheme.obsidianElevated.opacity(0.72) : Color.clear)
                    .clipShape(shape)
                )
                .overlay(
                    shape.strokeBorder(
                        darkroomBacked ? StudioTheme.obsidianStroke : Color.primary.opacity(0.12),
                        lineWidth: 0.75
                    )
                )
        }
    }
}

public extension View {
    func studioFloatingChrome(
        cornerRadius: CGFloat = StudioTheme.hudCornerRadius,
        darkroomBacked: Bool = true,
        interactive: Bool = false
    ) -> some View {
        modifier(StudioFloatingChromeModifier(
            cornerRadius: cornerRadius,
            darkroomBacked: darkroomBacked,
            interactive: interactive
        ))
    }
}

/// Groups neighboring Liquid Glass surfaces on macOS 26+ with zero overhead on macOS 14–15.
public struct StudioGlassGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(spacing: CGFloat = 10, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

/// Sculpted macOS keyboard shortcut cap (Light/Dark + Darkroom adaptive).
public struct KeycapBadge: View {
    public let text: String
    public let onDarkSurface: Bool

    public init(_ text: String, onDarkSurface: Bool = false) {
        self.text = text
        self.onDarkSurface = onDarkSurface
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(onDarkSurface ? Color.white.opacity(0.86) : Color.primary.opacity(0.82))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(onDarkSurface ? Color.white.opacity(0.10) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(onDarkSurface ? Color.white.opacity(0.18) : Color(nsColor: .separatorColor), lineWidth: 0.75)
            )
            .shadow(color: onDarkSurface ? .clear : Color.black.opacity(0.06), radius: 0.5, y: 0.75)
    }
}

/// Compact semantic status pill (e.g., Granted, Action Needed, Display P3, Pro Active).
/// Adapts foreground ink in Light Mode to guarantee >= 4.5:1 WCAG contrast on soft tinted fills.
public struct StudioStatusPill: View {
    public let label: String
    public let icon: String?
    public let tint: Color

    @Environment(\.colorScheme) private var colorScheme

    public init(_ label: String, icon: String? = nil, tint: Color) {
        self.label = label
        self.icon = icon
        self.tint = tint
    }

    private var accessibleForeground: Color {
        guard colorScheme == .light else { return tint }
        if tint == StudioTheme.amber {
            return Color(red: 0.573, green: 0.251, blue: 0.055) // #92400E (>= 6.2:1 on soft amber)
        }
        if tint == StudioTheme.emerald {
            return Color(red: 0.016, green: 0.471, blue: 0.341) // #047857 (>= 5.0:1 on soft emerald)
        }
        if tint == StudioTheme.cobalt {
            return Color(red: 0.114, green: 0.306, blue: 0.847) // #1D4ED8 (>= 6.0:1 on soft cobalt)
        }
        if tint == StudioTheme.crimson {
            return Color(red: 0.725, green: 0.110, blue: 0.110) // #B91C1C (>= 5.8:1 on soft crimson)
        }
        return tint
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(accessibleForeground)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(tint.opacity(colorScheme == .light ? 0.15 : 0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(colorScheme == .light ? 0.30 : 0.26), lineWidth: 0.5))
    }
}

/// Crisp macOS toolbar/HUD icon button with tactile hover feedback.
public struct StudioDarkroomIconButton: View {
    public let symbol: String
    public let helpText: String
    public let isActive: Bool
    public let isDisabled: Bool
    public let activeTint: Color
    public let size: CGFloat
    public let action: () -> Void

    @State private var isHovered = false

    public init(
        symbol: String,
        help: String,
        isActive: Bool = false,
        isDisabled: Bool = false,
        activeTint: Color = StudioTheme.cobalt,
        size: CGFloat = 28,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.helpText = help
        self.isActive = isActive
        self.isDisabled = isDisabled
        self.activeTint = activeTint
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                .foregroundStyle(foregroundColor)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: StudioTheme.controlCornerRadius, style: .continuous)
                        .fill(backgroundColor)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.10)) {
                isHovered = hovering
            }
        }
        .help(helpText)
        .accessibilityLabel(helpText)
    }

    private var foregroundColor: Color {
        if isDisabled { return Color.white.opacity(0.42) }
        if isActive { return .white }
        return Color.white.opacity(isHovered ? 0.98 : 0.84)
    }

    private var backgroundColor: Color {
        if isDisabled { return .clear }
        if isActive { return activeTint }
        return isHovered ? Color.white.opacity(0.12) : .clear
    }
}
