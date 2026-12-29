import AppKit
import Combine
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import StoreKit
import SuperCaptureCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class AppCoordinator: ObservableObject {
    public let preferencesStore: PreferencesStore
    public let capabilityProvider: any DistributionCapabilityProvider
    public let renderer: CanvasRenderer
    public let visionAnalyzer: VisionAnalyzer
    public let captureEngine: ScreenCaptureEngine
    public let pasteboardService: PasteboardService
    public let saveService: SecurityScopedSaveService
    public let hotkeyManager: CarbonHotkeyManager
    public let launchAtLoginController: LaunchAtLoginController
    public let historyStore: CaptureHistoryStore
    public let entitlementService: StoreKit2EntitlementService
    public let overlayController: CaptureOverlayController
    public let whiteboardCollaboration: WhiteboardCollaborationSession

    @Published public private(set) var pinWorkspace: PinWorkspaceState
    @Published public private(set) var entitlementState: EntitlementState
    @Published public private(set) var historyEntries: [HistoryEntrySummary] = []
    @Published public private(set) var lastCaptureMetadata: CaptureSourceMetadata?
    @Published public private(set) var lastCaptureConfig: CaptureConfig?
    @Published public private(set) var settingsCloseToken: Int = 0

    private var pinnedWindowController: PinnedWindowController!
    private var menuBarController: MenuBarController?
    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var groupManagerWindow: NSWindow?
    private var paywallWindow: NSWindow?
    private var permissionsWindow: NSWindow?
    private var joinWhiteboardWindow: NSWindow?
    private var utilityWindowDelegates: [ObjectIdentifier: UtilityWindowCloseDelegate] = [:]
    private let hudController = TransientHUDController()
    private var ocrPrewarmTask: Task<Void, Never>?
    private var activeOCRGeneration: UInt64 = 0
    private var delayTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var activeObserver: NSObjectProtocol?
    private var reEditingPinBackup: PinItem?

    private let directLicenseDefaultsKey = "io.github.kaylaoneal.SuperCapture.direct.licenseKey"
    private let firstInstallDateKey = "io.github.kaylaoneal.SuperCapture.installDate"
    private let lastObservedDateKey = "io.github.kaylaoneal.SuperCapture.lastObservedDate"

    public init(
        capabilityProvider: any DistributionCapabilityProvider,
        preferencesStore: PreferencesStore = PreferencesStore()
    ) {
        self.capabilityProvider = capabilityProvider
        self.preferencesStore = preferencesStore
        self.renderer = CanvasRenderer()
        self.visionAnalyzer = VisionAnalyzer()
        self.captureEngine = ScreenCaptureEngine()
        self.pasteboardService = PasteboardService()
        self.saveService = SecurityScopedSaveService()
        self.hotkeyManager = CarbonHotkeyManager()
        self.launchAtLoginController = LaunchAtLoginController()

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let historyRoot = appSupport
            .appendingPathComponent("SuperCapture-\(capabilityProvider.channel.rawValue)", isDirectory: true)
            .appendingPathComponent("History", isDirectory: true)
        self.historyStore = CaptureHistoryStore(rootDirectory: historyRoot, config: preferencesStore.preferences.autoSave)

        let installDate: Date
        if let saved = UserDefaults.standard.object(forKey: firstInstallDateKey) as? Date {
            installDate = saved
        } else {
            let now = Date()
            UserDefaults.standard.set(now, forKey: firstInstallDateKey)
            installDate = now
        }

        let now = Date()
        let savedObserved = UserDefaults.standard.object(forKey: lastObservedDateKey) as? Date
        let watermark = savedObserved.map { max($0, now) } ?? now
        UserDefaults.standard.set(watermark, forKey: lastObservedDateKey)

        self.entitlementService = StoreKit2EntitlementService(fallbackInstallDate: installDate)
        self.overlayController = CaptureOverlayController(renderer: renderer, visionAnalyzer: visionAnalyzer)
        self.whiteboardCollaboration = WhiteboardCollaborationSession()
        self.pinWorkspace = PinWorkspaceState()

        let directValid = Self.isValidDirectLicenseKey(UserDefaults.standard.string(forKey: directLicenseDefaultsKey) ?? "")
        let initialSnapshot = EntitlementSnapshot(
            originalPurchaseDate: installDate,
            directLicenseKeyValid: capabilityProvider.channel == .direct && directValid,
            lastObservedDate: watermark
        )
        self.entitlementState = EntitlementEvaluator.evaluate(snapshot: initialSnapshot)
        if capabilityProvider.channel == .macAppStore {
            self.entitlementService.onStateChanged = { [weak self] newState in
                self?.entitlementState = newState
            }
        }

        self.pinnedWindowController = PinnedWindowController(
            renderer: renderer,
            sendToAppBundleIDs: preferencesStore.preferences.sendToAppBundleIDs,
            callbacks: makePinCallbacks()
        )
        self.whiteboardCollaboration.onJoinedInitialDocument = { [weak self] remoteDoc, _ in
            guard let self else { return }
            self.joinWhiteboardWindow?.close()
            self.openAnnotationStudio(baseImage: nil, document: remoteDoc, preserveActiveCollaboration: true)
        }
        self.whiteboardCollaboration.onSessionEnded = { [weak self] reason in
            self?.hudController.showNotice(
                reason,
                symbol: "person.2.slash",
                tint: StudioTheme.amber,
                durationSeconds: 2.6
            )
        }
    }

    public func start() {
        StudioTheme.applyAppearance(preferencesStore.preferences.appearance)
        setupMenuBar()
        bindPreferences()
        reapplyHotkeysAndAutomation(using: preferencesStore.preferences)
        refreshHistoryList()

        ocrPrewarmTask?.cancel()
        let analyzer = visionAnalyzer
        ocrPrewarmTask = Task {
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            await analyzer.prewarm()
        }

        if capabilityProvider.channel == .macAppStore {
            entitlementService.startListening()
            Task {
                entitlementState = await entitlementService.refreshEntitlements()
            }
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.entitlementState = await self.entitlementService.refreshEntitlements()
                }
            }
        }
    }

    public func shutdown() {
        delayTask?.cancel()
        ocrPrewarmTask?.cancel()
        ocrPrewarmTask = nil
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
        pasteboardService.flushPendingProviders()
        hudController.dismiss()
        hotkeyManager.teardown()
        launchAtLoginController.teardown()
        capabilityProvider.stopHotCornerMonitoring()
        capabilityProvider.stopCLIAutomationServer()
        entitlementService.stopListening()
        whiteboardCollaboration.stopSession()
        overlayController.closeOverlay()
        overlayController.closeAnnotationStudio()
        pinnedWindowController.closeAll()
    }

    private func setupMenuBar() {
        menuBarController = MenuBarController(
            bindingsProvider: { [weak self] in
                (self?.preferencesStore.preferences.trayMouseBindings ?? TrayMouseBindings()).ensuringMenuReachable
            },
            menuBuilder: { [weak self] in
                self?.buildStatusMenu() ?? NSMenu()
            },
            onTrayAction: { [weak self] action in
                self?.handleTrayAction(action)
            }
        )
    }

    private func bindPreferences() {
        preferencesStore.$preferences
            .dropFirst()
            .sink { [weak self] updated in
                guard let self else { return }
                StudioTheme.applyAppearance(updated.appearance)
                self.reapplyHotkeysAndAutomation(using: updated)
                Task {
                    await self.historyStore.updateConfig(updated.autoSave)
                }
            }
            .store(in: &cancellables)
    }

    private func reapplyHotkeysAndAutomation(using prefs: AppPreferences) {
        hotkeyManager.configure(
            hotkeys: prefs.hotkeys,
            ignoredBundleIDs: prefs.ignoredHotkeyBundleIDs
        ) { [weak self] action in
            self?.handleHotkey(action)
        }

        if DistributionPolicy.isSupported(.eventTapHotCorners, in: capabilityProvider.channel) {
            capabilityProvider.startHotCornerMonitoring(bindings: prefs.hotCorners) { [weak self] cornerAction in
                self?.handleHotCorner(cornerAction)
            }
        }

        if DistributionPolicy.isSupported(.cliAutomation, in: capabilityProvider.channel) {
            capabilityProvider.startCLIAutomationServer { [weak self] incoming in
                guard let self else { return "ERROR: coordinator unavailable" }
                return await self.handleCLICommand(incoming)
            }
        }
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = true

        func addHeader(_ title: String) {
            menu.addItem(.sectionHeader(title: title))
        }

        func addItem(
            _ title: String,
            symbol: String,
            key: String = "",
            hotkeyAction: HotkeyAction? = nil,
            action: Selector
        ) {
            let item: NSMenuItem
            if let hotkeyAction {
                if let combo = preferencesStore.preferences.hotkeys[hotkeyAction],
                   let equivalent = HotkeyCatalog.menuKeyEquivalent(for: combo.keyCode) {
                    item = NSMenuItem(title: title, action: action, keyEquivalent: equivalent)
                    item.keyEquivalentModifierMask = Self.menuModifierMask(from: combo.modifiers)
                } else {
                    item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                    item.keyEquivalentModifierMask = []
                }
            } else {
                item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            }
            item.target = self
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
                img.isTemplate = true
                item.image = img
            }
            menu.addItem(item)
        }

        addHeader("Capture")
        addItem("Region Capture", symbol: "viewfinder", hotkeyAction: .captureRegion, action: #selector(menuCaptureRegion))
        addItem("Active Window Capture", symbol: "macwindow", hotkeyAction: .captureActiveWindow, action: #selector(menuCaptureActiveWindow))
        addItem("Super-Snip", symbol: "scope", hotkeyAction: .superSnip, action: #selector(menuSuperSnip))
        addItem("Delayed Capture (\(preferencesStore.preferences.delaySeconds)s)", symbol: "timer", hotkeyAction: .delayedCapture, action: #selector(menuDelayedCapture))
        addItem("Repeat Last Capture", symbol: "arrow.clockwise", hotkeyAction: .repeatLastCapture, action: #selector(menuRepeatLastCapture))

        menu.addItem(.separator())
        addHeader("Intelligence")
        addItem("Extract Text (OCR)", symbol: "text.viewfinder", hotkeyAction: .ocrCapture, action: #selector(menuCaptureOCR))
        addItem("Decode Barcode / QR", symbol: "qrcode.viewfinder", hotkeyAction: .qrCapture, action: #selector(menuCaptureQR))

        menu.addItem(.separator())
        addHeader("Workspace & Pins")
        addItem("Pin Clipboard", symbol: "pin", hotkeyAction: .pinClipboard, action: #selector(menuPinClipboard))
        addItem("New Editable Color Card", symbol: "swatchpalette", action: #selector(menuNewColorCard))
        addItem("Whiteboard Mode", symbol: "rectangle.and.pencil.and.ellipsis", hotkeyAction: .openWhiteboard, action: #selector(menuWhiteboard))
        addItem("Transparent Whiteboard", symbol: "checkerboard.rectangle", hotkeyAction: .openTransparentWhiteboard, action: #selector(menuTransparentWhiteboard))
        addItem("Join Shared Whiteboard…", symbol: "person.2.wave.2", action: #selector(menuJoinSharedWhiteboard))
        menu.addItem(.separator())
        addItem("Pin Groups & Workspace (\(pinWorkspace.pins.count))", symbol: "square.stack.3d.up", action: #selector(menuOpenGroupManager))
        if pinWorkspace.pins.contains(where: \.isClickThrough) {
            addItem("Disable Click-Through on All Pins", symbol: "hand.tap", action: #selector(menuDisableAllClickThrough))
        }
        addItem("Capture History (\(historyEntries.count))", symbol: "clock.arrow.circlepath", hotkeyAction: .openHistory, action: #selector(menuOpenHistory))

        menu.addItem(.separator())
        addItem("Settings…", symbol: "gearshape", key: ",", action: #selector(menuOpenSettings))
        addItem("Permissions Guide…", symbol: "checkmark.shield", action: #selector(menuOpenPermissions))
        addItem(proMenuTitle(), symbol: "sparkles", action: #selector(menuOpenPaywall))
        menu.addItem(.separator())
        addItem("Quit SuperCapture", symbol: "power", key: "q", action: #selector(menuQuit))

        return menu
    }

    private static func menuModifierMask(from carbonModifiers: UInt32) -> NSEvent.ModifierFlags {
        let flags = CarbonModifierFlags(rawValue: carbonModifiers).intersection(.supportedMask)
        var mask: NSEvent.ModifierFlags = []
        if flags.contains(.command) { mask.insert(.command) }
        if flags.contains(.shift) { mask.insert(.shift) }
        if flags.contains(.option) { mask.insert(.option) }
        if flags.contains(.control) { mask.insert(.control) }
        return mask
    }

    private func proMenuTitle() -> String {
        switch entitlementState {
        case let .trialActive(days, _):
            return "SuperCapture Pro (Trial: \(days)d left)"
        case .trialExpired:
            return "Unlock SuperCapture Pro…"
        case .proYearly:
            return "SuperCapture Pro Yearly"
        case .proLifetime:
            return "SuperCapture Pro Lifetime"
        }
    }

    @objc private func menuCaptureRegion() { startRegionCapture(mode: .region) }
    @objc private func menuCaptureActiveWindow() { startActiveWindowCapture() }
    @objc private func menuSuperSnip() { startRegionCapture(mode: .superSnip) }
    @objc private func menuDelayedCapture() { startDelayedCapture(seconds: preferencesStore.preferences.delaySeconds) }
    @objc private func menuRepeatLastCapture() { repeatLastCapture() }
    @objc private func menuCaptureOCR() { startRegionCapture(mode: .region, postAction: .ocr) }
    @objc private func menuCaptureQR() { startRegionCapture(mode: .region, postAction: .qr) }
    @objc private func menuPinClipboard() { pinClipboardContent() }
    @objc private func menuNewColorCard() { addEditableColorCard(color: .studioCobalt, label: "Studio Cobalt") }
    @objc private func menuWhiteboard() { openWhiteboard(transparent: false) }
    @objc private func menuTransparentWhiteboard() { openWhiteboard(transparent: true) }
    @objc private func menuJoinSharedWhiteboard() { openJoinWhiteboardWindow() }
    @objc private func menuOpenGroupManager() { openGroupManagerWindow() }
    @objc private func menuDisableAllClickThrough() { dispatchPin(.disableAllClickThrough) }
    @objc private func menuOpenHistory() { openHistoryWindow() }
    @objc private func menuOpenSettings() { openSettingsWindow() }
    @objc private func menuOpenPermissions() { openPermissionsWindow() }
    @objc private func menuOpenPaywall() { openPaywallWindow() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func handleTrayAction(_ action: TrayClickAction) {
        switch action {
        case .openMenu: menuBarController?.showMenu()
        case .captureRegion: startRegionCapture(mode: .region)
        case .captureActiveWindow: startActiveWindowCapture()
        case .repeatLastCapture: repeatLastCapture()
        case .pinClipboard: pinClipboardContent()
        case .openWhiteboard: openWhiteboard(transparent: false)
        case .openTransparentWhiteboard: openWhiteboard(transparent: true)
        case .openHistory: openHistoryWindow()
        case .toggleSoloPins: toggleSoloFirstPin()
        }
    }

    private func handleHotkey(_ action: HotkeyAction) {
        switch action {
        case .captureRegion: startRegionCapture(mode: .region)
        case .captureActiveWindow: startActiveWindowCapture()
        case .delayedCapture: startDelayedCapture(seconds: preferencesStore.preferences.delaySeconds)
        case .repeatLastCapture: repeatLastCapture()
        case .pinClipboard: pinClipboardContent()
        case .openWhiteboard: openWhiteboard(transparent: false)
        case .openTransparentWhiteboard: openWhiteboard(transparent: true)
        case .superSnip: startRegionCapture(mode: .superSnip)
        case .ocrCapture: startRegionCapture(mode: .region, postAction: .ocr)
        case .qrCapture: startRegionCapture(mode: .region, postAction: .qr)
        case .togglePinsVisibility: toggleAllPinsVisibility()
        case .toggleSoloMode: toggleSoloFirstPin()
        case .openHistory: openHistoryWindow()
        }
    }

    private func handleHotCorner(_ action: HotCornerAction) {
        guard ProFeatureGate.isUnlocked(.cliAndHotCorners, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        switch action {
        case .none: break
        case .captureRegion: startRegionCapture(mode: .region)
        case .captureActiveWindow: startActiveWindowCapture()
        case .pinClipboard: pinClipboardContent()
        case .openWhiteboard: openWhiteboard(transparent: false)
        }
    }

    private func startDelayedCapture(seconds: Int) {
        delayTask?.cancel()
        delayTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, seconds)))
            guard !Task.isCancelled else { return }
            self?.startRegionCapture(mode: .region)
        }
    }

    private func startRegionCapture(
        mode: CaptureMode,
        postAction: CaptureOverlayCompletionAction = .copy
    ) {
        let prefs = preferencesStore.preferences
        Task { [weak self] in
            guard let self else { return }
            do {
                let frame = try await captureEngine.captureDisplay(includeCursor: prefs.autoSave.defaultIncludeCursor)
                let windows = (try? await captureEngine.availableWindows()) ?? []
                lastCaptureConfig = CaptureConfig(mode: mode, includeCursor: prefs.autoSave.defaultIncludeCursor, preferredUnit: prefs.preferredUnit)

                overlayController.beginInteractiveCapture(
                    frame: frame,
                    windows: windows,
                    preferences: prefs,
                    channel: capabilityProvider.channel,
                    hierarchyLookup: { [weak self] point in
                        self?.capabilityProvider.detectElementHierarchy(at: point) ?? []
                    },
                    initialMode: mode,
                    initialAspectRatio: .free,
                    defaultCompletionAction: postAction,
                    onPaletteChange: { [weak self] updatedPalette in
                        self?.preferencesStore.preferences.palette = updatedPalette
                    },
                    onCancel: {},
                    onCompleteAction: { [weak self] croppedImage, document, chosenAction in
                        self?.handleCompletedCapture(image: croppedImage, document: document, postAction: chosenAction)
                    }
                )
            } catch {
                openPermissionsWindow()
            }
        }
    }

    private func startActiveWindowCapture(postAction: CaptureOverlayCompletionAction = .annotate(initialTool: nil)) {
        let prefs = preferencesStore.preferences
        Task { [weak self] in
            guard let self else { return }
            do {
                let frame = try await captureEngine.captureWindow(
                    includeCursor: prefs.autoSave.defaultIncludeCursor,
                    includeShadow: false
                )
                let metadata = CaptureSourceMetadata(
                    captureKind: .window,
                    windowID: frame.windowID,
                    windowTitle: frame.windowTitle,
                    ownerBundleID: frame.ownerBundleID,
                    sourceRect: frame.logicalRect,
                    includedCursor: prefs.autoSave.defaultIncludeCursor
                )
                let presentation = CanvasPresentation(
                    cornerRadius: prefs.autoSave.defaultCornerRadius,
                    shadow: ShadowSpec(isEnabled: prefs.autoSave.defaultIncludeShadow)
                )
                let doc = AnnotationDocument(
                    logicalSize: frame.logicalRect.size,
                    scaleFactor: frame.scaleFactor,
                    colorGamut: frame.colorGamut,
                    sourceMetadata: metadata,
                    presentation: presentation
                )
                lastCaptureConfig = CaptureConfig(mode: .activeWindow, includeCursor: prefs.autoSave.defaultIncludeCursor)
                handleCompletedCapture(image: frame.image, document: doc, postAction: postAction)
            } catch {
                openPermissionsWindow()
            }
        }
    }

    private func repeatLastCapture() {
        if let meta = lastCaptureMetadata {
            refreshCapture(metadata: meta)
        } else {
            startRegionCapture(mode: .region)
        }
    }

    private func refreshCapture(metadata: CaptureSourceMetadata) {
        let prefs = preferencesStore.preferences
        Task { [weak self] in
            guard let self else { return }
            do {
                if metadata.captureKind == .window, let windowID = metadata.windowID {
                    let frame = try await captureEngine.captureWindow(
                        windowID: windowID,
                        includeCursor: metadata.includedCursor,
                        includeShadow: false
                    )
                    let doc = AnnotationDocument(
                        logicalSize: frame.logicalRect.size,
                        scaleFactor: frame.scaleFactor,
                        colorGamut: frame.colorGamut,
                        sourceMetadata: metadata,
                        presentation: CanvasPresentation(
                            cornerRadius: prefs.autoSave.defaultCornerRadius,
                            shadow: ShadowSpec(isEnabled: prefs.autoSave.defaultIncludeShadow)
                        )
                    )
                    handleCompletedCapture(image: frame.image, document: doc, postAction: .annotate(initialTool: nil))
                } else {
                    let frame = try await captureEngine.captureDisplay(includeCursor: metadata.includedCursor)
                    let pixelRect = DisplayCoordinateSpace.toPixelRect(
                        metadata.sourceRect,
                        relativeTo: frame.logicalRect.origin,
                        scale: frame.scaleFactor
                    )
                    let cropped = frame.image.cropping(to: pixelRect.cgRect) ?? frame.image
                    let doc = AnnotationDocument(
                        logicalSize: metadata.sourceRect.size,
                        scaleFactor: frame.scaleFactor,
                        colorGamut: frame.colorGamut,
                        sourceMetadata: metadata
                    )
                    handleCompletedCapture(image: cropped, document: doc, postAction: .annotate(initialTool: nil))
                }
            } catch {
                openPermissionsWindow()
            }
        }
    }

    private func handleCompletedCapture(
        image: CGImage?,
        document: AnnotationDocument,
        postAction: CaptureOverlayCompletionAction
    ) {
        lastCaptureMetadata = document.sourceMetadata
        if let image {
            archiveCaptureToHistory(baseImage: image, document: document)
        }

        let didAutoSave = preferencesStore.preferences.autoSave.autoSaveEnabled && image != nil
        if didAutoSave {
            autoSaveDocument(document, baseImage: image)
        }

        switch postAction {
        case let .annotate(initialTool):
            openAnnotationStudio(baseImage: image, document: document, initialTool: initialTool ?? .arrow)
        case .pin:
            pinDocument(document, baseImage: image)
        case .copy:
            if copyRendered(document: document, baseImage: image, asFile: false, skipQuickAutoSave: didAutoSave) {
                hudController.showNotice(
                    "Copied to clipboard",
                    symbol: "checkmark.circle.fill",
                    tint: StudioTheme.emerald,
                    durationSeconds: 1.3
                )
            }
        case .copyAsFile:
            if copyRendered(document: document, baseImage: image, asFile: true, skipQuickAutoSave: didAutoSave) {
                hudController.showNotice(
                    "Copied file",
                    symbol: "checkmark.circle.fill",
                    tint: StudioTheme.emerald,
                    durationSeconds: 1.3
                )
            }
        case .save:
            saveRenderedInteractive(document: document, baseImage: image)
        case .ocr:
            runOCR(document: document, baseImage: image)
        case .qr:
            runQR(document: document, baseImage: image)
        }
    }

    private func openWhiteboard(transparent: Bool) {
        let size = DisplaySize(width: 960, height: 640)
        let mode: WhiteboardMode = transparent ? .transparent : .opaque(.studioAlabaster)
        let doc = AnnotationDocument(
            logicalSize: size,
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: CaptureSourceMetadata(captureKind: .whiteboard, sourceRect: PointRect(origin: .zero, size: size)),
            presentation: CanvasPresentation(whiteboardMode: mode)
        )
        openAnnotationStudio(baseImage: nil, document: doc)
    }

    private func openAnnotationStudio(
        baseImage: CGImage?,
        document: AnnotationDocument,
        initialTool: AnnotationToolKind = .arrow,
        preserveActiveCollaboration: Bool = false
    ) {
        if !preserveActiveCollaboration && whiteboardCollaboration.mode != .idle {
            whiteboardCollaboration.stopSession()
        }
        let paletteBinding = Binding<ColorPalette>(
            get: { self.preferencesStore.preferences.palette },
            set: { self.preferencesStore.preferences.palette = $0 }
        )
        let collabSession = document.sourceMetadata.captureKind == .whiteboard ? whiteboardCollaboration : nil
        overlayController.openAnnotationStudioWindow(
            baseImage: baseImage,
            document: document,
            initialTool: initialTool,
            collaborationSession: collabSession,
            palette: paletteBinding,
            sendToAppBundleIDs: preferencesStore.preferences.sendToAppBundleIDs,
            actions: makeAnnotationActions()
        )
    }

    private func closeStudioAndCollaboration(restoreReEditingPin: Bool = true) {
        if restoreReEditingPin, let backup = reEditingPinBackup {
            reEditingPinBackup = nil
            dispatchPin(.setPinVisibility(id: backup.id, isVisible: true))
        }
        if whiteboardCollaboration.mode != .idle {
            whiteboardCollaboration.stopSession()
        }
        overlayController.closeAnnotationStudio()
    }

    private func makeAnnotationActions() -> AnnotationActions {
        AnnotationActions(
            onPin: { [weak self] doc, base in
                guard let self else { return }
                let replacedPin = self.reEditingPinBackup
                self.reEditingPinBackup = nil
                if let replacedPin {
                    self.dispatchPin(.removePins([replacedPin.id]))
                }
                self.closeStudioAndCollaboration(restoreReEditingPin: false)
                self.pinDocument(doc, baseImage: base)
            },
            onCopy: { [weak self] doc, base in
                guard let self else { return }
                if self.copyRendered(document: doc, baseImage: base, asFile: false) {
                    self.hudController.showNotice(
                        "Copied to clipboard",
                        symbol: "checkmark.circle.fill",
                        tint: StudioTheme.emerald,
                        durationSeconds: 1.3
                    )
                }
                if !self.whiteboardCollaboration.mode.isActiveSession {
                    self.closeStudioAndCollaboration(restoreReEditingPin: true)
                }
            },
            onCopyAsFile: { [weak self] doc, base in
                guard let self else { return }
                if self.copyRendered(document: doc, baseImage: base, asFile: true) {
                    self.hudController.showNotice(
                        "Copied file",
                        symbol: "checkmark.circle.fill",
                        tint: StudioTheme.emerald,
                        durationSeconds: 1.3
                    )
                }
                if !self.whiteboardCollaboration.mode.isActiveSession {
                    self.closeStudioAndCollaboration(restoreReEditingPin: true)
                }
            },
            onSave: { [weak self] doc, base in
                self?.saveRenderedInteractive(document: doc, baseImage: base)
            },
            onQuickSave: { [weak self] doc, base in
                self?.autoSaveDocument(doc, baseImage: base)
            },
            onShare: { [weak self] doc, base, anchorView in
                guard let self,
                      let rendered = try? renderer.render(baseImage: base, document: doc, forExport: true) else { return }
                pasteboardService.share(image: rendered, from: anchorView)
            },
            onSendToApp: { [weak self] doc, base, bundleID in
                guard let self,
                      let rendered = try? renderer.render(baseImage: base, document: doc, forExport: true) else { return }
                let filename = renderFilename(for: doc)
                pasteboardService.sendToApplication(image: rendered, bundleID: bundleID, filename: filename, scaleFactor: doc.scaleFactor)
            },
            onExtractOCR: { [weak self] doc, base in
                self?.runOCR(document: doc, baseImage: base)
            },
            onDecodeQR: { [weak self] doc, base in
                self?.runQR(document: doc, baseImage: base)
            },
            onRefreshSource: { [weak self] doc in
                self?.refreshCapture(metadata: doc.sourceMetadata)
            },
            onClose: { [weak self] in
                self?.closeStudioAndCollaboration(restoreReEditingPin: true)
            }
        )
    }

    private func pinDocument(_ doc: AnnotationDocument, baseImage: CGImage?) {
        guard ProFeatureGate.canAddPin(currentPinCount: pinWorkspace.pins.count, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        guard let pngData: Data = {
            if let baseImage {
                return try? renderer.encode(baseImage, format: .png, quality: 1.0)
            }
            if let rendered = try? renderer.render(baseImage: nil, document: doc, forExport: false) {
                return try? renderer.encode(rendered, format: .png, quality: 1.0)
            }
            return nil
        }() else { return }

        updateHistorySidecarIfPresent(doc)

        let centerOrigin = defaultPinOrigin(size: doc.logicalSize)
        let pin = PinItem(
            groupID: pinWorkspace.defaultGroupID,
            content: .image(
                imageData: pngData,
                logicalSize: doc.logicalSize,
                scaleFactor: doc.scaleFactor,
                colorGamut: doc.colorGamut,
                nodes: doc.nodes,
                presentation: doc.presentation
            ),
            frame: PointRect(origin: centerOrigin, size: doc.logicalSize),
            alphaBackground: doc.presentation.alphaBackground,
            sourceWindowID: doc.sourceMetadata.windowID
        )
        dispatchPin(.addPin(pin))
    }

    private func pinClipboardContent() {
        let result = pasteboardService.readClipboard { html, plain in
            switch WebImageParser.extract(html: html, plainText: plain) {
            case let .inlineData(data, _):
                return (data, nil)
            case let .remoteURL(url):
                return (nil, url)
            case nil:
                return (nil, nil)
            }
        }

        switch result {
        case let .image(cgImage):
            let scale = ScaleFactor.retina2x
            let logical = DisplayCoordinateSpace.toDisplaySize(PixelSize(width: cgImage.width, height: cgImage.height), scale: scale)
            let doc = AnnotationDocument(
                logicalSize: logical,
                scaleFactor: scale,
                colorGamut: .displayP3,
                sourceMetadata: CaptureSourceMetadata(captureKind: .clipboard, sourceRect: PointRect(origin: .zero, size: logical))
            )
            pinDocument(doc, baseImage: cgImage)

        case let .remoteImageURL(url):
            Task { [weak self] in
                guard let self else { return }
                if let cgImage = await Self.fetchRemoteCGImage(from: url) {
                    let logical = DisplayCoordinateSpace.toDisplaySize(PixelSize(width: cgImage.width, height: cgImage.height), scale: .retina2x)
                    let doc = AnnotationDocument(
                        logicalSize: logical,
                        scaleFactor: .retina2x,
                        colorGamut: .displayP3,
                        sourceMetadata: CaptureSourceMetadata(captureKind: .clipboard, sourceRect: PointRect(origin: .zero, size: logical))
                    )
                    pinDocument(doc, baseImage: cgImage)
                } else {
                    guard ProFeatureGate.canAddPin(currentPinCount: pinWorkspace.pins.count, state: entitlementState) else {
                        openPaywallWindow()
                        return
                    }
                    let size = DisplaySize(width: 320, height: 140)
                    let pin = PinItem(
                        groupID: pinWorkspace.defaultGroupID,
                        content: .textCard(text: url.absoluteString, fontSize: 13),
                        frame: PointRect(origin: defaultPinOrigin(size: size), size: size)
                    )
                    dispatchPin(.addPin(pin))
                }
            }

        case let .text(text):
            guard ProFeatureGate.canAddPin(currentPinCount: pinWorkspace.pins.count, state: entitlementState) else {
                openPaywallWindow()
                return
            }
            if let parsedColor = ManagedColor(hex: text.trimmingCharacters(in: .whitespacesAndNewlines), gamut: .sRGB) {
                addEditableColorCard(color: parsedColor, label: parsedColor.hexString)
            } else {
                let size = DisplaySize(width: 320, height: 180)
                let pin = PinItem(
                    groupID: pinWorkspace.defaultGroupID,
                    content: .textCard(text: text, fontSize: 14),
                    frame: PointRect(origin: defaultPinOrigin(size: size), size: size)
                )
                dispatchPin(.addPin(pin))
            }

        case .empty:
            break
        }
    }

    public func addEditableColorCard(color: ManagedColor, label: String) {
        guard ProFeatureGate.canAddPin(currentPinCount: pinWorkspace.pins.count, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        let size = DisplaySize(width: 240, height: 150)
        let pin = PinItem(
            groupID: pinWorkspace.defaultGroupID,
            content: .colorCard(color: color, label: label),
            frame: PointRect(origin: defaultPinOrigin(size: size), size: size)
        )
        dispatchPin(.addPin(pin))
    }

    private func defaultPinOrigin(size: DisplaySize) -> DisplayPoint {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let offset = Double(pinWorkspace.pins.count % 8) * 24
        return DisplayPoint(
            x: Double(screenFrame.midX) - size.width / 2 + offset,
            y: Double(screenFrame.midY) - size.height / 2 - offset
        )
    }

    private func dispatchPin(_ action: PinWorkspaceAction) {
        PinWorkspaceReducer.reduce(&pinWorkspace, action: action)
        pinnedWindowController.sync(with: pinWorkspace)
    }

    private func toggleSoloFirstPin() {
        guard ProFeatureGate.isUnlocked(.pinGroupsAndSolo, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        if let activeSolo = pinWorkspace.activeSoloPinID {
            dispatchPin(.toggleSolo(pinID: activeSolo))
        } else if let firstID = pinWorkspace.selectedPinIDs.first ?? pinWorkspace.pins.first?.id {
            dispatchPin(.toggleSolo(pinID: firstID))
        }
    }

    private func toggleAllPinsVisibility() {
        let anyVisible = pinWorkspace.pins.contains { pinWorkspace.isEffectivelyVisible(pinID: $0.id) }
        dispatchPin(.setAllVisible(!anyVisible))
    }

    private func makePinCallbacks() -> PinWindowCallbacks {
        PinWindowCallbacks(
            onAction: { [weak self] action in
                self?.dispatchPin(action)
            },
            onReEdit: { [weak self] pin in
                self?.reEditPin(pin)
            },
            onCopyImage: { [weak self] pin in
                guard let self, let image = renderedImage(for: pin) else { return }
                let scale = pinScaleFactor(for: pin)
                pasteboardService.copyImage(image, format: preferencesStore.preferences.autoSave.format, scaleFactor: scale)
            },
            onCopyAsFile: { [weak self] pin in
                guard let self, let image = renderedImage(for: pin) else { return }
                let scale = pinScaleFactor(for: pin)
                let filename = FilenameTemplateRenderer.render(
                    template: preferencesStore.preferences.autoSave.filenameTemplate,
                    width: image.width,
                    height: image.height,
                    scaleFactor: scale,
                    format: preferencesStore.preferences.autoSave.format
                )
                pasteboardService.copyImageAsFile(image, filename: filename, format: preferencesStore.preferences.autoSave.format, scaleFactor: scale)
            },
            onSave: { [weak self] pin in
                guard let self,
                      let image = renderedImage(for: pin),
                      let data = try? renderer.encode(
                        image,
                        format: preferencesStore.preferences.autoSave.format,
                        quality: preferencesStore.preferences.autoSave.jpegQuality,
                        scaleFactor: pinScaleFactor(for: pin)
                      ) else {
                    return
                }
                let filename = FilenameTemplateRenderer.render(
                    template: preferencesStore.preferences.autoSave.filenameTemplate,
                    width: image.width,
                    height: image.height,
                    scaleFactor: pinScaleFactor(for: pin),
                    format: preferencesStore.preferences.autoSave.format
                )
                _ = saveService.saveInteractive(data: data, suggestedFilename: filename)
            },
            onShare: { [weak self] pin, view in
                guard let self, let image = renderedImage(for: pin) else { return }
                pasteboardService.share(image: image, from: view)
            },
            onSendToApp: { [weak self] pin, bundleID in
                guard let self, let image = renderedImage(for: pin) else { return }
                pasteboardService.sendToApplication(image: image, bundleID: bundleID, filename: "SuperCapture-Pin.png", scaleFactor: pinScaleFactor(for: pin))
            },
            onOCR: { [weak self] pin in
                guard let self, let image = renderedImage(for: pin) else { return }
                runOCR(image: image)
            },
            onQR: { [weak self] pin in
                guard let self, let image = renderedImage(for: pin) else { return }
                runQR(image: image)
            },
            onRefreshWindowPin: { [weak self] pin in
                guard let self, let windowID = pin.sourceWindowID else { return }
                Task {
                    guard let frame = try? await self.captureEngine.captureWindow(windowID: windowID),
                          let pngData = try? self.renderer.encode(frame.image, format: .png, quality: 1.0) else {
                        return
                    }
                    var updated = pin
                    if case let .image(_, _, _, _, nodes, presentation) = pin.content {
                        updated.content = .image(
                            imageData: pngData,
                            logicalSize: frame.logicalRect.size,
                            scaleFactor: frame.scaleFactor,
                            colorGamut: frame.colorGamut,
                            nodes: nodes,
                            presentation: presentation
                        )
                        self.dispatchPin(.addPin(updated))
                    }
                }
            },
            onDropWebOrImagePayload: { [weak self] html, text, rawImageData in
                guard let self else { return }
                if let rawImageData,
                   let nsImg = NSImage(data: rawImageData),
                   let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    let logical = DisplayCoordinateSpace.toDisplaySize(PixelSize(width: cgImg.width, height: cgImg.height), scale: .retina2x)
                    let doc = AnnotationDocument(
                        logicalSize: logical,
                        scaleFactor: .retina2x,
                        colorGamut: .displayP3,
                        sourceMetadata: CaptureSourceMetadata(captureKind: .clipboard, sourceRect: PointRect(origin: .zero, size: logical))
                    )
                    pinDocument(doc, baseImage: cgImg)
                } else if let source = WebImageParser.extract(html: html, plainText: text) {
                    switch source {
                    case let .inlineData(data, _):
                        if let nsImg = NSImage(data: data),
                           let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                            let logical = DisplayCoordinateSpace.toDisplaySize(PixelSize(width: cgImg.width, height: cgImg.height), scale: .retina2x)
                            let doc = AnnotationDocument(
                                logicalSize: logical,
                                scaleFactor: .retina2x,
                                colorGamut: .displayP3,
                                sourceMetadata: CaptureSourceMetadata(captureKind: .clipboard, sourceRect: PointRect(origin: .zero, size: logical))
                            )
                            pinDocument(doc, baseImage: cgImg)
                        }
                    case let .remoteURL(url):
                        Task {
                            guard let cgImg = await Self.fetchRemoteCGImage(from: url) else { return }
                            let logical = DisplayCoordinateSpace.toDisplaySize(PixelSize(width: cgImg.width, height: cgImg.height), scale: .retina2x)
                            let doc = AnnotationDocument(
                                logicalSize: logical,
                                scaleFactor: .retina2x,
                                colorGamut: .displayP3,
                                sourceMetadata: CaptureSourceMetadata(captureKind: .clipboard, sourceRect: PointRect(origin: .zero, size: logical))
                            )
                            self.pinDocument(doc, baseImage: cgImg)
                        }
                    }
                }
            }
        )
    }

    private func reEditPin(_ pin: PinItem) {
        guard case let .image(imageData, logicalSize, scaleFactor, colorGamut, nodes, presentation) = pin.content,
              let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }
        let doc = AnnotationDocument(
            logicalSize: logicalSize,
            scaleFactor: scaleFactor,
            colorGamut: colorGamut,
            sourceMetadata: CaptureSourceMetadata(captureKind: .clipboard, windowID: pin.sourceWindowID, sourceRect: pin.frame),
            nodes: nodes,
            presentation: presentation
        )
        if let priorBackup = reEditingPinBackup {
            dispatchPin(.setPinVisibility(id: priorBackup.id, isVisible: true))
        }
        reEditingPinBackup = pin
        dispatchPin(.setPinVisibility(id: pin.id, isVisible: false))
        openAnnotationStudio(baseImage: cgImage, document: doc)
    }

    private func pinScaleFactor(for pin: PinItem) -> ScaleFactor {
        if case let .image(_, _, scaleFactor, _, _, _) = pin.content {
            return scaleFactor
        }
        return .retina2x
    }

    private func renderedImage(for pin: PinItem) -> CGImage? {
        guard case let .image(imageData, logicalSize, scaleFactor, colorGamut, nodes, presentation) = pin.content,
              let nsImage = NSImage(data: imageData),
              let base = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let doc = AnnotationDocument(
            logicalSize: logicalSize,
            scaleFactor: scaleFactor,
            colorGamut: colorGamut,
            sourceMetadata: CaptureSourceMetadata(captureKind: .clipboard),
            nodes: nodes,
            presentation: presentation
        )
        guard let rendered = try? renderer.render(baseImage: base, document: doc, forExport: true) else {
            return nil
        }
        return Self.applyPinTransforms(
            to: rendered,
            quarterTurns: pin.rotationQuarterTurns,
            mirroredHorizontally: pin.mirroredHorizontally,
            mirroredVertically: pin.mirroredVertically
        )
    }

    private static func applyPinTransforms(
        to image: CGImage,
        quarterTurns: Int,
        mirroredHorizontally: Bool,
        mirroredVertically: Bool
    ) -> CGImage {
        let turns = ((quarterTurns % 4) + 4) % 4
        if turns == 0 && !mirroredHorizontally && !mirroredVertically {
            return image
        }
        let swapAxes = turns % 2 != 0
        let outW = swapAxes ? image.height : image.width
        let outH = swapAxes ? image.width : image.height
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: CGFloat(outW) / 2.0, y: CGFloat(outH) / 2.0)
        ctx.scaleBy(
            x: mirroredHorizontally ? -1.0 : 1.0,
            y: mirroredVertically ? -1.0 : 1.0
        )
        ctx.rotate(by: -CGFloat(turns) * .pi / 2.0)
        ctx.draw(
            image,
            in: CGRect(
                x: -CGFloat(image.width) / 2.0,
                y: -CGFloat(image.height) / 2.0,
                width: CGFloat(image.width),
                height: CGFloat(image.height)
            )
        )
        return ctx.makeImage() ?? image
    }

    private static func fetchRemoteCGImage(from url: URL) async -> CGImage? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              data.count <= 25 * 1024 * 1024,
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        if let mime = http.mimeType?.lowercased(), !mime.hasPrefix("image/") && mime != "application/octet-stream" {
            return nil
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    @discardableResult
    private func copyRendered(
        document: AnnotationDocument,
        baseImage: CGImage?,
        asFile: Bool,
        skipQuickAutoSave: Bool = false
    ) -> Bool {
        guard let rendered = try? renderer.render(baseImage: baseImage, document: document, forExport: true) else {
            return false
        }
        updateHistorySidecarIfPresent(document)
        let format = preferencesStore.preferences.autoSave.format
        let filename = renderFilename(for: document)
        if asFile {
            pasteboardService.copyImageAsFile(rendered, filename: filename, format: format, scaleFactor: document.scaleFactor)
        } else {
            pasteboardService.copyImage(rendered, format: format, scaleFactor: document.scaleFactor)
        }
        if preferencesStore.preferences.quickSaveOnCopy && !skipQuickAutoSave {
            autoSaveDocument(document, baseImage: baseImage)
        }
        return true
    }

    private func saveRenderedInteractive(document: AnnotationDocument, baseImage: CGImage?) {
        guard let rendered = try? renderer.render(baseImage: baseImage, document: document, forExport: true),
              let data = try? renderer.encode(
                rendered,
                format: preferencesStore.preferences.autoSave.format,
                quality: preferencesStore.preferences.autoSave.jpegQuality,
                scaleFactor: document.scaleFactor
              ) else {
            return
        }
        updateHistorySidecarIfPresent(document)
        _ = saveService.saveInteractive(data: data, suggestedFilename: renderFilename(for: document))
    }

    private func autoSaveDocument(_ document: AnnotationDocument, baseImage: CGImage?) {
        guard ProFeatureGate.isUnlocked(.autoSaveAndTemplates, state: entitlementState) else { return }
        guard let rendered = try? renderer.render(baseImage: baseImage, document: document, forExport: true),
              let data = try? renderer.encode(
                rendered,
                format: preferencesStore.preferences.autoSave.format,
                quality: preferencesStore.preferences.autoSave.jpegQuality,
                scaleFactor: document.scaleFactor
              ) else {
            return
        }
        _ = try? saveService.saveToAuthorizedDirectory(
            data: data,
            filename: renderFilename(for: document),
            config: preferencesStore.preferences.autoSave,
            onBookmarkRefreshed: { [weak self] refreshed in
                self?.preferencesStore.preferences.autoSave.directoryBookmark = refreshed
            }
        )
    }

    private func renderFilename(for document: AnnotationDocument) -> String {
        let px = document.pixelSize
        return FilenameTemplateRenderer.render(
            template: preferencesStore.preferences.autoSave.filenameTemplate,
            width: px.width,
            height: px.height,
            scaleFactor: document.scaleFactor,
            appName: document.sourceMetadata.ownerBundleID,
            windowTitle: document.sourceMetadata.windowTitle,
            format: preferencesStore.preferences.autoSave.format
        )
    }

    private func runOCR(document: AnnotationDocument, baseImage: CGImage?) {
        guard ProFeatureGate.isUnlocked(.ocrAndQR, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        if let base = baseImage, !document.requiresRenderingForAnalysis {
            runOCR(image: base)
            return
        }
        activeOCRGeneration &+= 1
        let generation = activeOCRGeneration
        hudController.showProgress("Recognizing text…")
        let renderer = self.renderer
        Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                try? renderer.render(baseImage: baseImage, document: document, forExport: false)
            }.value
            guard let self else { return }
            guard let rendered else {
                if self.activeOCRGeneration == generation {
                    self.hudController.showNotice("OCR failed", symbol: "exclamationmark.triangle.fill", tint: StudioTheme.crimson)
                }
                return
            }
            self.executeOCR(image: rendered, generation: generation)
        }
    }

    private func runOCR(image: CGImage) {
        activeOCRGeneration &+= 1
        let generation = activeOCRGeneration
        hudController.showProgress("Recognizing text…")
        executeOCR(image: image, generation: generation)
    }

    private func executeOCR(image: CGImage, generation: UInt64) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await visionAnalyzer.extractText(from: image)
                let hasText = !result.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let text = hasText ? result.fullText : "No text detected."
                if self.activeOCRGeneration == generation {
                    if hasText {
                        self.hudController.showNotice("Copied text", symbol: "checkmark.circle.fill", tint: StudioTheme.emerald)
                    } else {
                        self.hudController.showNotice("No text detected", symbol: "text.viewfinder", tint: StudioTheme.amber)
                    }
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let size = DisplaySize(width: 340, height: 200)
                let pin = PinItem(
                    groupID: pinWorkspace.defaultGroupID,
                    content: .textCard(text: text, fontSize: 13),
                    frame: PointRect(origin: defaultPinOrigin(size: size), size: size)
                )
                dispatchPin(.addPin(pin))
            } catch {
                if self.activeOCRGeneration == generation {
                    self.hudController.showNotice("OCR failed", symbol: "exclamationmark.triangle.fill", tint: StudioTheme.crimson)
                }
            }
        }
    }

    private func runQR(document: AnnotationDocument, baseImage: CGImage?) {
        guard ProFeatureGate.isUnlocked(.ocrAndQR, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        if let base = baseImage, !document.requiresRenderingForAnalysis {
            runQR(image: base)
            return
        }
        let renderer = self.renderer
        Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                try? renderer.render(baseImage: baseImage, document: document, forExport: false)
            }.value
            guard let self, let rendered else { return }
            runQR(image: rendered)
        }
    }

    private func runQR(image: CGImage) {
        Task { [weak self] in
            guard let self, let codes = try? await visionAnalyzer.decodeBarcodes(from: image) else { return }
            let text = codes.isEmpty ? "No QR code or barcode detected." : codes.map(\.payload).joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let size = DisplaySize(width: 340, height: 160)
            let pin = PinItem(
                groupID: pinWorkspace.defaultGroupID,
                content: .textCard(text: text, fontSize: 13),
                frame: PointRect(origin: defaultPinOrigin(size: size), size: size)
            )
            dispatchPin(.addPin(pin))
        }
    }

    private func archiveCaptureToHistory(baseImage: CGImage, document: AnnotationDocument) {
        let renderer = self.renderer
        Task { [weak self] in
            let pngData = await Task.detached(priority: .utility) {
                try? renderer.encode(baseImage, format: .png, quality: 1.0)
            }.value
            guard let self, let pngData else { return }
            _ = try? await historyStore.saveCapture(
                id: document.id,
                imageData: pngData,
                logicalSize: document.logicalSize,
                scaleFactor: document.scaleFactor,
                colorGamut: document.colorGamut,
                ownerBundleID: document.sourceMetadata.ownerBundleID,
                windowTitle: document.sourceMetadata.windowTitle,
                nodes: document.nodes,
                presentation: document.presentation,
                createdAt: document.sourceMetadata.capturedAt
            )
            refreshHistoryList()
        }
    }

    private func updateHistorySidecarIfPresent(_ document: AnnotationDocument) {
        Task { [weak self] in
            guard let self else { return }
            _ = try? await historyStore.updateSidecar(
                id: document.id,
                nodes: document.nodes,
                presentation: document.presentation
            )
            refreshHistoryList()
        }
    }

    private func refreshHistoryList() {
        Task { [weak self] in
            guard let self else { return }
            historyEntries = (try? await historyStore.listEntries()) ?? []
        }
    }

    private func handleCLICommand(_ incoming: IncomingCLICommand) async -> String {
        guard ProFeatureGate.isUnlocked(.cliAndHotCorners, state: entitlementState) else {
            return "ERROR: SuperCapture Pro required for CLI automation"
        }
        guard let command = try? CLICommandParser.parse(incoming.arguments) else {
            return "ERROR: invalid CLI arguments"
        }
        switch command {
        case let .capture(options):
            let post: CaptureOverlayCompletionAction = options.runOCR ? .ocr : (options.scanQR ? .qr : (options.pinResult ? .pin : .copy))
            switch options.target {
            case .interactive:
                if options.delaySeconds > 0 {
                    delayTask?.cancel()
                    delayTask = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(options.delaySeconds))
                        guard !Task.isCancelled else { return }
                        self?.startRegionCapture(mode: .region, postAction: post)
                    }
                } else {
                    startRegionCapture(mode: .region, postAction: post)
                }
                return "OK: interactive capture started"

            case .activeWindow:
                if options.delaySeconds > 0 {
                    try? await Task.sleep(for: .seconds(options.delaySeconds))
                }
                guard let frame = try? await captureEngine.captureWindow(
                    includeCursor: options.includeCursor,
                    includeShadow: false
                ) else {
                    return "ERROR: unable to capture active window"
                }
                return await finalizeCLICapture(image: frame.image, logicalRect: frame.logicalRect, scaleFactor: frame.scaleFactor, colorGamut: frame.colorGamut, kind: .window, options: options)

            case let .region(rect):
                if options.delaySeconds > 0 {
                    try? await Task.sleep(for: .seconds(options.delaySeconds))
                }
                guard let frame = try? await captureEngine.captureDisplay(includeCursor: options.includeCursor) else {
                    return "ERROR: unable to capture display"
                }
                let pxRect = DisplayCoordinateSpace.toPixelRect(rect, relativeTo: frame.logicalRect.origin, scale: frame.scaleFactor)
                let bounds = CGRect(x: 0, y: 0, width: frame.image.width, height: frame.image.height)
                let clamped = pxRect.cgRect.intersection(bounds).integral
                guard !clamped.isEmpty, let cropped = frame.image.cropping(to: clamped) else {
                    return "ERROR: requested region is outside the active display"
                }
                return await finalizeCLICapture(image: cropped, logicalRect: rect, scaleFactor: frame.scaleFactor, colorGamut: frame.colorGamut, kind: .region, options: options)
            }
        case let .whiteboard(transparent):
            openWhiteboard(transparent: transparent)
            return "OK: whiteboard opened"
        case .repeatLastCapture:
            repeatLastCapture()
            return "OK: repeat capture triggered"
        case .openHistory:
            openHistoryWindow()
            return "OK: history opened"
        case .version:
            return "supercapture 1.1.0"
        case .help:
            return "OK"
        }
    }

    private func finalizeCLICapture(
        image: CGImage,
        logicalRect: PointRect,
        scaleFactor: ScaleFactor,
        colorGamut: ColorGamut,
        kind: CaptureKind,
        options: CLICaptureOptions
    ) async -> String {
        var nodes: [AnnotationNode] = []
        if options.autoRedact {
            let regions = (try? await visionAnalyzer.detectSensitiveRegions(in: image)) ?? []
            nodes = SmartRedactor.makeRedactionNodes(from: regions, canvasLogicalSize: logicalRect.size, style: .mosaic, mosaicBlockSize: 12)
        }
        let doc = AnnotationDocument(
            logicalSize: logicalRect.size,
            scaleFactor: scaleFactor,
            colorGamut: colorGamut,
            sourceMetadata: CaptureSourceMetadata(captureKind: kind, sourceRect: logicalRect, includedCursor: options.includeCursor),
            nodes: nodes
        )
        let exportedImage = (try? renderer.render(baseImage: image, document: doc, forExport: true)) ?? image
        var summaryParts: [String] = []
        if options.autoRedact {
            summaryParts.append("redacted=\(nodes.count)")
        }
        if let out = options.outputPath {
            let ext = URL(fileURLWithPath: out).pathExtension.lowercased()
            let format: ExportImageFormat = (ext == "jpg" || ext == "jpeg") ? .jpeg : .png
            guard let data = try? renderer.encode(exportedImage, format: format, quality: preferencesStore.preferences.autoSave.jpegQuality, scaleFactor: scaleFactor) else {
                return "ERROR: failed to encode output image"
            }
            do {
                try data.write(to: URL(fileURLWithPath: out), options: .atomic)
                summaryParts.append("saved=\(out)")
            } catch {
                return "ERROR: failed to write \(out): \(error.localizedDescription)"
            }
        }
        if options.pinResult {
            pinDocument(doc, baseImage: image)
            summaryParts.append("pinned=true")
        }
        if options.runOCR {
            runOCR(image: exportedImage)
            summaryParts.append("ocr=started")
        }
        if options.scanQR {
            runQR(image: exportedImage)
            summaryParts.append("qr=started")
        }
        if options.outputPath == nil && !options.pinResult && !options.runOCR && !options.scanQR {
            _ = copyRendered(document: doc, baseImage: image, asFile: false)
            summaryParts.append("copied=true")
        }
        return "OK: " + summaryParts.joined(separator: " ")
    }

    public func openSettingsWindow() {
        launchAtLoginController.refresh()
        let host = ObservedSettingsHost(
            coordinator: self,
            hotkeyManager: hotkeyManager,
            launchAtLoginController: launchAtLoginController
        )
        settingsWindow = presentUtilityWindow(
            existing: settingsWindow,
            spec: UtilityWindowSpec(
                title: "SuperCapture Settings",
                defaultSize: NSSize(width: 680, height: 500),
                minSize: NSSize(width: 620, height: 440),
                resizable: true,
                fullSizeContent: true,
                transparentTitlebar: false,
                autosaveName: "SuperCapture.SettingsWindow"
            ),
            rootView: host,
            releaseContentOnClose: false,
            onClose: { [weak self] in
                self?.settingsCloseToken &+= 1
                self?.hotkeyManager.setRecordingSuspended(false)
            }
        )
    }

    public func openHistoryWindow() {
        refreshHistoryList()
        let host = ObservedHistoryHost(coordinator: self)
        historyWindow = presentUtilityWindow(
            existing: historyWindow,
            spec: UtilityWindowSpec(
                title: "Capture History",
                defaultSize: NSSize(width: 880, height: 580),
                minSize: NSSize(width: 680, height: 440),
                resizable: true,
                fullSizeContent: true,
                transparentTitlebar: false,
                autosaveName: "SuperCapture.HistoryWindow"
            ),
            rootView: host
        )
    }

    public func triggerRegionCaptureFromUI() {
        startRegionCapture(mode: .region)
    }

    public func reEditHistoryEntry(_ entry: HistoryEntrySummary) {
        guard ProFeatureGate.isUnlocked(.reEditHistory, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        Task { [weak self] in
            guard let self,
                  let data = try? await historyStore.loadOriginalImage(id: entry.id),
                  let sidecar = try? await historyStore.loadSidecar(id: entry.id),
                  let nsImg = NSImage(data: data),
                  let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return
            }
            let doc = AnnotationDocument(
                id: sidecar.id,
                logicalSize: sidecar.logicalSize,
                scaleFactor: sidecar.scaleFactor,
                colorGamut: sidecar.colorGamut,
                sourceMetadata: CaptureSourceMetadata(
                    captureKind: .region,
                    windowTitle: sidecar.windowTitle,
                    ownerBundleID: sidecar.ownerBundleID,
                    capturedAt: sidecar.createdAt
                ),
                nodes: sidecar.nodes,
                presentation: sidecar.presentation
            )
            openAnnotationStudio(baseImage: cgImg, document: doc)
        }
    }

    public func pinHistoryEntry(_ entry: HistoryEntrySummary) {
        Task { [weak self] in
            guard let self,
                  let data = try? await historyStore.loadOriginalImage(id: entry.id),
                  let sidecar = try? await historyStore.loadSidecar(id: entry.id),
                  let nsImg = NSImage(data: data),
                  let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return
            }
            let doc = AnnotationDocument(
                id: sidecar.id,
                logicalSize: sidecar.logicalSize,
                scaleFactor: sidecar.scaleFactor,
                colorGamut: sidecar.colorGamut,
                sourceMetadata: CaptureSourceMetadata(captureKind: .region, capturedAt: sidecar.createdAt),
                nodes: sidecar.nodes,
                presentation: sidecar.presentation
            )
            pinDocument(doc, baseImage: cgImg)
        }
    }

    public func copyHistoryEntry(_ entry: HistoryEntrySummary) {
        Task { [weak self] in
            guard let self,
                  let data = try? await historyStore.loadOriginalImage(id: entry.id),
                  let sidecar = try? await historyStore.loadSidecar(id: entry.id),
                  let nsImg = NSImage(data: data),
                  let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return
            }
            let doc = AnnotationDocument(
                id: sidecar.id,
                logicalSize: sidecar.logicalSize,
                scaleFactor: sidecar.scaleFactor,
                colorGamut: sidecar.colorGamut,
                sourceMetadata: CaptureSourceMetadata(captureKind: .region, capturedAt: sidecar.createdAt),
                nodes: sidecar.nodes,
                presentation: sidecar.presentation
            )
            copyRendered(document: doc, baseImage: cgImg, asFile: false)
        }
    }

    public func openGroupManagerWindow() {
        guard ProFeatureGate.isUnlocked(.pinGroupsAndSolo, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        let host = ObservedGroupManagerHost(coordinator: self)
        groupManagerWindow = presentUtilityWindow(
            existing: groupManagerWindow,
            spec: UtilityWindowSpec(
                title: "Pin Groups & Workspace",
                defaultSize: NSSize(width: 720, height: 500),
                minSize: NSSize(width: 580, height: 420),
                resizable: true,
                fullSizeContent: true,
                transparentTitlebar: false,
                autosaveName: "SuperCapture.PinGroupsWindow"
            ),
            rootView: host
        )
    }

    public func openJoinWhiteboardWindow() {
        let view = JoinWhiteboardSheetView(
            session: whiteboardCollaboration,
            onDismiss: { [weak self] in
                self?.whiteboardCollaboration.stopDiscoveryIfNeeded()
                self?.joinWhiteboardWindow?.close()
            }
        )
        joinWhiteboardWindow = presentUtilityWindow(
            existing: joinWhiteboardWindow,
            spec: UtilityWindowSpec(
                title: "Join Shared Whiteboard",
                defaultSize: NSSize(width: 380, height: 420),
                minSize: NSSize(width: 360, height: 380),
                resizable: false,
                fullSizeContent: true,
                transparentTitlebar: true,
                autosaveName: nil
            ),
            rootView: view,
            onClose: { [weak self] in
                self?.whiteboardCollaboration.stopDiscoveryIfNeeded()
                self?.joinWhiteboardWindow = nil
            }
        )
    }

    public func openPermissionsWindow() {
        let canRelaunch = capabilityProvider.channel == .direct
        let relaunchAction: (@MainActor () -> Void)? = canRelaunch ? { @MainActor [weak self] in
            self?.relaunchDirectApp()
            return
        } : nil
        let view = PermissionsGuideView(
            channel: capabilityProvider.channel,
            accessibilityStatusProvider: { [weak self] in
                self?.capabilityProvider.isAccessibilityGranted ?? false
            },
            onRequestAccessibilityPrompt: { [weak self] in
                self?.capabilityProvider.requestAccessibilityPrompt()
            },
            onSidecarModeChanged: { [weak self] active in
                self?.setPermissionsSidecarFloating(active)
            },
            onRelaunchRequested: relaunchAction,
            onDismiss: { [weak self] in
                self?.permissionsWindow?.close()
            }
        )
        permissionsWindow = presentUtilityWindow(
            existing: permissionsWindow,
            spec: UtilityWindowSpec(
                title: "System Permissions",
                defaultSize: NSSize(width: 488, height: 540),
                minSize: NSSize(width: 488, height: 340),
                resizable: false,
                fullSizeContent: true,
                transparentTitlebar: true,
                autosaveName: nil
            ),
            rootView: view,
            onClose: { [weak self] in
                self?.setPermissionsSidecarFloating(false)
                self?.permissionsWindow = nil
            }
        )
    }

    private func setPermissionsSidecarFloating(_ active: Bool) {
        guard let window = permissionsWindow else { return }
        window.level = active ? .floating : .normal
        window.collectionBehavior = active
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.moveToActiveSpace]
        if active, let visible = NSScreen.main?.visibleFrame {
            let sidecarX = min(visible.maxX - window.frame.width - 28, max(visible.minX + 28, visible.maxX - window.frame.width - 36))
            let sidecarY = max(visible.minY + 40, visible.midY - window.frame.height / 2)
            window.setFrameOrigin(NSPoint(x: sidecarX, y: sidecarY))
            window.orderFrontRegardless()
        }
    }

    private func relaunchDirectApp() {
        capabilityProvider.stopCLIAutomationServer()
        let bundleURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }

    public func openPaywallWindow() {
        let host = ObservedPaywallHost(coordinator: self)
        paywallWindow = presentUtilityWindow(
            existing: paywallWindow,
            spec: UtilityWindowSpec(
                title: "SuperCapture Pro",
                defaultSize: NSSize(width: 512, height: 590),
                minSize: NSSize(width: 512, height: 560),
                resizable: false,
                fullSizeContent: true,
                transparentTitlebar: true,
                autosaveName: nil
            ),
            rootView: host
        )
    }

    public func handleSelectAutoSaveFolder() {
        guard let picked = saveService.chooseAutoSaveDirectory() else { return }
        preferencesStore.preferences.autoSave.directoryBookmark = picked.bookmark
        preferencesStore.preferences.autoSave.fallbackDirectoryPath = picked.url.path
    }

    public func handleExportPalette() {
        guard ProFeatureGate.isUnlocked(.customPalettes, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        guard let data = try? preferencesStore.preferences.palette.exportJSON() else { return }
        _ = saveService.saveInteractive(data: data, suggestedFilename: "SuperCapture-Palette.json")
    }

    public func handleImportPalette() {
        guard ProFeatureGate.isUnlocked(.customPalettes, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK,
           let url = panel.url,
           let data = try? Data(contentsOf: url),
           let imported = try? ColorPalette.importJSON(data) {
            preferencesStore.preferences.palette = imported
        }
    }

    public func handlePurgeHistory() {
        Task { [weak self] in
            try? await self?.historyStore.purgeAll()
            self?.refreshHistoryList()
        }
    }

    public func handleDeleteHistoryEntry(_ id: UUID) {
        Task { [weak self] in
            _ = try? await self?.historyStore.deleteEntry(id: id)
            self?.refreshHistoryList()
        }
    }

    public func handleHistoryOCR(_ entry: HistoryEntrySummary) {
        guard ProFeatureGate.isUnlocked(.ocrAndQR, state: entitlementState) else {
            openPaywallWindow()
            return
        }
        Task { [weak self] in
            guard let self,
                  let data = try? await self.historyStore.loadOriginalImage(id: entry.id),
                  let nsImg = NSImage(data: data),
                  let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            self.runOCR(image: cgImg)
        }
    }

    public func loadHistoryThumbnail(id: UUID) async -> NSImage? {
        guard let data = try? await historyStore.loadOriginalImage(id: id) else { return nil }
        let cgThumb: CGImage? = await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 560
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
        guard let cgThumb else { return NSImage(data: data) }
        return NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
    }

    public func dispatchPinAction(_ action: PinWorkspaceAction) {
        dispatchPin(action)
    }

    public func purchasePlan(_ productID: SubscriptionProductID) async -> (ok: Bool, message: String?) {
        guard capabilityProvider.channel == .macAppStore else {
            return (false, "StoreKit purchases are only available in the Mac App Store edition.")
        }
        do {
            let outcome = try await entitlementService.purchase(productID)
            switch outcome {
            case let .purchased(newState):
                entitlementState = newState
                return (true, "SuperCapture Pro unlocked.")
            case .userCancelled:
                return (false, nil)
            case .pending:
                return (true, "Purchase is pending approval.")
            case .unverified:
                return (false, "Purchase transaction could not be verified.")
            case .productNotFound:
                return (false, "Product is currently unavailable on the App Store.")
            }
        } catch {
            return (false, error.localizedDescription)
        }
    }

    public func restoreStoreKitPurchases() async -> (ok: Bool, message: String?) {
        guard capabilityProvider.channel == .macAppStore else {
            return (false, "Restore is only available in the Mac App Store edition.")
        }
        do {
            let refreshed = try await entitlementService.restorePurchases()
            entitlementState = refreshed
            if refreshed.isProUnlocked {
                return (true, "Purchases restored. SuperCapture Pro is active.")
            }
            return (false, "No active Pro purchases found on this Apple Account.")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    public func refreshStoreKitEntitlements() async {
        entitlementState = await entitlementService.refreshEntitlements()
    }

    public func handleRedeemedStoreKitTransaction(_ verification: VerificationResult<StoreKit.Transaction>) async -> Bool {
        guard let refreshed = await entitlementService.finishAndRefresh(verification: verification) else {
            return false
        }
        entitlementState = refreshed
        return true
    }

    public func activateDirectLicenseKey(_ key: String) -> Bool {
        guard Self.isValidDirectLicenseKey(key) else { return false }
        UserDefaults.standard.set(key.trimmingCharacters(in: .whitespacesAndNewlines), forKey: directLicenseDefaultsKey)
        let snap = EntitlementSnapshot(originalPurchaseDate: Date(), directLicenseKeyValid: true)
        entitlementState = EntitlementEvaluator.evaluate(snapshot: snap)
        return true
    }

    public func dismissPaywall() {
        paywallWindow?.close()
    }

    private struct UtilityWindowSpec {
        let title: String
        let defaultSize: NSSize
        let minSize: NSSize
        let resizable: Bool
        let fullSizeContent: Bool
        let transparentTitlebar: Bool
        let autosaveName: String?
    }

    private func presentUtilityWindow<V: View>(
        existing: NSWindow?,
        spec: UtilityWindowSpec,
        rootView: V,
        releaseContentOnClose: Bool = true,
        onClose: (@MainActor () -> Void)? = nil
    ) -> NSWindow {
        if let existing {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return existing
        }
        var styleMask: NSWindow.StyleMask = [.titled, .closable]
        if spec.resizable {
            styleMask.insert([.miniaturizable, .resizable])
        }
        if spec.fullSizeContent {
            styleMask.insert(.fullSizeContentView)
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: spec.defaultSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.title = spec.title
        window.minSize = spec.minSize
        window.backgroundColor = .windowBackgroundColor
        window.toolbarStyle = .unified
        if spec.transparentTitlebar {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
        }
        let hostingController = NSHostingController(rootView: rootView)
        if !spec.resizable {
            hostingController.sizingOptions = [.intrinsicContentSize]
        }
        window.contentViewController = hostingController
        if !spec.resizable {
            let fitting = hostingController.view.fittingSize
            window.setContentSize(NSSize(width: spec.defaultSize.width, height: max(spec.minSize.height, fitting.height)))
        }
        window.center()
        if let autosaveName = spec.autosaveName, window.setFrameAutosaveName(autosaveName) {
            if window.frame.width < spec.minSize.width || window.frame.height < spec.minSize.height {
                window.setContentSize(spec.defaultSize)
                window.center()
            }
        }
        if onClose != nil || releaseContentOnClose {
            let windowID = ObjectIdentifier(window)
            let delegate = UtilityWindowCloseDelegate { [weak self, weak window] in
                if releaseContentOnClose {
                    self?.utilityWindowDelegates.removeValue(forKey: windowID)
                    window?.contentViewController = nil
                    if let window {
                        if self?.historyWindow === window { self?.historyWindow = nil }
                        if self?.groupManagerWindow === window { self?.groupManagerWindow = nil }
                        if self?.paywallWindow === window { self?.paywallWindow = nil }
                        if self?.permissionsWindow === window { self?.permissionsWindow = nil }
                        if self?.joinWhiteboardWindow === window { self?.joinWhiteboardWindow = nil }
                    }
                }
                onClose?()
            }
            utilityWindowDelegates[windowID] = delegate
            window.delegate = delegate
        }
        window.isReleasedWhenClosed = false
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    private static func isValidDirectLicenseKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.hasPrefix("SC-PRO-") && trimmed.count >= 15
    }

    public func runSelfTest() async -> Int32 {
        let channel = capabilityProvider.channel
        let expectedSandbox = (channel == .macAppStore)
        let sandboxFlag = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

        let size = DisplaySize(width: 400, height: 240)
        var doc = AnnotationDocument(
            logicalSize: size,
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: CaptureSourceMetadata(captureKind: .whiteboard, sourceRect: PointRect(origin: .zero, size: size)),
            presentation: CanvasPresentation(
                cornerRadius: 16,
                shadow: ShadowSpec(isEnabled: true),
                whiteboardMode: .opaque(.studioObsidian)
            )
        )
        doc.nodes.append(AnnotationNode(geometry: .arrow(
            start: DisplayPoint(x: 40, y: 120),
            end: DisplayPoint(x: 340, y: 120),
            headStyle: .bidirectionalFilled,
            style: StrokeStyleSpec(color: .studioCobalt, sizeIndex: 3, pattern: .defaultDashed)
        )))
        doc.nodes.append(AnnotationNode(geometry: .counter(
            center: DisplayPoint(x: 190, y: 80),
            number: 1,
            radius: 16,
            fillColor: .studioAmber,
            textColor: .studioObsidian
        )))

        guard let rendered = try? renderer.render(baseImage: nil, document: doc, forExport: true),
              let pngData = try? renderer.encode(rendered, format: .png, quality: 1.0),
              !pngData.isEmpty else {
            fputs("SELF-TEST FAIL: CanvasRenderer failed to render/encode PNG\n", stderr)
            return 1
        }

        let qrFilter = CIFilter(name: "CIQRCodeGenerator")!
        qrFilter.setValue("https://kaylaoneal.github.io/SuperCapture/".data(using: .utf8), forKey: "inputMessage")
        let scaledQR = qrFilter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let ciCtx = CIContext()
        guard let qrCG = ciCtx.createCGImage(scaledQR, from: scaledQR.extent),
              let barcodes = try? await visionAnalyzer.decodeBarcodes(from: qrCG),
              barcodes.contains(where: { $0.payload == "https://kaylaoneal.github.io/SuperCapture/" }) else {
            fputs("SELF-TEST FAIL: VisionAnalyzer failed QR round-trip\n", stderr)
            return 1
        }

        let pin = PinItem(
            groupID: pinWorkspace.defaultGroupID,
            content: .colorCard(color: .studioCobalt, label: "SelfTest"),
            frame: PointRect(x: 60, y: 60, width: 220, height: 140)
        )
        dispatchPin(.addPin(pin))
        guard pinWorkspace.pins.count == 1 else {
            fputs("SELF-TEST FAIL: PinWorkspace failed adding pin\n", stderr)
            return 1
        }
        pinnedWindowController.closeAll()

        var failures: [String] = []
        failures.append(contentsOf: PinnedWindowController.runRuntimeSelfTest(renderer: renderer))

        let suiteName = "io.github.kaylaoneal.SuperCapture.selftest.\(UUID().uuidString)"
        let ephemeralDefaults = UserDefaults(suiteName: suiteName) ?? UserDefaults()
        defer {
            ephemeralDefaults.removePersistentDomain(forName: suiteName)
        }
        let ephemeralStore = PreferencesStore(defaults: ephemeralDefaults)
        let ephemeralCoordinator = AppCoordinator(
            capabilityProvider: SelfTestCapabilityProvider(channel: channel),
            preferencesStore: ephemeralStore
        )
        defer {
            ephemeralCoordinator.shutdown()
        }
        ephemeralCoordinator.bindPreferences()
        ephemeralCoordinator.reapplyHotkeysAndAutomation(using: ephemeralStore.preferences)

        let customCombo = KeyCombo(
            keyCode: 40,
            modifiers: CarbonModifierFlags([.option, .command]).rawValue,
            displayLabel: "⌥⌘K"
        )
        ephemeralStore.preferences.hotkeys[.captureRegion] = customCombo
        let observedAfterAssign = ephemeralCoordinator.hotkeyManager.activeConfiguredHotkeys[.captureRegion]
        if observedAfterAssign != customCombo {
            failures.append("Hotkey update lag: expected \(customCombo.displayLabel), got \(observedAfterAssign?.displayLabel ?? "nil")")
        }

        ephemeralStore.preferences.hotkeys.removeValue(forKey: .captureRegion)
        if let residual = ephemeralCoordinator.hotkeyManager.activeConfiguredHotkeys[.captureRegion] {
            failures.append("Hotkey clear lag: expected nil, got \(residual.displayLabel)")
        }

        ephemeralStore.preferences.trayMouseBindings = TrayMouseBindings(
            leftClick: .captureRegion,
            rightClick: .captureRegion,
            middleClick: .captureRegion,
            optionLeftClick: .captureRegion
        )
        if !ephemeralStore.preferences.trayMouseBindings.hasMenuAccess {
            failures.append("TrayMouseBindings normalization failed: menu is unreachable (\(ephemeralStore.preferences.trayMouseBindings))")
        }

        let cliSocketOwnershipStatus: String
        #if DISTRIBUTION_DIRECT
        cliSocketOwnershipStatus = "true"
        let tmpSocketPath = "/tmp/supercapture-selftest-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(8)).sock"
        defer {
            unlink(tmpSocketPath)
        }
        let providerA = DirectCapabilityProvider(cliSocketPath: tmpSocketPath)
        let providerB = DirectCapabilityProvider(cliSocketPath: tmpSocketPath)
        providerA.startCLIAutomationServer { _ in "OK: A" }
        providerA.stopCLIAutomationServer()
        providerB.startCLIAutomationServer { _ in "OK: B" }
        providerA.stopCLIAutomationServer()
        if !FileManager.default.fileExists(atPath: tmpSocketPath) {
            failures.append("Direct CLI socket clobbered by stale providerA.stopCLIAutomationServer() at \(tmpSocketPath)")
        }
        providerB.stopCLIAutomationServer()
        if FileManager.default.fileExists(atPath: tmpSocketPath) {
            failures.append("Direct CLI socket was not removed by owning providerB.stopCLIAutomationServer() at \(tmpSocketPath)")
        }
        #else
        cliSocketOwnershipStatus = "na"
        #endif

        if !failures.isEmpty {
            for failure in failures {
                fputs("SELF-TEST FAIL: \(failure)\n", stderr)
            }
            return 1
        }

        launchAtLoginController.refresh()
        let loginItemStatus = launchAtLoginController.status
        let expectedAX = DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: channel)
        let expectedCLI = DistributionPolicy.isSupported(.cliAutomation, in: channel)
        print("SELF-TEST PASS [\(channel.displayName)] sandboxExpected=\(expectedSandbox) sandboxContainerActive=\(sandboxFlag) rendered=\(rendered.width)x\(rendered.height) pngBytes=\(pngData.count) qrDecoded=true pinInteraction=true hotkeysSync=true trayNormalized=true cliSocketOwnership=\(cliSocketOwnershipStatus) axSupported=\(expectedAX) cliSupported=\(expectedCLI) loginItemStatus=\(loginItemStatus)")
        return 0
    }
}

@MainActor
private final class SelfTestCapabilityProvider: DistributionCapabilityProvider {
    let channel: DistributionChannel
    var isAccessibilityGranted: Bool { false }

    init(channel: DistributionChannel) {
        self.channel = channel
    }

    func requestAccessibilityPrompt() {}
    func detectElementHierarchy(at screenPoint: DisplayPoint) -> [DetectedElementBounds] { [] }
    func startHotCornerMonitoring(
        bindings: [HotCornerPosition: HotCornerAction],
        onTrigger: @escaping @MainActor (HotCornerAction) -> Void
    ) {}
    func stopHotCornerMonitoring() {}
    func startCLIAutomationServer(onCommand: @escaping @MainActor (IncomingCLICommand) async -> String) {}
    func stopCLIAutomationServer() {}
}

private struct ObservedSettingsHost: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var hotkeyManager: CarbonHotkeyManager
    @ObservedObject var launchAtLoginController: LaunchAtLoginController

    var body: some View {
        SettingsView(
            store: coordinator.preferencesStore,
            channel: coordinator.capabilityProvider.channel,
            entitlementState: coordinator.entitlementState,
            failedHotkeyActions: hotkeyManager.failedRegistrations,
            launchAtLoginStatus: launchAtLoginController.status,
            launchAtLoginError: launchAtLoginController.lastErrorMessage,
            settingsCloseToken: coordinator.settingsCloseToken,
            onSelectAutoSaveFolder: { coordinator.handleSelectAutoSaveFolder() },
            onExportPalette: { coordinator.handleExportPalette() },
            onImportPalette: { coordinator.handleImportPalette() },
            onOpenPermissions: { coordinator.openPermissionsWindow() },
            onOpenPaywall: { coordinator.openPaywallWindow() },
            onPurgeHistory: { coordinator.handlePurgeHistory() },
            onHotkeyRecordingChanged: { suspended in
                hotkeyManager.setRecordingSuspended(suspended)
            },
            onToggleLaunchAtLogin: { enabled in
                launchAtLoginController.setEnabled(enabled)
            },
            onOpenLoginItemsSettings: {
                launchAtLoginController.openSystemSettingsLoginItems()
            },
            onRefreshLaunchAtLogin: {
                launchAtLoginController.refresh()
            }
        )
    }
}

private struct ObservedHistoryHost: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        HistoryBrowserView(
            entries: coordinator.historyEntries,
            loadThumbnail: { id in await coordinator.loadHistoryThumbnail(id: id) },
            onReEdit: { entry in coordinator.reEditHistoryEntry(entry) },
            onPin: { entry in coordinator.pinHistoryEntry(entry) },
            onCopy: { entry in coordinator.copyHistoryEntry(entry) },
            onOCR: { entry in coordinator.handleHistoryOCR(entry) },
            onDelete: { id in coordinator.handleDeleteHistoryEntry(id) },
            onPurgeAll: { coordinator.handlePurgeHistory() },
            onCaptureNew: { coordinator.triggerRegionCaptureFromUI() },
            captureShortcutLabel: coordinator.preferencesStore.preferences.hotkeys[.captureRegion]?.displayLabel
        )
    }
}

private struct ObservedGroupManagerHost: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        PinGroupManagerView(
            state: coordinator.pinWorkspace,
            onDispatch: { action in coordinator.dispatchPinAction(action) },
            onOpenNewColorCard: { coordinator.addEditableColorCard(color: .studioAmber, label: "Focus Amber") }
        )
    }
}

private struct ObservedPaywallHost: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        PaywallView(
            channel: coordinator.capabilityProvider.channel,
            state: coordinator.entitlementState,
            onPurchaseYearly: { await coordinator.purchasePlan(.yearly) },
            onPurchaseLifetime: { await coordinator.purchasePlan(.lifetime) },
            onRestorePurchases: { await coordinator.restoreStoreKitPurchases() },
            onRefreshEntitlements: { await coordinator.refreshStoreKitEntitlements() },
            onHandleRedeemedTransaction: { verification in
                await coordinator.handleRedeemedStoreKitTransaction(verification)
            },
            onActivateDirectLicense: coordinator.capabilityProvider.channel == .direct
                ? { key in coordinator.activateDirectLicenseKey(key) }
                : nil,
            onDismiss: { coordinator.dismissPaywall() }
        )
    }
}

@MainActor
private final class UtilityWindowCloseDelegate: NSObject, NSWindowDelegate {
    private let onClosed: @MainActor () -> Void

    init(onClosed: @escaping @MainActor () -> Void) {
        self.onClosed = onClosed
    }

    func windowWillClose(_ notification: Notification) {
        onClosed()
    }
}

