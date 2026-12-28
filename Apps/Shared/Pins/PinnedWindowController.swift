import AppKit
import ImageIO
import Observation
import SuperCaptureCore
import SwiftUI
import UniformTypeIdentifiers

public struct PinWindowCallbacks: Sendable {
    public let onAction: @MainActor (PinWorkspaceAction) -> Void
    public let onReEdit: @MainActor (PinItem) -> Void
    public let onCopyImage: @MainActor (PinItem) -> Void
    public let onCopyAsFile: @MainActor (PinItem) -> Void
    public let onSave: @MainActor (PinItem) -> Void
    public let onShare: @MainActor (PinItem, NSView) -> Void
    public let onSendToApp: @MainActor (PinItem, String) -> Void
    public let onOCR: @MainActor (PinItem) -> Void
    public let onQR: @MainActor (PinItem) -> Void
    public let onRefreshWindowPin: @MainActor (PinItem) -> Void
    public let onDropWebOrImagePayload: @MainActor (String?, String?, Data?) -> Void

    public init(
        onAction: @escaping @MainActor (PinWorkspaceAction) -> Void,
        onReEdit: @escaping @MainActor (PinItem) -> Void,
        onCopyImage: @escaping @MainActor (PinItem) -> Void,
        onCopyAsFile: @escaping @MainActor (PinItem) -> Void,
        onSave: @escaping @MainActor (PinItem) -> Void,
        onShare: @escaping @MainActor (PinItem, NSView) -> Void,
        onSendToApp: @escaping @MainActor (PinItem, String) -> Void,
        onOCR: @escaping @MainActor (PinItem) -> Void,
        onQR: @escaping @MainActor (PinItem) -> Void,
        onRefreshWindowPin: @escaping @MainActor (PinItem) -> Void,
        onDropWebOrImagePayload: @escaping @MainActor (String?, String?, Data?) -> Void
    ) {
        self.onAction = onAction
        self.onReEdit = onReEdit
        self.onCopyImage = onCopyImage
        self.onCopyAsFile = onCopyAsFile
        self.onSave = onSave
        self.onShare = onShare
        self.onSendToApp = onSendToApp
        self.onOCR = onOCR
        self.onQR = onQR
        self.onRefreshWindowPin = onRefreshWindowPin
        self.onDropWebOrImagePayload = onDropWebOrImagePayload
    }
}

@MainActor
public final class PinnedWindowController {
    private let renderer: CanvasRenderer
    private let sendToAppBundleIDs: [String]
    private let callbacks: PinWindowCallbacks
    private var latestState: PinWorkspaceState = PinWorkspaceState()
    private var entries: [UUID: PinWindowEntry] = [:]
    private var lastVisibleOrder: [UUID] = []
    private var activePopover: NSPopover?

    public init(
        renderer: CanvasRenderer,
        sendToAppBundleIDs: [String],
        callbacks: PinWindowCallbacks
    ) {
        self.renderer = renderer
        self.sendToAppBundleIDs = sendToAppBundleIDs
        self.callbacks = callbacks
    }

    public func sync(with state: PinWorkspaceState) {
        latestState = state
        let validIDs = Set(state.pins.map(\.id))

        for id in Array(entries.keys) where !validIDs.contains(id) {
            closeEntry(id: id)
        }

        for pin in state.pins {
            let entry = entries[pin.id] ?? makeEntry(for: pin)
            entries[pin.id] = entry
            updateEntry(entry, with: pin, in: state)
        }

        let visibleOrder = state.pins
            .filter { state.isEffectivelyVisible(pinID: $0.id) }
            .map(\.id)
        if visibleOrder != lastVisibleOrder {
            for id in visibleOrder {
                entries[id]?.panel.orderFrontRegardless()
            }
            lastVisibleOrder = visibleOrder
        }
    }

    public func closeAll() {
        activePopover?.close()
        activePopover = nil
        lastVisibleOrder = []
        for id in Array(entries.keys) {
            closeEntry(id: id)
        }
    }

