import AppKit
import SuperCaptureCore
import SwiftUI
import UniformTypeIdentifiers

public struct ScrollWheelMonitorView: NSViewRepresentable {
    public let onScroll: (CGFloat) -> Void

    public init(onScroll: @escaping (CGFloat) -> Void) {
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
    public var onScroll: ((CGFloat) -> Void)?

    public override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        if abs(delta) > 0.01 {
            onScroll?(delta)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

public struct DraggableColorSwatchStrip: View {
    @Binding public var palette: ColorPalette
    public let activeTool: AnnotationToolKind
    public let onSelectColor: (ManagedColor) -> Void

    @State private var draggedSwatchID: UUID?

    public init(
        palette: Binding<ColorPalette>,
        activeTool: AnnotationToolKind,
        onSelectColor: @escaping (ManagedColor) -> Void
    ) {
        self._palette = palette
        self.activeTool = activeTool
        self.onSelectColor = onSelectColor
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(palette.swatches.enumerated()), id: \.element.id) { index, swatch in
                let isSelected = palette.color(for: activeTool).hexWithAlphaString == swatch.color.hexWithAlphaString
                ZStack {
                    Circle()
                        .fill(StudioTheme.color(from: swatch.color))
                        .frame(width: 18, height: 18)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isSelected ? Color.white : Color.white.opacity(0.28),
                                    lineWidth: isSelected ? 2 : 1
                                )
                        )
                        .overlay(
                            Circle()
                                .trim(from: 0, to: swatch.color.alpha)
                                .stroke(StudioTheme.cobalt, lineWidth: 1.5)
                                .rotationEffect(.degrees(-90))
                                .padding(-3)
                                .opacity(swatch.color.alpha < 0.99 ? 1 : 0)
                        )
                    ScrollWheelMonitorView { delta in
                        let step = delta > 0 ? 0.05 : -0.05
                        palette.adjustSwatchOpacity(id: swatch.id, delta: step)
                        if let updated = palette.swatches.first(where: { $0.id == swatch.id }) {
                            palette.setColor(updated.color, for: activeTool)
                            onSelectColor(updated.color)
                        }
                    }
                    .frame(width: 22, height: 22)
                }
                .help("\(swatch.name) \(swatch.color.hexString) (\(Int((swatch.color.alpha * 100).rounded()))%) — Scroll to adjust opacity, drag to reorder")
                .onTapGesture {
                    palette.setColor(swatch.color, for: activeTool)
                    onSelectColor(swatch.color)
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
        withAnimation(.easeOut(duration: 0.16)) {
            palette.reorderSwatch(from: sourceIndex, to: targetIndex > sourceIndex ? targetIndex + 1 : targetIndex)
        }
    }
}
