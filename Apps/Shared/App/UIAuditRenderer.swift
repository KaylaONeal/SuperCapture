#if DEBUG
import AppKit
import CoreGraphics
import Foundation
import SuperCaptureCore
import SwiftUI

@MainActor
enum UIAuditRenderer {
    static func renderAll(coordinator: AppCoordinator, outputDirectory: URL) async -> Int32 {
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        } catch {
            fputs("UI-AUDIT FAIL: unable to create output directory: \(error)\n", stderr)
            return 1
        }

        // Briefly promote to regular app so WindowServer grants true key-window active styling
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let sampleImages = makeSampleThumbnails(renderer: coordinator.renderer)
        let now = Date()
        let historyEntries: [HistoryEntrySummary] = [
            HistoryEntrySummary(
                id: sampleImages[0].id,
                createdAt: now.addingTimeInterval(-180),
                logicalSize: DisplaySize(width: 1280, height: 780),
                scaleFactor: .retina2x,
                colorGamut: .displayP3,
                ownerBundleID: "com.apple.dt.Xcode",
                windowTitle: "AnnotationCanvasView.swift — SuperCapture",
                annotationCount: 4,
                imageFilename: "sample0.png",
                documentFilename: "sample0.json"
            ),
            HistoryEntrySummary(
                id: sampleImages[1].id,
                createdAt: now.addingTimeInterval(-2400),
                logicalSize: DisplaySize(width: 960, height: 600),
                scaleFactor: .retina2x,
                colorGamut: .displayP3,
                ownerBundleID: "com.apple.Safari",
                windowTitle: "Apple Human Interface Guidelines — Liquid Glass",
                annotationCount: 0,
                imageFilename: "sample1.png",
                documentFilename: "sample1.json"
            ),
            HistoryEntrySummary(
                id: sampleImages[2].id,
                createdAt: now.addingTimeInterval(-7200),
                logicalSize: DisplaySize(width: 640, height: 420),
                scaleFactor: .retina2x,
                colorGamut: .sRGB,
                ownerBundleID: "com.apple.Terminal",
                windowTitle: "verify_build.sh — zsh",
                annotationCount: 2,
                imageFilename: "sample2.png",
                documentFilename: "sample2.json"
            ),
            HistoryEntrySummary(
                id: sampleImages[3].id,
                createdAt: now.addingTimeInterval(-95_000),
                logicalSize: DisplaySize(width: 1440, height: 900),
                scaleFactor: .retina2x,
                colorGamut: .displayP3,
                ownerBundleID: "com.figma.Desktop",
                windowTitle: "Design Tokens & Optical Grid",
                annotationCount: 1,
                imageFilename: "sample3.png",
                documentFilename: "sample3.json"
            )
        ]
        let thumbMap = Dictionary(uniqueKeysWithValues: sampleImages.map { ($0.id, $0.image) })

        var pinState = PinWorkspaceState()
        PinWorkspaceReducer.reduce(&pinState, action: .createGroup(name: "Design Review", accentHex: "#F59E0B"))
        let createdGroupID = pinState.groups.last?.id ?? pinState.defaultGroupID
        let pin1 = PinItem(
            groupID: pinState.defaultGroupID,
            content: .colorCard(color: .studioCobalt, label: "Viewfinder Cobalt"),
            frame: PointRect(x: 100, y: 100, width: 240, height: 150)
        )
        let pin2 = PinItem(
            groupID: createdGroupID,
            content: .textCard(text: "Verify Display P3 accent contrast & hairline alignment across floating reference cards.", fontSize: 13),
            frame: PointRect(x: 140, y: 140, width: 320, height: 180),
            opacity: 0.85
        )
        let pin3 = PinItem(
            groupID: createdGroupID,
            content: .image(
                imageData: Data(),
                logicalSize: DisplaySize(width: 1280, height: 780),
                scaleFactor: .retina2x,
                colorGamut: .displayP3,
                nodes: [
                    AnnotationNode(geometry: .counter(
                        center: DisplayPoint(x: 80, y: 80),
                        number: 1,
                        radius: 14,
                        fillColor: .studioAmber,
                        textColor: .studioObsidian
                    ))
                ],
                presentation: CanvasPresentation()
            ),
            frame: PointRect(x: 180, y: 180, width: 480, height: 300),
            isClickThrough: true
        )
        PinWorkspaceReducer.reduce(&pinState, action: .addPin(pin1))
        PinWorkspaceReducer.reduce(&pinState, action: .addPin(pin2))
        PinWorkspaceReducer.reduce(&pinState, action: .addPin(pin3))
        PinWorkspaceReducer.reduce(&pinState, action: .selectPins([pin1.id, pin2.id]))