    private func closeEntry(id: UUID) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        entry.panel.delegate = nil
        entry.panel.onScrollWheel = nil
        entry.panel.onKeyDownEvent = nil
        entry.panel.orderOut(nil)
        entry.panel.close()
    }

    private func makeEntry(for pin: PinItem) -> PinWindowEntry {
        let initialRect = panelFrame(for: pin)
        let panel = NonActivatingOverlayPanel(
            contentRect: initialRect,
            level: pin.isTopmost ? .floating : .normal,
            isOpaque: false,
            canBecomeKeyWindow: true
        )
        panel.minSize = NSSize(width: 44, height: 44)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let model = PinWindowViewModel(pin: pin)
        let rootView = PinWindowContentView(
            model: model,
            onDispatch: { [weak self] action in
                self?.callbacks.onAction(action)
            },
            onClose: { [weak self] id in
                self?.callbacks.onAction(.removePins([id]))
            }
        )

        let hostingView = PinHostingView(rootView: rootView)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = NSRect(origin: .zero, size: initialRect.size)
        hostingView.onDoubleClick = { [weak self] in
            self?.handleDoubleClick(pinID: pin.id)
        }
        hostingView.onCommandClick = { [weak self] in
            self?.callbacks.onAction(.togglePinSelection(pin.id))
        }
        hostingView.onContextMenu = { [weak self, weak hostingView] in
            guard let self, let hostingView else { return nil }
            return self.buildContextMenu(for: pin.id, anchorView: hostingView)
        }
        hostingView.onDragHighlightChanged = { [weak model] highlighted in
            model?.isDropTargeted = highlighted
        }
        hostingView.onDropPayload = { [weak self] html, text, data in
            self?.callbacks.onDropWebOrImagePayload(html, text, data)
        }

        panel.contentView = hostingView

        let delegate = PinWindowDelegate(
            onMoved: { [weak self] origin in
                self?.callbacks.onAction(.movePin(id: pin.id, origin: origin))
            },
            onResized: { [weak self] newFrame in
                self?.handleUserResize(pinID: pin.id, newFrame: newFrame)
            }
        )
        panel.delegate = delegate

        panel.onScrollWheel = { [weak self] event in
            self?.handleScrollWheel(pinID: pin.id, event: event) ?? false
        }
        panel.onKeyDownEvent = { [weak self] event in
            self?.handleKeyDown(pinID: pin.id, event: event) ?? false
        }

        return PinWindowEntry(
            id: pin.id,
            panel: panel,
            hostingView: hostingView,
            windowDelegate: delegate,
            model: model
        )
    }

    private func updateEntry(_ entry: PinWindowEntry, with pin: PinItem, in state: PinWorkspaceState) {
        let shouldRenderImage = entry.lastRenderedContent != pin.content || entry.lastAlphaBackground != pin.alphaBackground
        if shouldRenderImage {
            entry.lastRenderedContent = pin.content
            entry.lastAlphaBackground = pin.alphaBackground
            entry.model.renderedImage = renderImageIfNeeded(for: pin)
        }

        let group = state.group(id: pin.groupID)
        entry.model.pin = pin
        entry.model.groupName = group?.name ?? "Default"
        entry.model.groupAccentHex = group?.accentHex ?? "#2E7CF6"
        entry.model.isSelected = state.selectedPinIDs.contains(pin.id)
        entry.model.isSolo = state.activeSoloPinID == pin.id

        entry.panel.alphaValue = CGFloat(pin.opacity)
        entry.panel.setTopmost(pin.isTopmost)
        entry.panel.ignoresMouseEvents = pin.isClickThrough
        entry.panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let targetFrame = panelFrame(for: pin)
        if !framesApproximatelyEqual(entry.panel.frame, targetFrame) {
            entry.windowDelegate.isSyncingFrame = true
            entry.panel.setFrame(targetFrame, display: true)
            entry.windowDelegate.isSyncingFrame = false
        }

        let effectivelyVisible = state.isEffectivelyVisible(pinID: pin.id)
        if effectivelyVisible {
            if !entry.panel.isVisible {
                entry.panel.orderFrontRegardless()
            }
        } else if entry.panel.isVisible {
            entry.panel.orderOut(nil)
        }
    }

    private func panelFrame(for pin: PinItem) -> NSRect {
        let base = pin.effectiveDisplaySize
        let swapAxes = isQuarterTurnSwapped(pin)
        let rawWidth = swapAxes ? base.height : base.width
        let rawHeight = swapAxes ? base.width : base.height
        let width = max(44, rawWidth)
        let height = max(44, rawHeight)
        return NSRect(x: pin.frame.origin.x, y: pin.frame.origin.y, width: width, height: height)
    }

    private func isQuarterTurnSwapped(_ pin: PinItem) -> Bool {
        guard case .image = pin.content, case .none = pin.thumbnailMode else {
            return false
        }
        return pin.rotationQuarterTurns % 2 != 0
    }

    private func framesApproximatelyEqual(_ lhs: NSRect, _ rhs: NSRect) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) < 0.5
            && abs(lhs.origin.y - rhs.origin.y) < 0.5
            && abs(lhs.size.width - rhs.size.width) < 0.5
            && abs(lhs.size.height - rhs.size.height) < 0.5
    }

    private func renderImageIfNeeded(for pin: PinItem) -> NSImage? {
        guard case let .image(imageData, logicalSize, scaleFactor, colorGamut, nodes, basePresentation) = pin.content else {
            return nil
        }

        var presentation = basePresentation
        presentation.alphaBackground = pin.alphaBackground

        let baseCGImage = decodeCGImage(from: imageData)
        let document = AnnotationDocument(
            id: pin.id,
            logicalSize: logicalSize,
            scaleFactor: scaleFactor,
            colorGamut: colorGamut,
            sourceMetadata: CaptureSourceMetadata(captureKind: .region, windowID: pin.sourceWindowID),
            nodes: nodes,
            presentation: presentation
        )

        if let rendered = try? renderer.render(baseImage: baseCGImage, document: document, forExport: false) {
            let scale = max(1.0, scaleFactor.rawValue)
            let size = NSSize(width: Double(rendered.width) / scale, height: Double(rendered.height) / scale)
            return NSImage(cgImage: rendered, size: size)
        }

        return NSImage(data: imageData)
    }

    private func decodeCGImage(from data: Data) -> CGImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func handleDoubleClick(pinID: UUID) {
        guard let pin = latestState.pin(id: pinID) else { return }
        switch pin.thumbnailMode {
        case .none:
            callbacks.onAction(.setThumbnailMode(ids: [pinID], mode: .fixed(DisplaySize(width: 120, height: 120))))
        case .fixed, .free:
            callbacks.onAction(.setThumbnailMode(ids: [pinID], mode: .none))
        }
    }

    private func handleScrollWheel(pinID: UUID, event: NSEvent) -> Bool {
        guard let pin = latestState.pin(id: pinID) else { return false }
        let deltaY = Double(event.scrollingDeltaY)
        guard abs(deltaY) > 0.01 else { return false }

        if event.modifierFlags.contains(.option) {
            let step: Double
            if event.hasPreciseScrollingDeltas {
                step = min(max(deltaY * 0.005, -0.08), 0.08)
            } else {
                step = deltaY > 0 ? 0.05 : -0.05
            }
            let targets = targetPinIDs(for: pinID)
            callbacks.onAction(.adjustOpacity(ids: targets, delta: step))
            return true
        }

        if case .textCard = pin.content, !event.modifierFlags.contains(.command) {
            return false
        }

        let factor: Double
        if event.hasPreciseScrollingDeltas {
            factor = min(max(1.0 + deltaY * 0.004, 0.92), 1.08)
        } else {
            factor = deltaY > 0 ? 1.1 : (1.0 / 1.1)
        }

        if case .none = pin.thumbnailMode {
            callbacks.onAction(.setZoom(id: pinID, zoom: pin.zoom * factor))
        } else {
            callbacks.onAction(.setThumbnailMode(ids: [pinID], mode: .none))
            callbacks.onAction(.setZoom(id: pinID, zoom: pin.zoom * factor))
        }
        return true
    }

    private func handleUserResize(pinID: UUID, newFrame: NSRect) {
        guard let pin = latestState.pin(id: pinID) else { return }
        let newOrigin = DisplayPoint(x: newFrame.origin.x, y: newFrame.origin.y)
        if abs(newOrigin.x - pin.frame.origin.x) >= 0.5 || abs(newOrigin.y - pin.frame.origin.y) >= 0.5 {
            callbacks.onAction(.movePin(id: pinID, origin: newOrigin))
        }

        let width = max(44, Double(newFrame.size.width))
        let height = max(44, Double(newFrame.size.height))

        switch pin.thumbnailMode {
        case .none:
            let swapped = isQuarterTurnSwapped(pin)
            let unrotatedWidth = swapped ? height : width
            let unrotatedHeight = swapped ? width : height
            let safeZoom = max(pin.zoom, PinItem.minZoom)
            let unzoomed = DisplaySize(
                width: max(44, unrotatedWidth / safeZoom),
                height: max(44, unrotatedHeight / safeZoom)
            )
            callbacks.onAction(.resizePin(id: pinID, size: unzoomed))
        case .fixed, .free:
            callbacks.onAction(.setThumbnailMode(ids: [pinID], mode: .free(DisplaySize(width: width, height: height))))
        }
    }

    private func handleKeyDown(pinID: UUID, event: NSEvent) -> Bool {
        guard let entry = entries[pinID] else { return false }
        if entry.panel.firstResponder is NSTextView {
            return false
        }
        guard let pin = latestState.pin(id: pinID) else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
            switch pin.content {
            case .image:
                callbacks.onCopyImage(pin)
            case let .textCard(text, _):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            case let .colorCard(color, _):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(color.hexString, forType: .string)
            }
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            callbacks.onAction(.removePins(targetPinIDs(for: pinID)))
            return true
        }
        if event.keyCode == 53 {
            if latestState.activeSoloPinID == pinID {
                callbacks.onAction(.toggleSolo(pinID: pinID))
                return true
            }
            if !latestState.selectedPinIDs.isEmpty {
                callbacks.onAction(.clearSelection)
                return true
            }
        }
        return false
    }

    private func targetPinIDs(for pinID: UUID) -> Set<UUID> {
        if latestState.selectedPinIDs.contains(pinID), latestState.selectedPinIDs.count > 1 {
            return latestState.selectedPinIDs
        }
        return [pinID]
    }

    private func buildContextMenu(for pinID: UUID, anchorView: NSView) -> NSMenu? {
        guard let pin = latestState.pin(id: pinID) else { return nil }
        let targets = targetPinIDs(for: pinID)
        let isImagePin: Bool
        if case .image = pin.content {
            isImagePin = true
        } else {
            isImagePin = false
        }

        let menu = NSMenu()
        menu.autoenablesItems = false

        let zoomMenu = NSMenu()
        for preset in [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0] {
            let percent = Int((preset * 100).rounded())
            let item = makeMenuItem(title: "\(percent)%") { [weak self] in
                if pin.thumbnailMode != .none {
                    self?.callbacks.onAction(.setThumbnailMode(ids: [pinID], mode: .none))
                }
                self?.callbacks.onAction(.setZoom(id: pinID, zoom: preset))
            }
            if case .none = pin.thumbnailMode, abs(pin.zoom - preset) < 0.01 {
                item.state = .on
            }
            zoomMenu.addItem(item)
        }
        zoomMenu.addItem(.separator())
        zoomMenu.addItem(makeMenuItem(title: "Input Size / Zoom…") { [weak self, weak anchorView] in
            guard let self, let anchorView else { return }
            self.presentSizeZoomPopover(for: pinID, relativeTo: anchorView)
        })
        let zoomItem = NSMenuItem(title: "Zoom (\(Int((pin.zoom * 100).rounded()))%)", action: nil, keyEquivalent: "")
        zoomItem.submenu = zoomMenu
        menu.addItem(zoomItem)

        let opacityMenu = NSMenu()
        for preset in [1.0, 0.85, 0.7, 0.5, 0.35, 0.2] {
            let percent = Int((preset * 100).rounded())
            let item = makeMenuItem(title: "\(percent)%") { [weak self] in
                guard let self else { return }
                for id in targets {
                    self.callbacks.onAction(.setOpacity(id: id, opacity: preset))
                }
            }
            if abs(pin.opacity - preset) < 0.02 {
                item.state = .on
            }
            opacityMenu.addItem(item)
        }
        let opacityItem = NSMenuItem(title: "Opacity (\(Int((pin.opacity * 100).rounded()))%)", action: nil, keyEquivalent: "")
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        if isImagePin {
            menu.addItem(.separator())

            menu.addItem(makeMenuItem(title: "Rotate 90° Clockwise") { [weak self] in
                self?.callbacks.onAction(.rotate90(ids: targets, clockwise: true))
            })
            menu.addItem(makeMenuItem(title: "Rotate 90° Counter-Clockwise") { [weak self] in
                self?.callbacks.onAction(.rotate90(ids: targets, clockwise: false))
            })

            let mirrorH = makeMenuItem(title: "Mirror Horizontal") { [weak self] in
                self?.callbacks.onAction(.mirrorHorizontal(ids: targets))
            }
            mirrorH.state = pin.mirroredHorizontally ? .on : .off
            menu.addItem(mirrorH)

            let mirrorV = makeMenuItem(title: "Mirror Vertical") { [weak self] in
                self?.callbacks.onAction(.mirrorVertical(ids: targets))
            }
            mirrorV.state = pin.mirroredVertically ? .on : .off
            menu.addItem(mirrorV)
        }

        menu.addItem(.separator())

        let topmostItem = makeMenuItem(title: "Always on Top") { [weak self] in
            self?.callbacks.onAction(.toggleTopmost(ids: targets))
        }
        topmostItem.state = pin.isTopmost ? .on : .off
        menu.addItem(topmostItem)

        let clickThroughItem = makeMenuItem(title: "Click-Through") { [weak self] in
            self?.callbacks.onAction(.toggleClickThrough(ids: targets))
        }
        clickThroughItem.state = pin.isClickThrough ? .on : .off
        menu.addItem(clickThroughItem)

        let thumbnailMenu = NSMenu()
        let fixedThumb = makeMenuItem(title: "Fixed Thumbnail (120 × 120)") { [weak self] in
            self?.callbacks.onAction(.setThumbnailMode(ids: targets, mode: .fixed(DisplaySize(width: 120, height: 120))))
        }
        if case .fixed = pin.thumbnailMode { fixedThumb.state = .on }
        thumbnailMenu.addItem(fixedThumb)

        let freeThumb = makeMenuItem(title: "Free-Size Thumbnail") { [weak self] in
            let currentSize: DisplaySize
            if case let .free(existing) = pin.thumbnailMode {
                currentSize = existing
            } else {
                currentSize = DisplaySize(width: 220, height: 160)
            }
            self?.callbacks.onAction(.setThumbnailMode(ids: targets, mode: .free(currentSize)))
        }
        if case .free = pin.thumbnailMode { freeThumb.state = .on }
        thumbnailMenu.addItem(freeThumb)

        let restoreFull = makeMenuItem(title: "Restore Full Size") { [weak self] in
            self?.callbacks.onAction(.setThumbnailMode(ids: targets, mode: .none))
        }
        if case .none = pin.thumbnailMode { restoreFull.state = .on }
        thumbnailMenu.addItem(restoreFull)

        let thumbnailItem = NSMenuItem(title: "Thumbnail Mode", action: nil, keyEquivalent: "")
        thumbnailItem.submenu = thumbnailMenu
        menu.addItem(thumbnailItem)

        if isImagePin {
            menu.addItem(.separator())

            let cropMenu = NSMenu()
            cropMenu.addItem(makeMenuItem(title: "Crop Center (50%)") { [weak self] in
                self?.applyCenterCrop(for: pin, ratio: 0.5)
            })
            cropMenu.addItem(makeMenuItem(title: "Crop Center (75%)") { [weak self] in
                self?.applyCenterCrop(for: pin, ratio: 0.75)
            })
            let resetCrop = makeMenuItem(title: "Reset Crop") { [weak self] in
                self?.callbacks.onAction(.cropPin(id: pinID, cropRect: nil))
            }
            resetCrop.isEnabled = pin.cropRect != nil
            cropMenu.addItem(resetCrop)
            let cropItem = NSMenuItem(title: "Crop", action: nil, keyEquivalent: "")
            cropItem.submenu = cropMenu
            menu.addItem(cropItem)

            let grayscaleItem = makeMenuItem(title: "Grayscale") { [weak self] in
                self?.callbacks.onAction(.toggleGrayscale(ids: targets))
            }
            grayscaleItem.state = pin.isGrayscale ? .on : .off
            menu.addItem(grayscaleItem)

            let invertItem = makeMenuItem(title: "Invert Colors") { [weak self] in
                self?.callbacks.onAction(.toggleColorInvert(ids: targets))
            }
            invertItem.state = pin.isColorInverted ? .on : .off
            menu.addItem(invertItem)

            let alphaMenu = NSMenu()
            let pureWhite = ManagedColor(red: 1, green: 1, blue: 1, alpha: 1, gamut: .displayP3)
            let alphaOptions: [(String, AlphaBackgroundMode, Bool)] = [
                ("Checkerboard", .checkerboard, pin.alphaBackground == .checkerboard),
                ("Transparent", .transparent, pin.alphaBackground == .transparent),
                ("Obsidian", .solid(.studioObsidian), pin.alphaBackground == .solid(.studioObsidian)),
                ("White", .solid(pureWhite), isWhiteAlphaBackground(pin.alphaBackground))
            ]
            for (title, mode, isActive) in alphaOptions {
                let item = makeMenuItem(title: title) { [weak self] in
                    self?.callbacks.onAction(.setAlphaBackground(ids: targets, mode: mode))
                }
                item.state = isActive ? .on : .off
                alphaMenu.addItem(item)
            }
            let alphaItem = NSMenuItem(title: "Alpha Background", action: nil, keyEquivalent: "")
            alphaItem.submenu = alphaMenu
            menu.addItem(alphaItem)
        }

        menu.addItem(.separator())

        let groupMenu = NSMenu()
        for group in latestState.groups {
            let item = makeMenuItem(title: group.name) { [weak self] in
                self?.callbacks.onAction(.movePins(ids: targets, toGroup: group.id))
            }
            item.state = pin.groupID == group.id ? .on : .off
            groupMenu.addItem(item)
        }
        let moveToGroupItem = NSMenuItem(title: "Move to Group", action: nil, keyEquivalent: "")
        moveToGroupItem.submenu = groupMenu
        menu.addItem(moveToGroupItem)

        let isSolo = latestState.activeSoloPinID == pinID
        let soloItem = makeMenuItem(title: isSolo ? "Exit Solo Mode" : "Solo This Pin") { [weak self] in
            self?.callbacks.onAction(.toggleSolo(pinID: pinID))
        }
        soloItem.state = isSolo ? .on : .off
        menu.addItem(soloItem)

        if isImagePin {
            menu.addItem(.separator())

            menu.addItem(makeMenuItem(title: "Re-Edit Annotations") { [weak self] in
                self?.callbacks.onReEdit(pin)
            })

            if pin.sourceWindowID != nil {
                menu.addItem(makeMenuItem(title: "Refresh Source Window") { [weak self] in
                    self?.callbacks.onRefreshWindowPin(pin)
                })
            }

            menu.addItem(.separator())

            menu.addItem(makeMenuItem(title: "Copy Image") { [weak self] in
                self?.callbacks.onCopyImage(pin)
            })
            menu.addItem(makeMenuItem(title: "Copy as File") { [weak self] in
                self?.callbacks.onCopyAsFile(pin)
            })
            menu.addItem(makeMenuItem(title: "Save…") { [weak self] in
                self?.callbacks.onSave(pin)
            })
            menu.addItem(makeMenuItem(title: "Share…") { [weak self, weak anchorView] in
                guard let self, let anchorView else { return }
                self.callbacks.onShare(pin, anchorView)
            })

            let installedApps = sendToAppBundleIDs.filter {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
            }
            if !installedApps.isEmpty {
                let sendToMenu = NSMenu()
                for bundleID in installedApps {
                    let appInfo = resolveApplicationDisplay(bundleID: bundleID)
                    let item = makeMenuItem(title: appInfo.name) { [weak self] in
                        self?.callbacks.onSendToApp(pin, bundleID)
                    }
                    if let icon = appInfo.icon {
                        icon.size = NSSize(width: 16, height: 16)
                        item.image = icon
                    }
                    sendToMenu.addItem(item)
                }
                let sendToItem = NSMenuItem(title: "Send To App", action: nil, keyEquivalent: "")
                sendToItem.submenu = sendToMenu
                menu.addItem(sendToItem)
            }

            menu.addItem(.separator())

            menu.addItem(makeMenuItem(title: "Extract Text (OCR)") { [weak self] in
                self?.callbacks.onOCR(pin)
            })
            menu.addItem(makeMenuItem(title: "Decode QR") { [weak self] in
                self?.callbacks.onQR(pin)
            })
        } else {
            menu.addItem(.separator())
            switch pin.content {
            case let .textCard(text, _):
                menu.addItem(makeMenuItem(title: "Copy Text") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                })
            case let .colorCard(color, _):
                menu.addItem(makeMenuItem(title: "Copy Hex (\(color.hexString))") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(color.hexString, forType: .string)
                })
            case .image:
                break
            }
        }

        menu.addItem(.separator())

        let closeTitle = targets.count > 1 ? "Close \(targets.count) Selected Pins" : "Close Pin"
        menu.addItem(makeMenuItem(title: closeTitle) { [weak self] in
            self?.callbacks.onAction(.removePins(targets))
        })

        return menu
    }

    private func applyCenterCrop(for pin: PinItem, ratio: Double) {
        guard case let .image(_, logicalSize, scaleFactor, _, _, presentation) = pin.content else {
            return
        }
        let fullPixels = DisplayCoordinateSpace.toPixelSize(logicalSize, scale: scaleFactor)
        let sourceRect = presentation.cropRect ?? PixelRect(x: 0, y: 0, width: fullPixels.width, height: fullPixels.height)
        let nextWidth = max(1, Int((Double(sourceRect.size.width) * ratio).rounded()))
        let nextHeight = max(1, Int((Double(sourceRect.size.height) * ratio).rounded()))
        let nextX = sourceRect.origin.x + (sourceRect.size.width - nextWidth) / 2
        let nextY = sourceRect.origin.y + (sourceRect.size.height - nextHeight) / 2
        let cropped = PixelRect(x: nextX, y: nextY, width: nextWidth, height: nextHeight)
        callbacks.onAction(.cropPin(id: pin.id, cropRect: cropped))
    }

    private func isWhiteAlphaBackground(_ mode: AlphaBackgroundMode) -> Bool {
        guard case let .solid(color) = mode else { return false }
        return color.red > 0.95 && color.green > 0.95 && color.blue > 0.95 && color.alpha > 0.95
    }

    private func resolveApplicationDisplay(bundleID: String) -> (name: String, icon: NSImage?) {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: appURL.path)
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            return (name, icon)
        }
        let fallback = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return (fallback, nil)
    }

    private func presentSizeZoomPopover(for pinID: UUID, relativeTo view: NSView) {
        guard let pin = latestState.pin(id: pinID) else { return }
        activePopover?.close()

        let popover = NSPopover()
        popover.behavior = .transient
        let popoverView = PinSizeZoomPopoverView(
            initialWidth: pin.effectiveDisplaySize.width,
            initialHeight: pin.effectiveDisplaySize.height,
            initialZoomPercent: pin.zoom * 100.0,
            onApplyZoom: { [weak self, weak popover] zoomPercent in
                guard let self else { return }
                if pin.thumbnailMode != .none {
                    self.callbacks.onAction(.setThumbnailMode(ids: [pinID], mode: .none))
                }
                self.callbacks.onAction(.setZoom(id: pinID, zoom: zoomPercent / 100.0))
                popover?.close()
            },
            onApplySize: { [weak self, weak popover] width, height in
                guard let self else { return }
                if pin.thumbnailMode != .none {
                    self.callbacks.onAction(.setThumbnailMode(ids: [pinID], mode: .none))
                }
                self.callbacks.onAction(.resizePin(id: pinID, size: DisplaySize(width: width, height: height)))
                self.callbacks.onAction(.setZoom(id: pinID, zoom: 1.0))
                popover?.close()
            },
            onCancel: { [weak popover] in
                popover?.close()
            }
        )
        popover.contentViewController = NSHostingController(rootView: popoverView)
        activePopover = popover
        view.window?.makeKey()
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    private func makeMenuItem(title: String, action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let closureTarget = PinMenuActionTarget(action: action)
        let item = NSMenuItem(title: title, action: #selector(PinMenuActionTarget.invoke), keyEquivalent: "")
        item.target = closureTarget
        item.representedObject = closureTarget
        return item
    }
}

@MainActor
private final class PinMenuActionTarget: NSObject {
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @objc func invoke() {
        action()
    }
}

@MainActor
private final class PinWindowEntry {
    let id: UUID
    let panel: NonActivatingOverlayPanel
    let hostingView: PinHostingView
    let windowDelegate: PinWindowDelegate
    let model: PinWindowViewModel
    var lastRenderedContent: PinContent?
    var lastAlphaBackground: AlphaBackgroundMode?

    init(
        id: UUID,
        panel: NonActivatingOverlayPanel,
        hostingView: PinHostingView,
        windowDelegate: PinWindowDelegate,
        model: PinWindowViewModel
    ) {
        self.id = id
        self.panel = panel
        self.hostingView = hostingView
        self.windowDelegate = windowDelegate
        self.model = model
    }
}

@MainActor
private final class PinWindowDelegate: NSObject, NSWindowDelegate {
    var isSyncingFrame = false
    private let onMoved: @MainActor (DisplayPoint) -> Void
    private let onResized: @MainActor (NSRect) -> Void

    init(
        onMoved: @escaping @MainActor (DisplayPoint) -> Void,
        onResized: @escaping @MainActor (NSRect) -> Void
    ) {
        self.onMoved = onMoved
        self.onResized = onResized
    }

    func windowDidMove(_ notification: Notification) {
        guard !isSyncingFrame, let window = notification.object as? NSWindow else { return }
        onMoved(DisplayPoint(x: window.frame.origin.x, y: window.frame.origin.y))
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard !isSyncingFrame, let window = notification.object as? NSWindow else { return }
        onResized(window.frame)
    }
}

@Observable
@MainActor
private final class PinWindowViewModel {
    var pin: PinItem
    var renderedImage: NSImage?
    var groupName: String = "Default"
    var groupAccentHex: String = "#2E7CF6"
    var isSelected: Bool = false
    var isSolo: Bool = false
    var isDropTargeted: Bool = false

    init(pin: PinItem) {
        self.pin = pin
    }
}

@MainActor
private final class PinHostingView: NSHostingView<PinWindowContentView> {
    var onDoubleClick: (@MainActor () -> Void)?
    var onCommandClick: (@MainActor () -> Void)?
    var onContextMenu: (@MainActor () -> NSMenu?)?
    var onDragHighlightChanged: (@MainActor (Bool) -> Void)?
    var onDropPayload: (@MainActor (String?, String?, Data?) -> Void)?

    required init(rootView: PinWindowContentView) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.png, .tiff, .fileURL, .URL, .html, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenu?()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            onCommandClick?()
            return
        }
        if event.clickCount == 2 {
            let localPoint = convert(event.locationInWindow, from: nil)
            let hit = hitTest(localPoint)
            if !isInteractiveTextView(hit) {
                onDoubleClick?()
                return
            }
        }
        super.mouseDown(with: event)
    }

    private func isInteractiveTextView(_ view: NSView?) -> Bool {
        var current = view
        while let node = current, node !== self {
            if node is NSTextView || node is NSTextField {
                return true
            }
            current = node.superview
        }
        return false
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard canAcceptDrop(sender.draggingPasteboard) else { return [] }
        onDragHighlightChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        canAcceptDrop(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDragHighlightChanged?(false)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        onDragHighlightChanged?(false)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDragHighlightChanged?(false)
        let pb = sender.draggingPasteboard

        let html = pb.string(forType: .html)
        let plainText = pb.string(forType: .URL) ?? pb.string(forType: .fileURL) ?? pb.string(forType: .string)
        var imageData = pb.data(forType: .png)

        if imageData == nil, let tiffData = pb.data(forType: .tiff) {
            if let rep = NSBitmapImageRep(data: tiffData),
               let png = rep.representation(using: .png, properties: [:]) {
                imageData = png
            } else {
                imageData = tiffData
            }
        }

        if imageData == nil,
           let fileURLs = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in fileURLs {
                if let type = UTType(filenameExtension: url.pathExtension),
                   type.conforms(to: .image),
                   let loaded = try? Data(contentsOf: url),
                   !loaded.isEmpty {
                    imageData = loaded
                    break
                }
            }
        }

        guard html != nil || plainText != nil || imageData != nil else {
            return false
        }

        onDropPayload?(html, plainText, imageData)
        return true
    }

    private func canAcceptDrop(_ pb: NSPasteboard) -> Bool {
        let supported: [NSPasteboard.PasteboardType] = [.png, .tiff, .fileURL, .URL, .html, .string]
        return pb.availableType(from: supported) != nil
    }
}

