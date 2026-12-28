import AppKit
import SuperCaptureCore

@MainActor
public final class NonActivatingOverlayPanel: NSPanel {
    public var onScrollWheel: ((NSEvent) -> Bool)?
    public var onKeyDownEvent: ((NSEvent) -> Bool)?

    public init(
        contentRect: NSRect,
        level: NSWindow.Level = .floating,
        isOpaque: Bool = false,
        canBecomeKeyWindow: Bool = true
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        self.level = level
        self.isOpaque = isOpaque
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isFloatingPanel = true
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isMovableByWindowBackground = true
        self._allowsKey = canBecomeKeyWindow
    }

    private var _allowsKey: Bool = true

    public override var canBecomeKey: Bool { _allowsKey }
    public override var canBecomeMain: Bool { false }

    public func setTopmost(_ topmost: Bool) {
        level = topmost ? .floating : .normal
    }

    public override func scrollWheel(with event: NSEvent) {
        if let onScrollWheel, onScrollWheel(event) {
            return
        }
        super.scrollWheel(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if let onKeyDownEvent, onKeyDownEvent(event) {
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
public final class FullScreenCaptureOverlayWindow: NSPanel {
    public var onKeyDownEvent: ((NSEvent) -> Bool)?

    public init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.setFrame(screen.frame, display: true)
        self.appearance = NSAppearance(named: .darkAqua)
        self.level = .screenSaver
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func keyDown(with event: NSEvent) {
        if let onKeyDownEvent, onKeyDownEvent(event) {
            return
        }
        super.keyDown(with: event)
    }
}