        let studioDoc = makeSampleStudioDocument()
        let studioBaseImage = makeCleanStudioBaseImage(renderer: coordinator.renderer)

        let appearances: [(String, NSAppearance.Name)] = [
            ("light", .aqua),
            ("dark", .darkAqua)
        ]

        for (modeLabel, appearanceName) in appearances {
            let appearance = NSAppearance(named: appearanceName)
            NSApp.appearance = appearance

            let settingsView = SettingsView(
                store: coordinator.preferencesStore,
                channel: coordinator.capabilityProvider.channel,
                entitlementState: .trialActive(daysRemaining: 11, expiresAt: now.addingTimeInterval(11 * 86_400)),
                initialSection: .general,
                launchAtLoginStatus: .enabled,
                onSelectAutoSaveFolder: {},
                onExportPalette: {},
                onImportPalette: {},
                onOpenPermissions: {},
                onOpenPaywall: {},
                onPurgeHistory: {}
            )
            await renderSnapshot(
                view: settingsView,
                title: "SuperCapture Settings",
                size: NSSize(width: 680, height: 500),
                resizable: true,
                transparentTitlebar: false,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("01-settings-\(modeLabel).png")
            )

            let settingsHotkeysView = SettingsView(
                store: coordinator.preferencesStore,
                channel: coordinator.capabilityProvider.channel,
                entitlementState: .trialActive(daysRemaining: 11, expiresAt: now.addingTimeInterval(11 * 86_400)),
                initialSection: .hotkeys,
                onSelectAutoSaveFolder: {},
                onExportPalette: {},
                onImportPalette: {},
                onOpenPermissions: {},
                onOpenPaywall: {},
                onPurgeHistory: {}
            )
            await renderSnapshot(
                view: settingsHotkeysView,
                title: "SuperCapture Settings",
                size: NSSize(width: 680, height: 690),
                resizable: true,
                transparentTitlebar: false,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("01b-settings-hotkeys-\(modeLabel).png")
            )

            // 2. Capture History (populated)
            let historyView = HistoryBrowserView(
                entries: historyEntries,
                loadThumbnail: { id in thumbMap[id] },
                onReEdit: { _ in },
                onPin: { _ in },
                onCopy: { _ in },
                onOCR: { _ in },
                onDelete: { _ in },
                onPurgeAll: {},
                onCaptureNew: {}
            )
            await renderSnapshot(
                view: historyView,
                title: "Capture History",
                size: NSSize(width: 880, height: 580),
                resizable: true,
                transparentTitlebar: false,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("02-history-\(modeLabel).png")
            )

            // 3. Pin Groups & Workspace
            let pinManagerView = PinGroupManagerView(
                state: pinState,
                onDispatch: { _ in },
                onOpenNewColorCard: {}
            )
            await renderSnapshot(
                view: pinManagerView,
                title: "Pin Groups & Workspace",
                size: NSSize(width: 720, height: 500),
                resizable: true,
                transparentTitlebar: false,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("03-pingroups-\(modeLabel).png")
            )

            // 4. Permissions Guide (granted)
            let permissionsView = PermissionsGuideView(
                channel: coordinator.capabilityProvider.channel,
                accessibilityStatusProvider: { true },
                onDismiss: {}
            )
            await renderSnapshot(
                view: permissionsView,
                title: "System Permissions",
                size: NSSize(width: 488, height: 320),
                resizable: false,
                transparentTitlebar: true,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("04-permissions-\(modeLabel).png")
            )

            // 4b. Permissions Guide (Rex-style active drag-drop sidecar)
            let permissionsDragGuideView = PermissionsGuideView(
                channel: coordinator.capabilityProvider.channel,
                screenCaptureStatusProvider: { false },
                accessibilityStatusProvider: { false },
                forcedGuide: .screenRecording,
                enableLivePolling: false,
                onDismiss: {}
            )
            await renderSnapshot(
                view: permissionsDragGuideView,
                title: "System Permissions",
                size: NSSize(width: 488, height: 520),
                resizable: false,
                transparentTitlebar: true,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("04b-permissions-drag-guide-\(modeLabel).png")
            )

            // 5. Paywall
            let paywallView = PaywallView(
                channel: coordinator.capabilityProvider.channel,
                state: .trialActive(daysRemaining: 11, expiresAt: now.addingTimeInterval(11 * 86_400)),
                onPurchaseYearly: { (true, nil) },
                onPurchaseLifetime: { (true, nil) },
                onRestorePurchases: { (true, nil) },
                onActivateDirectLicense: { _ in true },
                onDismiss: {}
            )
            await renderSnapshot(
                view: paywallView,
                title: "SuperCapture Pro",
                size: NSSize(width: 512, height: 550),
                resizable: false,
                transparentTitlebar: true,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("05-paywall-\(modeLabel).png")
            )
        }