private struct PinWindowContentView: View {
    let model: PinWindowViewModel
    let onDispatch: @MainActor (PinWorkspaceAction) -> Void
    let onClose: @MainActor (UUID) -> Void

    @State private var isHovering = false

    private var isThumbnail: Bool {
        model.pin.thumbnailMode != .none
    }

    var body: some View {
        ZStack {
            contentBody

            if isHovering && !model.pin.isClickThrough {
                hoverChrome
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(selectionOverlay)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }

    private var cornerRadius: CGFloat {
        if isThumbnail {
            return 10
        }
        switch model.pin.content {
        case .image:
            return 6
        case .colorCard, .textCard:
            return 12
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch model.pin.content {
        case .image:
            imagePinView
        case let .colorCard(color, label):
            ColorCardPinView(
                pinID: model.pin.id,
                color: color,
                label: label,
                isThumbnail: isThumbnail,
                onUpdate: { updatedColor, updatedLabel in
                    onDispatch(.updateColorCard(id: model.pin.id, color: updatedColor, label: updatedLabel))
                }
            )
        case let .textCard(text, fontSize):
            TextCardPinView(
                pinID: model.pin.id,
                text: text,
                fontSize: fontSize,
                isThumbnail: isThumbnail,
                onUpdateFontSize: { nextSize in
                    onDispatch(.updateTextCard(id: model.pin.id, text: text, fontSize: nextSize))
                }
            )
        }
    }

    private var imagePinView: some View {
        GeometryReader { geo in
            let turns = model.pin.rotationQuarterTurns
            let swapped = turns % 2 != 0 && !isThumbnail
            let innerWidth = swapped ? geo.size.height : geo.size.width
            let innerHeight = swapped ? geo.size.width : geo.size.height

            ZStack {
                if let image = model.renderedImage {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: isThumbnail ? .fill : .fit)
                        .frame(width: innerWidth, height: innerHeight)
                        .rotationEffect(.degrees(Double(turns) * 90.0))
                        .scaleEffect(
                            x: model.pin.mirroredHorizontally ? -1 : 1,
                            y: model.pin.mirroredVertically ? -1 : 1
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    Rectangle()
                        .fill(StudioTheme.obsidianSurface)
                        .overlay(
                            Image(systemName: "photo")
                                .font(.system(size: 20))
                                .foregroundStyle(.secondary)
                        )
                }
            }
        }
    }

    private var hoverChrome: some View {
        VStack {
            HStack(spacing: 5) {
                if model.isSolo {
                    pillBadge("Solo", tint: StudioTheme.amber)
                } else if isThumbnail {
                    pillBadge("Thumb", tint: StudioTheme.cobalt)
                } else if abs(model.pin.zoom - 1.0) >= 0.02 {
                    pillBadge("\(Int((model.pin.zoom * 100).rounded()))%", tint: StudioTheme.obsidianElevated)
                }

                if model.pin.opacity < 0.98 {
                    pillBadge("\(Int((model.pin.opacity * 100).rounded()))% α", tint: StudioTheme.obsidianElevated)
                }

                Spacer(minLength: 4)

                Button {
                    onClose(model.pin.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .studioFloatingChrome(cornerRadius: 10, darkroomBacked: true, interactive: true)
                }
                .buttonStyle(.plain)
                .help("Close Pin (⌘W)")
            }
            .padding(6)

            Spacer()
        }
        .transition(.opacity)
    }

    private func pillBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(tint == StudioTheme.amber ? StudioTheme.obsidianSurface : .white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.92), in: Capsule())
    }

    @ViewBuilder
    private var selectionOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if model.isDropTargeted {
            shape
                .strokeBorder(StudioTheme.cobalt, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                .background(StudioTheme.cobalt.opacity(0.10), in: shape)
        } else if model.isSelected {
            shape
                .strokeBorder(StudioTheme.cobalt, lineWidth: 2.5)
                .shadow(color: StudioTheme.cobalt.opacity(0.45), radius: 4)
        } else if model.isSolo {
            shape
                .strokeBorder(StudioTheme.amber.opacity(0.85), lineWidth: 1.5)
        } else if isThumbnail {
            shape
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
        } else if model.pin.alphaBackground == .transparent && !isHovering {
            Color.clear
        } else {
            shape
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        }
    }
}

private struct ColorCardPinView: View {
    let pinID: UUID
    let color: ManagedColor
    let label: String
    let isThumbnail: Bool
    let onUpdate: @MainActor (ManagedColor, String) -> Void

    @State private var hexDraft: String
    @State private var labelDraft: String
    @State private var isHexInvalid = false
    @State private var copiedToken: String?

    init(
        pinID: UUID,
        color: ManagedColor,
        label: String,
        isThumbnail: Bool,
        onUpdate: @escaping @MainActor (ManagedColor, String) -> Void
    ) {
        self.pinID = pinID
        self.color = color
        self.label = label
        self.isThumbnail = isThumbnail
        self.onUpdate = onUpdate
        self._hexDraft = State(initialValue: color.hexString)
        self._labelDraft = State(initialValue: label)
    }

    private var p3Color: ManagedColor {
        color.converted(to: .displayP3)
    }

    private var srgbColor: ManagedColor {
        color.converted(to: .sRGB)
    }

    private var contrastForeground: Color {
        let luminance = 0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
        return luminance > 0.58 ? StudioTheme.obsidianSurface : .white
    }

    var body: some View {
        if isThumbnail {
            ZStack {
                StudioTheme.color(from: color)
                VStack(spacing: 2) {
                    Text(color.hexString)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(contrastForeground)
                    if !label.isEmpty {
                        Text(label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(contrastForeground.opacity(0.82))
                            .lineLimit(1)
                    }
                }
                .padding(8)
            }
        } else {
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    StudioTheme.color(from: color)
                        .frame(minHeight: 48, maxHeight: .infinity)

                    HStack(alignment: .bottom) {
                        Text(color.hexString)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundStyle(contrastForeground)
                        Spacer()
                        Button {
                            let targetGamut: ColorGamut = color.gamut == .displayP3 ? .sRGB : .displayP3
                            let converted = color.converted(to: targetGamut)
                            onUpdate(converted, labelDraft)
                        } label: {
                            Text(color.gamut == .displayP3 ? "Display P3" : "sRGB")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(contrastForeground.opacity(0.9))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(contrastForeground.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Switch editing gamut between Display P3 and sRGB")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        TextField("#HEX", text: $hexDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(isHexInvalid ? StudioTheme.crimson : Color.primary.opacity(0.12), lineWidth: 1)
                            )
                            .frame(width: 92)
                            .onSubmit { commitHex() }
                            .onChange(of: hexDraft) { _, newValue in
                                tryLiveCommitHex(newValue)
                            }

                        TextField("Label", text: $labelDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                            )
                            .onSubmit { commitLabel() }
                            .onChange(of: labelDraft) { _, newValue in
                                if newValue != label {
                                    onUpdate(color, newValue)
                                }
                            }
                    }

                    gamutCopyRow(title: "P3", source: p3Color, prefix: "p3")
                    gamutCopyRow(title: "sRGB", source: srgbColor, prefix: "srgb")
                }
                .padding(8)
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .onChange(of: color) { _, updated in
                let formatted = updated.hexString
                if let parsed = ManagedColor(hex: hexDraft, gamut: updated.gamut),
                   parsed.hexString == formatted {
                    return
                }
                hexDraft = formatted
                isHexInvalid = false
            }
            .onChange(of: label) { _, updated in
                if labelDraft != updated {
                    labelDraft = updated
                }
            }
        }
    }

    private func gamutCopyRow(title: String, source: ManagedColor, prefix: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .leading)

            copyChip(label: "HEX", value: source.hexString, key: "\(prefix)-hex")
            copyChip(label: "RGB", value: source.rgbString, key: "\(prefix)-rgb")
            copyChip(label: "HSL", value: source.hslString, key: "\(prefix)-hsl")
        }
    }

    private func copyChip(label: String, value: String, key: String) -> some View {
        let isCopied = copiedToken == key
        return Button {
            copyToPasteboard(value, token: key)
        } label: {
            HStack(spacing: 3) {
                if isCopied {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(StudioTheme.emerald)
                }
                Text(isCopied ? "Copied" : label)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3.5)
            .padding(.horizontal, 5)
            .background(
                (isCopied ? StudioTheme.emerald.opacity(0.14) : Color.primary.opacity(0.06)),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isCopied ? StudioTheme.emerald.opacity(0.4) : Color.primary.opacity(0.1), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .help("Copy \(value)")
    }

    private func tryLiveCommitHex(_ raw: String) {
        let stripped = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard stripped.count == 6 || stripped.count == 8 else {
            isHexInvalid = false
            return
        }
        if let parsed = ManagedColor(hex: raw, gamut: color.gamut) {
            isHexInvalid = false
            if parsed != color {
                onUpdate(parsed, labelDraft)
            }
        } else {
            isHexInvalid = true
        }
    }

    private func commitHex() {
        if let parsed = ManagedColor(hex: hexDraft, gamut: color.gamut) {
            isHexInvalid = false
            hexDraft = parsed.hexString
            onUpdate(parsed, labelDraft)
        } else {
            isHexInvalid = true
        }
    }

    private func commitLabel() {
        onUpdate(color, labelDraft)
    }

    private func copyToPasteboard(_ value: String, token: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        copiedToken = token
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1100))
            if copiedToken == token {
                copiedToken = nil
            }
        }
    }
}

