import AppKit
import Combine
import SuperCaptureCore
import SwiftUI

public struct HotkeyRecorderControl: View {
    public let binding: KeyCombo?
    public let isRecording: Bool
    public let actionLabel: String
    public let onToggleRecording: () -> Void
    public let onCancelRecording: () -> Void
    public let onAssign: (KeyCombo) -> Void
    public let onClear: () -> Void
    public let onValidationError: (String) -> Void

    @Environment(\.controlActiveState) private var controlActiveState
    @StateObject private var keyMonitor = LocalKeyMonitorHolder()
    @State private var hostWindowBox = WeakNSWindowBox()
    @State private var isHovered = false
    @State private var isClearHovered = false

    private var hostWindow: NSWindow? { hostWindowBox.window }

    private static let escapeKeyCode: UInt32 = 53
    private static let deleteKeyCode: UInt32 = 51
    private static let forwardDeleteKeyCode: UInt32 = 117

    public init(
        binding: KeyCombo?,
        isRecording: Bool,
        actionLabel: String,
        onToggleRecording: @escaping () -> Void,
        onCancelRecording: @escaping () -> Void,
        onAssign: @escaping (KeyCombo) -> Void,
        onClear: @escaping () -> Void,
        onValidationError: @escaping (String) -> Void
    ) {
        self.binding = binding
        self.isRecording = isRecording
        self.actionLabel = actionLabel
        self.onToggleRecording = onToggleRecording
        self.onCancelRecording = onCancelRecording
        self.onAssign = onAssign
        self.onClear = onClear
        self.onValidationError = onValidationError
    }

    public var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggleRecording) {
                labelView
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .frame(minWidth: 108, alignment: .center)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(backgroundFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: isRecording ? 1.5 : 0.75)
                    )
                    .shadow(
                        color: isRecording
                            ? StudioTheme.activeTint(StudioTheme.cobalt, for: controlActiveState).opacity(0.20)
                            : Color.black.opacity(0.06),
                        radius: isRecording ? 2.5 : 0.5,
                        y: isRecording ? 0 : 0.75
                    )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
            .help(
                isRecording
                    ? "Press a shortcut, Delete to clear, or Esc to cancel"
                    : "Click to record shortcut for \(actionLabel)"
            )
            .accessibilityLabel(accessibilityTitle)

            if binding != nil {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(isClearHovered ? Color.secondary : Color.secondary.opacity(0.55))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.10)) {
                        isClearHovered = hovering
                    }
                }
                .help("Clear \(actionLabel) shortcut")
                .accessibilityLabel("Clear \(actionLabel) shortcut")
            } else {
                Color.clear
                    .frame(width: 16, height: 16)
                    .allowsHitTesting(false)
            }
        }
        .background(
            WindowAnchorRepresentable(box: hostWindowBox)
                .allowsHitTesting(false)
        )
        .onAppear {
            if isRecording {
                installKeyMonitor()
            }
        }
        .onChange(of: isRecording) { _, nowRecording in
            if nowRecording {
                installKeyMonitor()
            } else {
                keyMonitor.stop()
            }
        }
        .onDisappear {
            keyMonitor.stop()
            if isRecording {
                onCancelRecording()
            }
        }
    }

    @ViewBuilder
    private var labelView: some View {
        if isRecording {
            Text("Type shortcut…")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioTheme.activeTint(StudioTheme.cobalt, for: controlActiveState))
        } else if let binding {
            Text(Self.canonicalDisplayLabel(for: binding))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Color.primary.opacity(0.84))
        } else {
            Text("Record Shortcut")
                .font(.system(size: 11.5))
                .foregroundStyle(isHovered ? Color.secondary : Color.secondary.opacity(0.75))
        }
    }

    private var backgroundFill: Color {
        if isRecording {
            return StudioTheme.selectionFill(StudioTheme.cobalt, for: controlActiveState)
        }
        if binding != nil {
            return Color(nsColor: .controlBackgroundColor)
        }
        return Color(nsColor: .controlBackgroundColor).opacity(isHovered ? 0.90 : 0.55)
    }

    private var borderColor: Color {
        if isRecording {
            return StudioTheme.selectionStroke(StudioTheme.cobalt, for: controlActiveState)
        }
        if isHovered {
            return Color.primary.opacity(0.24)
        }
        return Color(nsColor: .separatorColor)
    }

    private var accessibilityTitle: String {
        if isRecording {
            return "Recording shortcut for \(actionLabel)"
        }
        if let binding {
            return "\(actionLabel) shortcut \(binding.displayLabel)"
        }
        return "Record shortcut for \(actionLabel)"
    }

    private func installKeyMonitor() {
        let targetWindow = hostWindow ?? NSApp.keyWindow
        targetWindow?.makeFirstResponder(nil)
        keyMonitor.start(
            window: targetWindow,
            onCancel: {
                onCancelRecording()
            }
        ) { event in
            handleKeyDown(event)
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard isRecording else { return event }
        if event.window?.firstResponder is NSTextView {
            keyMonitor.stop()
            onCancelRecording()
            return event
        }
        if event.isARepeat {
            return nil
        }

        let keyCode = UInt32(event.keyCode)
        let modifiers = Self.carbonModifiers(from: event.modifierFlags)

        if keyCode == Self.escapeKeyCode && modifiers.isEmpty {
            keyMonitor.stop()
            onCancelRecording()
            return nil
        }

        if (keyCode == Self.deleteKeyCode || keyCode == Self.forwardDeleteKeyCode) && modifiers.isEmpty {
            keyMonitor.stop()
            onClear()
            return nil
        }

        switch HotkeyCatalog.makeKeyCombo(keyCode: keyCode, carbonModifiers: modifiers.rawValue) {
        case let .success(combo):
            keyMonitor.stop()
            onAssign(combo)
        case let .failure(error):
            onValidationError(Self.validationMessage(for: error))
        }
        return nil
    }

    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> CarbonModifierFlags {
        var result: CarbonModifierFlags = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        return result
    }

    private static func canonicalDisplayLabel(for binding: KeyCombo) -> String {
        if case let .success(normalized) = HotkeyCatalog.makeKeyCombo(
            keyCode: binding.keyCode,
            carbonModifiers: binding.modifiers
        ) {
            return normalized.displayLabel
        }
        return binding.displayLabel
    }

    private static func validationMessage(for error: HotkeyValidationError) -> String {
        switch error {
        case .missingRequiredModifier:
            return "Use ⌘, ⌃, or ⌥"
        case .reservedSystemShortcut:
            return "Reserved by macOS"
        case .unsupportedKeyCode:
            return "Key not supported"
        }
    }
}