        // 6. Annotation Studio (darkroom)
        let darkAppearance = NSAppearance(named: .darkAqua)
        NSApp.appearance = darkAppearance
        let studioView = AnnotationStudioView(
            baseImage: studioBaseImage,
            initialDocument: studioDoc,
            palette: .constant(ColorPalette()),
            sendToAppBundleIDs: ["com.apple.Preview"],
            actions: AnnotationActions(
                onPin: { _, _ in },
                onCopy: { _, _ in },
                onCopyAsFile: { _, _ in },
                onSave: { _, _ in },
                onQuickSave: { _, _ in },
                onShare: { _, _, _ in },
                onSendToApp: { _, _, _ in },
                onExtractOCR: { _, _ in },
                onDecodeQR: { _, _ in },
                onRefreshSource: { _ in },
                onClose: {}
            ),
            renderer: coordinator.renderer
        )
        await renderSnapshot(
            view: studioView,
            title: "Annotation Studio",
            size: NSSize(width: 960, height: 640),
            resizable: true,
            transparentTitlebar: true,
            darkroomWindow: true,
            appearance: darkAppearance,
            to: outputDirectory.appendingPathComponent("06-annotation-studio.png")
        )

        // 7. Narrow History width check (minWidth 680x440)
        NSApp.appearance = NSAppearance(named: .aqua)
        let narrowHistoryView = HistoryBrowserView(
            entries: historyEntries,
            loadThumbnail: { id in thumbMap[id] },
            onReEdit: { _ in },
            onPin: { _ in },
            onCopy: { _ in },
            onOCR: { _ in },
            onDelete: { _ in },
            onPurgeAll: {},
            onCaptureNew: {}
        )
        await renderSnapshot(
            view: narrowHistoryView,
            title: "Capture History",
            size: NSSize(width: 680, height: 440),
            resizable: true,
            transparentTitlebar: false,
            appearance: NSAppearance(named: .aqua),
            to: outputDirectory.appendingPathComponent("07-history-narrow-light.png")
        )

        // 8. Empty History Dark Mode
        NSApp.appearance = darkAppearance
        let emptyHistoryView = HistoryBrowserView(
            entries: [],
            loadThumbnail: { _ in nil },
            onReEdit: { _ in },
            onPin: { _ in },
            onCopy: { _ in },
            onOCR: { _ in },
            onDelete: { _ in },
            onPurgeAll: {},
            onCaptureNew: {}
        )
        await renderSnapshot(
            view: emptyHistoryView,
            title: "Capture History",
            size: NSSize(width: 720, height: 460),
            resizable: true,
            transparentTitlebar: false,
            appearance: darkAppearance,
            to: outputDirectory.appendingPathComponent("08-history-empty-dark.png")
        )