private struct TextCardPinView: View {
    let pinID: UUID
    let text: String
    let fontSize: Double
    let isThumbnail: Bool
    let onUpdateFontSize: @MainActor (Double) -> Void

    @State private var copied = false

    var body: some View {
        if isThumbnail {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "doc.text")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudioTheme.cobalt)
                Text(text)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.primary)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    Text(text)
                        .font(.system(size: CGFloat(fontSize)))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }

                Divider()

                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Button {
                            onUpdateFontSize(max(10, fontSize - 2))
                        } label: {
                            Image(systemName: "textformat.size.smaller")
                                .font(.system(size: 11))
                                .frame(width: 22, height: 20)
                        }
                        .buttonStyle(.plain)
                        .help("Decrease Font Size")

                        Text("\(Int(fontSize.rounded()))pt")
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)

                        Button {
                            onUpdateFontSize(min(72, fontSize + 2))
                        } label: {
                            Image(systemName: "textformat.size.larger")
                                .font(.system(size: 11))
                                .frame(width: 22, height: 20)
                        }
                        .buttonStyle(.plain)
                        .help("Increase Font Size")
                    }

                    Spacer()

                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(text, forType: .string)
                        copied = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(1100))
                            copied = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(copied ? "Copied" : "Copy")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(copied ? StudioTheme.emerald : StudioTheme.cobalt)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            (copied ? StudioTheme.emerald : StudioTheme.cobalt).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(nsColor: .controlBackgroundColor))
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }
}

