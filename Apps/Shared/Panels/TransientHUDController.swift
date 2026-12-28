import AppKit
import SwiftUI

private enum TransientHUDContent: Equatable {
    case progress(message: String)
    case notice(message: String, symbol: String, tint: Color)
}

@MainActor
public final class TransientHUDController {
    private var panel: NonActivatingOverlayPanel?
    private var dismissTask: Task<Void, Never>?

    public init() {}

    public func showProgress(_ message: String) {
        dismissTask?.cancel()
        dismissTask = nil
        present(.progress(message: message))
    }

    public func showNotice(
        _ message: String,
        symbol: String,
        tint: Color,
        durationSeconds: Double = 1.6
    ) {
        dismissTask?.cancel()
        present(.notice(message: message, symbol: symbol, tint: tint))
        let clampedDuration = max(0.2, durationSeconds)
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(clampedDuration))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    public func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        guard let panel else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        self.panel = nil
    }

    private func present(_ content: TransientHUDContent) {
        let hostingView = NSHostingView(rootView: TransientHUDView(content: content))
        let fittingSize = hostingView.fittingSize
        let width = max(120, ceil(fittingSize.width))
        let height = max(34, ceil(fittingSize.height))
        hostingView.frame = NSRect(origin: .zero, size: NSSize(width: width, height: height))

        let activePanel: NonActivatingOverlayPanel
        if let existing = panel {
            activePanel = existing
        } else {
            let created = NonActivatingOverlayPanel(
                contentRect: NSRect(origin: .zero, size: NSSize(width: width, height: height)),
                level: .statusBar,
                isOpaque: false,
                canBecomeKeyWindow: false
            )
            created.ignoresMouseEvents = true
            created.isMovableByWindowBackground = false
            created.acceptsMouseMovedEvents = false
            panel = created
            activePanel = created
        }

        let targetFrame: NSRect
        if let visibleFrame = activeScreen()?.visibleFrame {
            let originX = round(visibleFrame.midX - width / 2)
            let originY = round(visibleFrame.maxY - height - 24)
            targetFrame = NSRect(x: originX, y: originY, width: width, height: height)
        } else {
            targetFrame = NSRect(x: 0, y: 0, width: width, height: height)
        }

        activePanel.contentView = hostingView
        activePanel.setFrame(targetFrame, display: true)
        activePanel.orderFrontRegardless()
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        if let hovered = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) {
            return hovered
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}

private struct TransientHUDView: View {
    let content: TransientHUDContent

    var body: some View {
        HStack(spacing: 8) {
            switch content {
            case let .progress(message):
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text(message)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .lineLimit(1)
            case let .notice(message, symbol, tint):
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .fixedSize()
        .studioFloatingChrome(cornerRadius: 11, darkroomBacked: true)
        .environment(\.colorScheme, .dark)
    }
}