@MainActor
private final class WeakNSWindowBox {
    weak var window: NSWindow?
}

private final class WindowAnchorNSView: NSView {
    var onWindowChange: (@MainActor (NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }
}

private struct WindowAnchorRepresentable: NSViewRepresentable {
    let box: WeakNSWindowBox

    func makeNSView(context: Context) -> WindowAnchorNSView {
        let view = WindowAnchorNSView(frame: .zero)
        view.onWindowChange = { [box] window in
            box.window = window
        }
        return view
    }

    func updateNSView(_ nsView: WindowAnchorNSView, context: Context) {
        nsView.onWindowChange = { [box] window in
            box.window = window
        }
        box.window = nsView.window
    }
}

@MainActor
private final class LocalKeyMonitorHolder: ObservableObject {
    private nonisolated(unsafe) var monitor: Any?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    private weak var targetWindow: NSWindow?
    private var onCancel: (() -> Void)?

    deinit {
        let capturedMonitor = monitor
        let capturedObservers = observers
        if capturedMonitor != nil || !capturedObservers.isEmpty {
            nonisolated(unsafe) let monitorToRemove = capturedMonitor
            nonisolated(unsafe) let observersToRemove = capturedObservers
            if Thread.isMainThread {
                if let monitorToRemove {
                    NSEvent.removeMonitor(monitorToRemove)
                }
                for observer in observersToRemove {
                    NotificationCenter.default.removeObserver(observer)
                }
            } else {
                DispatchQueue.main.async {
                    if let monitorToRemove {
                        NSEvent.removeMonitor(monitorToRemove)
                    }
                    for observer in observersToRemove {
                        NotificationCenter.default.removeObserver(observer)
                    }
                }
            }
        }
    }

    func start(
        window: NSWindow?,
        onCancel: @escaping () -> Void,
        handler: @escaping @MainActor (NSEvent) -> NSEvent?
    ) {
        stop()
        targetWindow = window
        guard let window else { return }
        self.onCancel = onCancel

        let center = NotificationCenter.default
        let resignObserver = center.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelIfActive()
            }
        }

        let closeObserver = center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelIfActive()
            }
        }

        let textObserver = center.addObserver(
            forName: NSText.didBeginEditingNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            nonisolated(unsafe) let sender = notification.object
            MainActor.assumeIsolated {
                guard let self,
                      let targetWindow = self.targetWindow,
                      (sender as? NSView)?.window === targetWindow else {
                    return
                }
                self.cancelIfActive()
            }
        }

        observers = [resignObserver, closeObserver, textObserver]
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  let targetWindow = self.targetWindow,
                  event.window === targetWindow else {
                return event
            }
            return handler(event)
        }
    }

    func stop() {
        onCancel = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if !observers.isEmpty {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            observers.removeAll()
        }
        targetWindow = nil
    }

    private func cancelIfActive() {
        let cancel = onCancel
        stop()
        cancel?()
    }
}