        NSApp.appearance = darkAppearance
        let captureBarPreview = CaptureOverlayBarAuditPreview(defaultAction: .copy)
        await renderSnapshot(
            view: captureBarPreview,
            title: "Capture Selection Action Bar",
            size: NSSize(width: 960, height: 580),
            resizable: true,
            transparentTitlebar: true,
            darkroomWindow: true,
            appearance: darkAppearance,
            to: outputDirectory.appendingPathComponent("09-capture-snipaste-bar.png")
        )

        let captureInlinePreview = CaptureOverlayInlineAuditPreview(renderer: coordinator.renderer)
        await renderSnapshot(
            view: captureInlinePreview,
            title: "Capture Inline Annotation",
            size: NSSize(width: 960, height: 580),
            resizable: true,
            transparentTitlebar: true,
            darkroomWindow: true,
            appearance: darkAppearance,
            to: outputDirectory.appendingPathComponent("09b-capture-inline-annotate.png")
        )

        // 10. Collaborative Whiteboard Studio (with live PIN badge & remote cursors)
        var whiteboardDoc = makeSampleStudioDocument()
        whiteboardDoc.sourceMetadata = CaptureSourceMetadata(
            captureKind: .whiteboard,
            windowTitle: "Design Review Whiteboard",
            sourceRect: PointRect(origin: .zero, size: whiteboardDoc.logicalSize)
        )
        whiteboardDoc.presentation = CanvasPresentation(
            cornerRadius: 12,
            shadow: ShadowSpec(isEnabled: false),
            whiteboardMode: .opaque(.studioAlabaster)
        )
        let previewHostingSession = WhiteboardCollaborationSession.makeAuditPreviewHostingSession(document: whiteboardDoc)
        let whiteboardStudioView = AnnotationStudioView(
            baseImage: nil,
            initialDocument: whiteboardDoc,
            initialTool: .arrow,
            collaborationSession: previewHostingSession,
            palette: .constant(ColorPalette()),
            sendToAppBundleIDs: ["com.apple.Preview"],
            actions: AnnotationActions(
                onPin: { _, _ in },
                onCopy: { _, _ in },
                onCopyAsFile: { _, _ in },
                onSave: { _, _ in },
                onQuickSave: { _, _ in },
                onShare: { _, _, _ in },
                onSendToApp: { _, _, _ in },
                onExtractOCR: { _, _ in },
                onDecodeQR: { _, _ in },
                onRefreshSource: { _ in },
                onClose: {}
            ),
            renderer: coordinator.renderer
        )
        await renderSnapshot(
            view: whiteboardStudioView,
            title: "Collaborative Whiteboard",
            size: NSSize(width: 960, height: 640),
            resizable: true,
            transparentTitlebar: true,
            darkroomWindow: true,
            appearance: darkAppearance,
            to: outputDirectory.appendingPathComponent("10-whiteboard-collab-studio.png")
        )

        // 11 & 12. Whiteboard Share (Host 4-digit PIN) & Join Nearby (LAN/Bluetooth) Popovers
        let previewBrowsingSession = WhiteboardCollaborationSession.makeAuditPreviewBrowsingSession()
        for (modeLabel, appearanceName) in appearances {
            let appearance = NSAppearance(named: appearanceName)
            NSApp.appearance = appearance

            let shareHostView = WhiteboardSharePopoverView(
                session: previewHostingSession,
                currentDocumentProvider: { whiteboardDoc },
                defaultRoomTitle: "Design Review Whiteboard",
                initialTab: .share
            )
            await renderSnapshot(
                view: shareHostView,
                title: "Share Whiteboard",
                size: NSSize(width: 340, height: 420),
                resizable: false,
                transparentTitlebar: true,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("11-whiteboard-share-host-\(modeLabel).png")
            )

            let joinSheetView = JoinWhiteboardSheetView(
                session: previewBrowsingSession,
                onDismiss: {}
            )
            await renderSnapshot(
                view: joinSheetView,
                title: "Join Shared Whiteboard",
                size: NSSize(width: 372, height: 410),
                resizable: false,
                transparentTitlebar: true,
                appearance: appearance,
                to: outputDirectory.appendingPathComponent("12-whiteboard-join-nearby-\(modeLabel).png")
            )
        }