private struct PinSizeZoomPopoverView: View {
    let initialRatio: Double
    let onApplyZoom: @MainActor (Double) -> Void
    let onApplySize: @MainActor (Double, Double) -> Void
    let onCancel: @MainActor () -> Void

    @State private var widthText: String
    @State private var heightText: String
    @State private var zoomText: String
    @State private var lockAspectRatio = true
    @FocusState private var focusedField: DimensionField?

    private enum DimensionField {
        case width
        case height
    }

    init(
        initialWidth: Double,
        initialHeight: Double,
        initialZoomPercent: Double,
        onApplyZoom: @escaping @MainActor (Double) -> Void,
        onApplySize: @escaping @MainActor (Double, Double) -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) {
        self.initialRatio = initialHeight > 0 ? (initialWidth / initialHeight) : 1.0
        self.onApplyZoom = onApplyZoom
        self.onApplySize = onApplySize
        self.onCancel = onCancel
        self._widthText = State(initialValue: "\(Int(initialWidth.rounded()))")
        self._heightText = State(initialValue: "\(Int(initialHeight.rounded()))")
        self._zoomText = State(initialValue: "\(Int(initialZoomPercent.rounded()))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pin Size & Zoom")
                .font(.system(size: 13, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("Zoom (%)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("100", text: $zoomText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit { applyZoom() }
                    Button("Apply Zoom") { applyZoom() }
                        .controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Display Size (pt)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("Lock ratio", isOn: $lockAspectRatio)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                }
                HStack(spacing: 6) {
                    TextField("W", text: $widthText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($focusedField, equals: .width)
                        .onChange(of: widthText) { _, newValue in
                            guard focusedField == .width, lockAspectRatio,
                                  let w = Double(newValue), w > 0, initialRatio > 0 else { return }
                            let targetH = "\(Int((w / initialRatio).rounded()))"
                            if heightText != targetH {
                                heightText = targetH
                            }
                        }
                    Text("×")
                        .foregroundStyle(.secondary)
                    TextField("H", text: $heightText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($focusedField, equals: .height)
                        .onChange(of: heightText) { _, newValue in
                            guard focusedField == .height, lockAspectRatio,
                                  let h = Double(newValue), h > 0, initialRatio > 0 else { return }
                            let targetW = "\(Int((h * initialRatio).rounded()))"
                            if widthText != targetW {
                                widthText = targetW
                            }
                        }
                }
                HStack {
                    Button("Cancel", action: onCancel)
                        .controlSize(.small)
                    Spacer()
                    Button("Apply Size") { applySize() }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.cobalt)
                        .controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(width: 244)
    }

    private func applyZoom() {
        guard let value = Double(zoomText.trimmingCharacters(in: .whitespacesAndNewlines)),
              value.isFinite, value > 0 else {
            return
        }
        let clamped = min(max(value, PinItem.minZoom * 100), PinItem.maxZoom * 100)
        onApplyZoom(clamped)
    }

    private func applySize() {
        guard let w = Double(widthText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let h = Double(heightText.trimmingCharacters(in: .whitespacesAndNewlines)),
              w >= 44, h >= 44, w.isFinite, h.isFinite else {
            return
        }
        onApplySize(w, h)
    }
}
