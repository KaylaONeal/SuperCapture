import AppKit
import SuperCaptureCore
import SwiftUI
import UniformTypeIdentifiers

public struct ScrollWheelMonitorView: NSViewRepresentable {
    public let onScroll: (CGFloat, Bool) -> Void

    public init(onScroll: @escaping (CGFloat, Bool) -> Void) {
        self.onScroll = onScroll
    }

    public func makeNSView(context: Context) -> ScrollCaptureNSView {
        let view = ScrollCaptureNSView()
        view.onScroll = onScroll
        return view
    }

    public func updateNSView(_ nsView: ScrollCaptureNSView, context: Context) {
        nsView.onScroll = onScroll
    }
}

public final class ScrollCaptureNSView: NSView {
    public var onScroll: ((CGFloat, Bool) -> Void)?

    public override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        if abs(delta) > 0.01 {
            onScroll?(delta, event.hasPreciseScrollingDeltas)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

public struct DraggableColorSwatchStrip: View {
    @Binding public var palette: ColorPalette
    public let activeTool: AnnotationToolKind
    public let onDarkSurface: Bool
    public let onSelectColor: (ManagedColor) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var draggedSwatchID: UUID?
    @State private var hoveredSwatchID: UUID?

    public init(
        palette: Binding<ColorPalette>,
        activeTool: AnnotationToolKind,
        onDarkSurface: Bool = false,
        onSelectColor: @escaping (ManagedColor) -> Void
    ) {
        self._palette = palette
        self.activeTool = activeTool
        self.onDarkSurface = onDarkSurface
        self.onSelectColor = onSelectColor
    }

    private var effectiveDark: Bool {
        onDarkSurface || colorScheme == .dark
    }

    public var body: some View {
        let dotSize: CGFloat = onDarkSurface ? 16 : 18
        let hitSize: CGFloat = onDarkSurface ? 21 : 24
        let stripSpacing: CGFloat = onDarkSurface ? 5 : 7

        HStack(spacing: stripSpacing) {
            ForEach(Array(palette.swatches.enumerated()), id: \.element.id) { index, swatch in
                let isSelected = palette.color(for: activeTool).hexWithAlphaString == swatch.color.hexWithAlphaString
                let isHovered = hoveredSwatchID == swatch.id
                let luminance = 0.2126 * swatch.color.red + 0.7152 * swatch.color.green + 0.0722 * swatch.color.blue
                let isLowLuminanceOnDark = effectiveDark && luminance < 0.18
                let ringColor: Color = effectiveDark ? Color.white : Color.primary
                let subtleStroke: Color = isLowLuminanceOnDark
                    ? Color.white.opacity(0.52)
                    : (effectiveDark ? Color.white.opacity(0.28) : Color.black.opacity(0.22))

                ZStack {
                    if isSelected {
                        Circle()
                            .strokeBorder(ringColor, lineWidth: 1.75)
                            .frame(width: hitSize, height: hitSize)
                    } else if isHovered {
                        Circle()
                            .strokeBorder(ringColor.opacity(0.45), lineWidth: 1.25)
                            .frame(width: hitSize - 1, height: hitSize - 1)
                    }

                    Circle()
                        .fill(StudioTheme.color(from: swatch.color))
                        .frame(width: dotSize, height: dotSize)
                        .overlay(
                            Circle()
                                .strokeBorder(subtleStroke, lineWidth: isLowLuminanceOnDark ? 1.0 : 0.75)
                        )
                        .overlay(
                            Circle()
                                .trim(from: 0, to: swatch.color.alpha)
                                .stroke(StudioTheme.cobalt, lineWidth: 1.5)
                                .rotationEffect(.degrees(-90))
                                .padding(-3)
                                .opacity(swatch.color.alpha < 0.99 ? 1 : 0)
                        )

                    ScrollWheelMonitorView { delta, isPrecise in
                        let step: Double
                        if isPrecise {
                            step = min(max(Double(delta) * 0.006, -0.05), 0.05)
                        } else {
                            step = delta > 0 ? 0.05 : -0.05
                        }
                        palette.adjustSwatchOpacity(id: swatch.id, delta: step)
                        if let updated = palette.swatches.first(where: { $0.id == swatch.id }) {
                            palette.setColor(updated.color, for: activeTool)
                            onSelectColor(updated.color)
                        }
                    }
                    .frame(width: hitSize, height: hitSize)
                }
                .frame(width: hitSize, height: hitSize)
                .contentShape(Circle())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.10)) {
                        hoveredSwatchID = hovering ? swatch.id : (hoveredSwatchID == swatch.id ? nil : hoveredSwatchID)
                    }
                }
                .help("\(swatch.name) \(swatch.color.hexString) (\(Int((swatch.color.alpha * 100).rounded()))%) — Scroll to adjust opacity, drag to reorder")
                .onTapGesture {
                    let chosenColor: ManagedColor
                    if activeTool == .marker && swatch.color.alpha >= 0.99 {
                        let preservedAlpha = min(max(palette.color(for: .marker).alpha, 0.25), 0.55)
                        chosenColor = swatch.color.withAlpha(preservedAlpha)
                    } else {
                        chosenColor = swatch.color
                    }
                    palette.setColor(chosenColor, for: activeTool)
                    onSelectColor(chosenColor)
                }
                .onDrag {
                    draggedSwatchID = swatch.id
                    return NSItemProvider(object: swatch.id.uuidString as NSString)
                }
                .onDrop(of: [UTType.text], delegate: SwatchReorderDelegate(
                    targetIndex: index,
                    draggedID: $draggedSwatchID,
                    palette: $palette
                ))
            }
        }
    }
}

private struct SwatchReorderDelegate: DropDelegate {
    let targetIndex: Int
    @Binding var draggedID: UUID?
    @Binding var palette: ColorPalette

    func performDrop(info: DropInfo) -> Bool {
        draggedID = nil
        return true
    }

    func dropEntered(info: DropInfo) {
        guard let draggedID,
              let sourceIndex = palette.swatches.firstIndex(where: { $0.id == draggedID }),
              sourceIndex != targetIndex else {
            return
        }
        withAnimation(.easeOut(duration: 0.14)) {
            palette.reorderSwatch(from: sourceIndex, to: targetIndex > sourceIndex ? targetIndex + 1 : targetIndex)
        }
    }
}