        let writtenPNGs = ((try? FileManager.default.contentsOfDirectory(at: outputDirectory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "png" }
        guard !writtenPNGs.isEmpty else {
            fputs("UI-AUDIT FAIL: wrote 0 PNG screenshots to \(outputDirectory.path)\n", stderr)
            return 1
        }
        print("UI-AUDIT PASS: rendered \(writtenPNGs.count) screenshots to \(outputDirectory.path)")
        return 0
    }

    private static func renderSnapshot<V: View>(
        view: V,
        title: String,
        size: NSSize,
        resizable: Bool,
        transparentTitlebar: Bool,
        darkroomWindow: Bool = false,
        appearance: NSAppearance?,
        to url: URL
    ) async {
        var styleMask: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]
        if resizable {
            styleMask.insert([.miniaturizable, .resizable])
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = title
        window.appearance = appearance
        window.toolbarStyle = .unified
        window.backgroundColor = darkroomWindow
            ? NSColor(red: 0.067, green: 0.078, blue: 0.098, alpha: 1.0)
            : .windowBackgroundColor
        if transparentTitlebar {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }

        let hostingController = NSHostingController(rootView: view)
        let hostingView = hostingController.view
        hostingView.appearance = appearance
        if !resizable {
            hostingController.sizingOptions = [.intrinsicContentSize]
        }
        hostingView.frame = NSRect(origin: .zero, size: size)
        window.contentViewController = hostingController
        if resizable {
            window.setContentSize(size)
        } else {
            let fit = hostingView.fittingSize
            window.setContentSize(NSSize(width: size.width, height: max(size.height, fit.height)))
        }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        // Allow WindowServer, async `.task` thumbnails, and sidebar vibrancy to settle
        for _ in 0..<8 {
            hostingView.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(50))
        }
        hostingView.layoutSubtreeIfNeeded()

        let captured = captureWindowViaScreencapture(windowID: window.windowNumber, to: url)
        if !captured {
            if let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) {
                hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    do {
                        try png.write(to: url, options: .atomic)
                    } catch {
                        fputs("UI-AUDIT WARN: failed to write \(url.path): \(error)\n", stderr)
                    }
                }
            }
        }
        window.orderOut(nil)
        window.close()
    }

    private static func captureWindowViaScreencapture(windowID: Int, to url: URL) -> Bool {
        guard windowID > 0 else { return false }
        if CommandLine.arguments.contains("--parent-capture") {
            print("CAPTURE_WINDOW \(windowID) \(url.path)")
            fflush(stdout)
            _ = readLine()
            return FileManager.default.fileExists(atPath: url.path)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-x", "-o", "-l", "\(windowID)", url.path]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
        } catch {
            return false
        }
    }

    private static func makeSampleStudioDocument() -> AnnotationDocument {
        let size = DisplaySize(width: 720, height: 440)
        var doc = AnnotationDocument(
            logicalSize: size,
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: CaptureSourceMetadata(
                captureKind: .window,
                windowTitle: "SuperCapture — Optical Reference",
                ownerBundleID: "io.github.kaylaoneal.SuperCapture",
                sourceRect: PointRect(origin: .zero, size: size)
            ),
            presentation: CanvasPresentation(cornerRadius: 12, shadow: ShadowSpec(isEnabled: false))
        )
        doc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 90, y: 74, width: 240, height: 112),
            cornerRadius: 10,
            style: StrokeStyleSpec(color: .studioCobalt, sizeIndex: 2, pattern: .solid),
            fillColor: ManagedColor.studioCobalt.withAlpha(0.14)
        )))
        doc.nodes.append(AnnotationNode(geometry: .arrow(
            start: DisplayPoint(x: 420, y: 270),
            end: DisplayPoint(x: 295, y: 155),
            headStyle: .singleFilled,
            style: StrokeStyleSpec(color: .studioAmber, sizeIndex: 3, pattern: .solid)
        )))
        doc.nodes.append(AnnotationNode(geometry: .counter(
            center: DisplayPoint(x: 432, y: 282),
            number: 1,
            radius: 16,
            fillColor: .studioAmber,
            textColor: .studioObsidian
        )))
        return doc
    }

    private static func makeCleanStudioBaseImage(renderer: CanvasRenderer) -> CGImage? {
        let size = DisplaySize(width: 720, height: 440)
        var doc = AnnotationDocument(
            logicalSize: size,
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: CaptureSourceMetadata(captureKind: .whiteboard, sourceRect: PointRect(origin: .zero, size: size)),
            presentation: CanvasPresentation(cornerRadius: 12, whiteboardMode: .opaque(.studioObsidian))
        )
        // Subtle UI mockup panels on darkroom canvas (no conflicting baked annotations)
        doc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 36, y: 36, width: 648, height: 368),
            cornerRadius: 10,
            style: StrokeStyleSpec(color: ManagedColor(red: 0.25, green: 0.30, blue: 0.38, alpha: 0.7, gamut: .displayP3), sizeIndex: 0, pattern: .solid),
            fillColor: ManagedColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 1.0, gamut: .displayP3)
        )))
        doc.nodes.append(AnnotationNode(geometry: .rectangle(
            rect: PointRect(x: 360, y: 74, width: 292, height: 156),
            cornerRadius: 8,
            style: StrokeStyleSpec(color: ManagedColor(red: 0.22, green: 0.26, blue: 0.34, alpha: 0.65, gamut: .displayP3), sizeIndex: 0, pattern: .solid),
            fillColor: ManagedColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0, gamut: .displayP3)
        )))
        return try? renderer.render(baseImage: nil, document: doc, forExport: true)
    }

    private static func makeSampleThumbnails(renderer: CanvasRenderer) -> [(id: UUID, image: NSImage, cgImage: CGImage?)] {
        let specs: [(ManagedColor, ManagedColor, ManagedColor)] = [
            (.studioObsidian, .studioCobalt, .studioAmber),
            (.studioAlabaster, .studioCobalt, .studioEmerald),
            (.studioObsidian, .studioEmerald, .studioCobalt),
            (.studioObsidian, .studioCrimson, .studioAmber)
        ]
        return specs.enumerated().map { idx, colors in
            let size = DisplaySize(width: 720, height: 440)
            var doc = AnnotationDocument(
                logicalSize: size,
                scaleFactor: .retina2x,
                colorGamut: .displayP3,
                sourceMetadata: CaptureSourceMetadata(captureKind: .whiteboard, sourceRect: PointRect(origin: .zero, size: size)),
                presentation: CanvasPresentation(cornerRadius: 12, whiteboardMode: .opaque(colors.0))
            )
            doc.nodes.append(AnnotationNode(geometry: .rectangle(
                rect: PointRect(x: 44, y: 44, width: 632, height: 352),
                cornerRadius: 10,
                style: StrokeStyleSpec(color: colors.1, sizeIndex: 2, pattern: .solid),
                fillColor: colors.1.withAlpha(0.12)
            )))
            doc.nodes.append(AnnotationNode(geometry: .arrow(
                start: DisplayPoint(x: 130, y: 290),
                end: DisplayPoint(x: 520, y: 145),
                headStyle: .singleFilled,
                style: StrokeStyleSpec(color: colors.2, sizeIndex: 3, pattern: .solid)
            )))
            doc.nodes.append(AnnotationNode(geometry: .counter(
                center: DisplayPoint(x: 120, y: 298),
                number: idx + 1,
                radius: 16,
                fillColor: colors.2,
                textColor: .studioObsidian
            )))
            let cg = try? renderer.render(baseImage: nil, document: doc, forExport: true)
            let ns = cg.map { NSImage(cgImage: $0, size: NSSize(width: 720, height: 440)) } ?? NSImage()
            return (UUID(), ns, cg)
        }
    }
}
#endif
