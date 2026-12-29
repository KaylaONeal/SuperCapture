import Foundation
#if canImport(StoreKit)
import StoreKit
#endif
import Testing
@testable import SuperCaptureCore

@Suite("Pin Workspace")
struct PinWorkspaceTests {
    private func makeImagePin(
        groupID: UUID,
        origin: DisplayPoint = DisplayPoint(x: 10, y: 20),
        size: DisplaySize = DisplaySize(width: 400, height: 300),
        isVisible: Bool = true
    ) -> PinItem {
        PinItem(
            groupID: groupID,
            content: .image(
                imageData: Data([0x89, 0x50, 0x4E, 0x47]),
                logicalSize: size,
                scaleFactor: .retina2x,
                colorGamut: .displayP3,
                nodes: [],
                presentation: CanvasPresentation()
            ),
            frame: PointRect(origin: origin, size: size),
            isVisible: isVisible
        )
    }

    @Test("Floating pin transforms clamp bounds and update geometry, appearance, crop, and color cards")
    func pinTransformsAndCards() {
        var state = PinWorkspaceState()
        let imagePin = makeImagePin(groupID: state.defaultGroupID)
        let colorPin = PinItem(
            groupID: state.defaultGroupID,
            content: .colorCard(color: .studioCobalt, label: "Cobalt"),
            frame: PointRect(x: 50, y: 50, width: 160, height: 100)
        )

        PinWorkspaceReducer.reduce(&state, action: .addPin(imagePin))
        PinWorkspaceReducer.reduce(&state, action: .addPin(colorPin))

        PinWorkspaceReducer.reduce(&state, action: .movePin(id: imagePin.id, origin: DisplayPoint(x: 120, y: 240)))
        PinWorkspaceReducer.reduce(&state, action: .resizePin(id: imagePin.id, size: DisplaySize(width: 600, height: 450)))
        PinWorkspaceReducer.reduce(&state, action: .setZoom(id: imagePin.id, zoom: 12.0))
        #expect(state.pin(id: imagePin.id)?.zoom == 8.0)

        PinWorkspaceReducer.reduce(&state, action: .setZoom(id: imagePin.id, zoom: 0.01))
        #expect(state.pin(id: imagePin.id)?.zoom == 0.1)

        PinWorkspaceReducer.reduce(&state, action: .setOpacity(id: imagePin.id, opacity: 0.6))
        PinWorkspaceReducer.reduce(&state, action: .adjustOpacity(ids: [imagePin.id, colorPin.id], delta: -0.7))
        #expect(state.pin(id: imagePin.id)?.opacity == 0.1)
        #expect(abs((state.pin(id: colorPin.id)?.opacity ?? 0) - 0.3) < 0.0001)

        PinWorkspaceReducer.reduce(&state, action: .rotate90(ids: [imagePin.id], clockwise: true))
        PinWorkspaceReducer.reduce(&state, action: .rotate90(ids: [imagePin.id], clockwise: true))
        PinWorkspaceReducer.reduce(&state, action: .rotate90(ids: [imagePin.id], clockwise: false))
        #expect(state.pin(id: imagePin.id)?.rotationQuarterTurns == 1)

        PinWorkspaceReducer.reduce(&state, action: .mirrorHorizontal(ids: [imagePin.id]))
        PinWorkspaceReducer.reduce(&state, action: .mirrorVertical(ids: [imagePin.id]))
        PinWorkspaceReducer.reduce(&state, action: .toggleTopmost(ids: [imagePin.id]))
        #expect(state.pin(id: imagePin.id)?.mirroredHorizontally == true)
        #expect(state.pin(id: imagePin.id)?.mirroredVertically == true)
        #expect(state.pin(id: imagePin.id)?.isTopmost == false)

        PinWorkspaceReducer.reduce(&state, action: .setThumbnailMode(ids: [imagePin.id], mode: .fixed(DisplaySize(width: 96, height: 96))))
        #expect(state.pin(id: imagePin.id)?.thumbnailMode == .fixed(DisplaySize(width: 96, height: 96)))
        #expect(state.pin(id: imagePin.id)?.effectiveDisplaySize == DisplaySize(width: 96, height: 96))

        PinWorkspaceReducer.reduce(&state, action: .setThumbnailMode(ids: [imagePin.id], mode: .free(DisplaySize(width: 180, height: 110))))
        #expect(state.pin(id: imagePin.id)?.thumbnailMode == .free(DisplaySize(width: 180, height: 110)))

        PinWorkspaceReducer.reduce(&state, action: .toggleGrayscale(ids: [imagePin.id]))
        PinWorkspaceReducer.reduce(&state, action: .toggleColorInvert(ids: [imagePin.id]))
        PinWorkspaceReducer.reduce(&state, action: .setAlphaBackground(ids: [imagePin.id], mode: .solid(.studioObsidian)))
        #expect(state.pin(id: imagePin.id)?.isGrayscale == true)
        #expect(state.pin(id: imagePin.id)?.isColorInverted == true)
        #expect(state.pin(id: imagePin.id)?.alphaBackground == .solid(.studioObsidian))
        #expect(state.pin(id: imagePin.id)?.content.presentation?.alphaBackground == .solid(.studioObsidian))

        PinWorkspaceReducer.reduce(&state, action: .cropPin(id: imagePin.id, cropRect: PixelRect(x: 50, y: 40, width: 2000, height: 1000)))
        #expect(state.pin(id: imagePin.id)?.cropRect == PixelRect(x: 50, y: 40, width: 750, height: 560))

        PinWorkspaceReducer.reduce(&state, action: .updateColorCard(id: colorPin.id, color: .studioEmerald, label: "Emerald"))
        #expect(state.pin(id: colorPin.id)?.content == .colorCard(color: .studioEmerald, label: "Emerald"))
    }

    @Test("Groups, multi-selection, and Solo mode preserve and restore exact prior visibility")
    func groupsSelectionAndSoloRestore() {
        var state = PinWorkspaceState()
        let designGroupID = UUID()
        PinWorkspaceReducer.reduce(&state, action: .createGroup(id: designGroupID, name: "UI Specs", accentHex: "#10B981"))
        PinWorkspaceReducer.reduce(&state, action: .renameGroup(id: designGroupID, name: "Design Tokens"))
        #expect(state.group(id: designGroupID)?.name == "Design Tokens")

        let pinA = makeImagePin(groupID: state.defaultGroupID, isVisible: true)
        let pinB = makeImagePin(groupID: state.defaultGroupID, isVisible: false)
        let pinC = makeImagePin(groupID: designGroupID, isVisible: true)

        PinWorkspaceReducer.reduce(&state, action: .addPin(pinA))
        PinWorkspaceReducer.reduce(&state, action: .addPin(pinB))
        PinWorkspaceReducer.reduce(&state, action: .addPin(pinC))

        PinWorkspaceReducer.reduce(&state, action: .toggleGroupVisibility(id: designGroupID))
        #expect(state.group(id: designGroupID)?.isVisible == false)
        #expect(state.isEffectivelyVisible(pinID: pinC.id) == false)

        PinWorkspaceReducer.reduce(&state, action: .selectPins([pinA.id, pinB.id]))
        PinWorkspaceReducer.reduce(&state, action: .togglePinSelection(pinB.id))
        PinWorkspaceReducer.reduce(&state, action: .togglePinSelection(pinC.id))
        #expect(state.selectedPinIDs == [pinA.id, pinC.id])

        PinWorkspaceReducer.reduce(&state, action: .toggleSolo(pinID: pinC.id))
        #expect(state.activeSoloPinID == pinC.id)
        #expect(state.pin(id: pinA.id)?.isVisible == false)
        #expect(state.pin(id: pinB.id)?.isVisible == false)
        #expect(state.pin(id: pinC.id)?.isVisible == true)
        #expect(state.isEffectivelyVisible(pinID: pinC.id) == true)

        PinWorkspaceReducer.reduce(&state, action: .toggleSolo(pinID: pinA.id))
        #expect(state.activeSoloPinID == pinA.id)
        #expect(state.pin(id: pinA.id)?.isVisible == true)
        #expect(state.pin(id: pinC.id)?.isVisible == false)

        PinWorkspaceReducer.reduce(&state, action: .toggleSolo(pinID: pinA.id))
        #expect(state.activeSoloPinID == nil)
        #expect(state.pin(id: pinA.id)?.isVisible == true)
        #expect(state.pin(id: pinB.id)?.isVisible == false)
        #expect(state.pin(id: pinC.id)?.isVisible == true)
        #expect(state.group(id: designGroupID)?.isVisible == false)

        PinWorkspaceReducer.reduce(&state, action: .movePins(ids: [pinB.id], toGroup: designGroupID))
        #expect(state.pin(id: pinB.id)?.groupID == designGroupID)

        PinWorkspaceReducer.reduce(&state, action: .deleteGroup(id: designGroupID, movePinsToDefault: true))
        #expect(state.group(id: designGroupID) == nil)
        #expect(state.pin(id: pinB.id)?.groupID == state.defaultGroupID)
        #expect(state.pin(id: pinC.id)?.groupID == state.defaultGroupID)

        PinWorkspaceReducer.reduce(&state, action: .toggleSolo(pinID: pinC.id))
        PinWorkspaceReducer.reduce(&state, action: .removePins([pinC.id]))
        #expect(state.activeSoloPinID == nil)
        #expect(state.pin(id: pinA.id)?.isVisible == true)
        #expect(state.pin(id: pinB.id)?.isVisible == false)

        PinWorkspaceReducer.reduce(&state, action: .clearSelection)
        #expect(state.selectedPinIDs.isEmpty)
    }

    @Test("movePinsBy translates only matching pins atomically and ignores NaN or infinite deltas")
    func movePinsByDeltaAndValidation() {
        var state = PinWorkspaceState()
        let pinA = makeImagePin(groupID: state.defaultGroupID, origin: DisplayPoint(x: 100, y: 200))
        let pinB = makeImagePin(groupID: state.defaultGroupID, origin: DisplayPoint(x: 350, y: 120))
        let pinC = makeImagePin(groupID: state.defaultGroupID, origin: DisplayPoint(x: 50, y: 60))

        PinWorkspaceReducer.reduce(&state, action: .addPin(pinA))
        PinWorkspaceReducer.reduce(&state, action: .addPin(pinB))
        PinWorkspaceReducer.reduce(&state, action: .addPin(pinC))

        PinWorkspaceReducer.reduce(&state, action: .movePinsBy(ids: [pinA.id, pinB.id], delta: DisplayPoint(x: 45, y: -30)))
        #expect(state.pin(id: pinA.id)?.frame.origin == DisplayPoint(x: 145, y: 170))
        #expect(state.pin(id: pinB.id)?.frame.origin == DisplayPoint(x: 395, y: 90))
        #expect(state.pin(id: pinC.id)?.frame.origin == DisplayPoint(x: 50, y: 60))

        PinWorkspaceReducer.reduce(&state, action: .movePinsBy(ids: [pinA.id, pinB.id], delta: DisplayPoint(x: .nan, y: 20)))
        PinWorkspaceReducer.reduce(&state, action: .movePinsBy(ids: [pinA.id], delta: DisplayPoint(x: 10, y: .infinity)))
        PinWorkspaceReducer.reduce(&state, action: .movePinsBy(ids: [pinB.id], delta: DisplayPoint(x: -.infinity, y: 0)))
        #expect(state.pin(id: pinA.id)?.frame.origin == DisplayPoint(x: 145, y: 170))
        #expect(state.pin(id: pinB.id)?.frame.origin == DisplayPoint(x: 395, y: 90))
    }

    @Test("PinGeometry preserves top-left corner on collapse and expand and clamps to visible screen bounds")
    func pinGeometryTopLeftAndVisibleClamping() {
        let full = PointRect(x: 200, y: 200, width: 600, height: 400)
        let collapsed = PinGeometry.framePreservingTopLeft(
            currentFrame: full,
            newSize: DisplaySize(width: 120, height: 120)
        )
        #expect(collapsed.origin == DisplayPoint(x: 200, y: 480))
        #expect(collapsed.maxY == 600)
        #expect(collapsed.size == DisplaySize(width: 120, height: 120))

        let expanded = PinGeometry.framePreservingTopLeft(
            currentFrame: collapsed,
            newSize: DisplaySize(width: 600, height: 400)
        )
        #expect(expanded == full)

        let visibleBounds = PointRect(x: 0, y: 25, width: 1440, height: 875)
        let nearEdgeThumb = PointRect(x: 1300, y: 100, width: 120, height: 120)
        let clampedExpand = PinGeometry.framePreservingTopLeft(
            currentFrame: nearEdgeThumb,
            newSize: DisplaySize(width: 600, height: 400),
            clampTo: visibleBounds
        )
        #expect(clampedExpand.origin == DisplayPoint(x: 840, y: 25))
        #expect(clampedExpand.maxX == 1440)
        #expect(clampedExpand.minY == 25)
        #expect(clampedExpand.size == DisplaySize(width: 600, height: 400))
    }

    @Test("PinGeometry preserves center point when zooming in and out")
    func pinGeometryPreservesCenter() {
        let base = PointRect(x: 200, y: 150, width: 400, height: 300)
        let zoomedIn = PinGeometry.framePreservingCenter(
            currentFrame: base,
            newSize: DisplaySize(width: 600, height: 450)
        )
        #expect(zoomedIn == PointRect(x: 100, y: 75, width: 600, height: 450))
        #expect(zoomedIn.midX == base.midX)
        #expect(zoomedIn.midY == base.midY)

        let zoomedOut = PinGeometry.framePreservingCenter(
            currentFrame: zoomedIn,
            newSize: DisplaySize(width: 200, height: 150)
        )
        #expect(zoomedOut == PointRect(x: 300, y: 225, width: 200, height: 150))
        #expect(zoomedOut.midX == base.midX)
        #expect(zoomedOut.midY == base.midY)

        let bounds = PointRect(x: 0, y: 0, width: 800, height: 600)
        let edgeBase = PointRect(x: 680, y: 480, width: 100, height: 100)
        let clampedZoom = PinGeometry.framePreservingCenter(
            currentFrame: edgeBase,
            newSize: DisplaySize(width: 300, height: 300),
            clampTo: bounds
        )
        #expect(clampedZoom == PointRect(x: 500, y: 300, width: 300, height: 300))
    }

    @Test("PinGeometry corner resize supports locked aspect ratio, minimum dimension floor, and unlocked free resize")
    func pinGeometryCornerResize() {
        let start = DisplaySize(width: 400, height: 300)

        let lockedShrink = PinGeometry.resizedDisplaySize(
            startSize: start,
            deltaX: -80,
            deltaY: 60,
            lockAspectRatio: true
        )
        #expect(abs(lockedShrink.width - 320) < 0.0001)
        #expect(abs(lockedShrink.height - 240) < 0.0001)

        let lockedGrowX = PinGeometry.resizedDisplaySize(
            startSize: start,
            deltaX: 100,
            deltaY: -10,
            lockAspectRatio: true
        )
        #expect(abs(lockedGrowX.width - 500) < 0.0001)
        #expect(abs(lockedGrowX.height - 375) < 0.0001)

        let lockedGrowY = PinGeometry.resizedDisplaySize(
            startSize: start,
            deltaX: 10,
            deltaY: -150,
            lockAspectRatio: true
        )
        #expect(abs(lockedGrowY.width - 600) < 0.0001)
        #expect(abs(lockedGrowY.height - 450) < 0.0001)

        let lockedMin = PinGeometry.resizedDisplaySize(
            startSize: start,
            deltaX: -1000,
            deltaY: 1000,
            lockAspectRatio: true,
            minDimension: 44
        )
        #expect(abs(lockedMin.height - 44) < 0.0001)
        #expect(abs(lockedMin.width - (400.0 * 44.0 / 300.0)) < 0.0001)

        let unlocked = PinGeometry.resizedDisplaySize(
            startSize: start,
            deltaX: 120,
            deltaY: 50,
            lockAspectRatio: false
        )
        #expect(unlocked == DisplaySize(width: 520, height: 250))

        let unlockedMin = PinGeometry.resizedDisplaySize(
            startSize: start,
            deltaX: -900,
            deltaY: 900,
            lockAspectRatio: false,
            minDimension: 44
        )
        #expect(unlockedMin == DisplaySize(width: 44, height: 44))
    }
}

@Suite("Capture History Store")
struct CaptureHistoryStoreTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SuperCaptureHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Atomic save, reload across instances, Re-edit sidecar update, and privacy exclusion")
    func saveReloadReEditAndPrivacy() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CaptureHistoryStore(rootDirectory: tempDir)
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        let skipped = try await store.saveCapture(
            imageData: pngBytes,
            logicalSize: DisplaySize(width: 500, height: 300),
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            ownerBundleID: "com.1password.1password",
            windowTitle: "Vault"
        )
        #expect(skipped == .skippedForPrivacy(bundleID: "com.1password.1password"))
        #expect(try await store.listEntries().isEmpty)

        let savedResult = try await store.saveCapture(
            imageData: pngBytes,
            logicalSize: DisplaySize(width: 640, height: 480),
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            ownerBundleID: "com.apple.Safari",
            windowTitle: "Spec"
        )
        guard case let .saved(summary) = savedResult else {
            Issue.record("Expected capture to be saved")
            return
        }

        let reloadedStore = CaptureHistoryStore(rootDirectory: tempDir)
        let loadedEntries = try await reloadedStore.listEntries()
        #expect(loadedEntries == [summary])
        #expect(try await reloadedStore.loadOriginalImage(id: summary.id) == pngBytes)

        let arrowNode = AnnotationNode(
            geometry: .arrow(
                start: DisplayPoint(x: 10, y: 10),
                end: DisplayPoint(x: 100, y: 80),
                headStyle: .singleFilled,
                style: StrokeStyleSpec(color: .studioCrimson)
            )
        )
        let updatedPresentation = CanvasPresentation(cornerRadius: 12, grayscale: true)
        let updatedSummary = try await reloadedStore.updateSidecar(
            id: summary.id,
            nodes: [arrowNode],
            presentation: updatedPresentation
        )
        #expect(updatedSummary.annotationCount == 1)

        let sidecar = try await reloadedStore.loadSidecar(id: summary.id)
        #expect(sidecar.nodes == [arrowNode])
        #expect(sidecar.presentation == updatedPresentation)
        #expect(try await reloadedStore.loadOriginalImage(id: summary.id) == pngBytes)
    }

    @Test("Retention days, max entries cap, delete, and purgeAll remove stale artifacts from disk")
    func pruningAndPurge() async throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let config = AutoSaveConfig(historyRetentionDays: 7, historyMaxEntries: 10)
        let store = CaptureHistoryStore(rootDirectory: tempDir, config: config)
        let baseDate = Date(timeIntervalSince1970: 1_750_000_000)
        let samplePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x01])

        let staleID = UUID()
        _ = try await store.saveCapture(
            id: staleID,
            imageData: samplePNG,
            logicalSize: DisplaySize(width: 100, height: 100),
            scaleFactor: .standard,
            colorGamut: .sRGB,
            createdAt: baseDate.addingTimeInterval(-10 * 86_400)
        )

        var insertedIDs: [UUID] = []
        for offset in 0..<12 {
            let id = UUID()
            insertedIDs.append(id)
            _ = try await store.saveCapture(
                id: id,
                imageData: samplePNG,
                logicalSize: DisplaySize(width: 200, height: 150),
                scaleFactor: .retina2x,
                colorGamut: .displayP3,
                createdAt: baseDate.addingTimeInterval(Double(offset) * 60)
            )
        }

        let remaining = try await store.listEntries()
        #expect(remaining.count == 10)
        #expect(!remaining.contains(where: { $0.id == staleID }))
        #expect(!remaining.contains(where: { $0.id == insertedIDs[0] }))
        #expect(!remaining.contains(where: { $0.id == insertedIDs[1] }))
        #expect(remaining.first?.id == insertedIDs[11])
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("\(staleID.uuidString).png").path))

        let deleted = try await store.deleteEntry(id: insertedIDs[11])
        #expect(deleted == true)
        #expect(try await store.listEntries().count == 9)

        try await store.purgeAll()
        #expect(try await store.listEntries().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("\(insertedIDs[10].uuidString).png").path))
    }
}

@Suite("Hotkey, Template, and CLI Platform")
struct HotkeyTemplateAndCLITests {
    @Test("LaunchAtLoginStatus reports effective enabled state across all three cases")
    func launchAtLoginStatusProperties() {
        #expect(LaunchAtLoginStatus.disabled.isEffectivelyEnabled == false)
        #expect(LaunchAtLoginStatus.enabled.isEffectivelyEnabled == true)
        #expect(LaunchAtLoginStatus.requiresApproval.isEffectivelyEnabled == true)
    }

    @Test("HotkeyRouter suspends all bindings for ignored frontmost apps and restores them afterward")
    func hotkeyRouterSuspensionAndRestore() {
        let hotkeys = AppPreferences.defaultHotkeys
        let ignored: Set<String> = ["com.jetbrains.intellij", "com.microsoft.VSCode"]
        var router = HotkeyRouter()

        let initial = router.reconcile(
            configuredHotkeys: hotkeys,
            ignoredBundleIDs: ignored,
            frontmostBundleID: "com.apple.Safari"
        )
        #expect(initial.isSuspended == false)
        #expect(initial.toRegister == hotkeys)
        #expect(initial.toUnregister.isEmpty)
        #expect(router.registeredHotkeys == hotkeys)

        let suspended = router.reconcile(
            configuredHotkeys: hotkeys,
            ignoredBundleIDs: ignored,
            frontmostBundleID: "com.microsoft.vscode"
        )
        #expect(suspended.isSuspended == true)
        #expect(suspended.activeHotkeys.isEmpty)
        #expect(suspended.toRegister.isEmpty)
        #expect(suspended.toUnregister == Set(hotkeys.keys))
        #expect(router.registeredHotkeys.isEmpty)

        let stillSuspended = router.reconcile(
            configuredHotkeys: hotkeys,
            ignoredBundleIDs: ignored,
            frontmostBundleID: "com.jetbrains.intellij"
        )
        #expect(stillSuspended.isSuspended == true)
        #expect(stillSuspended.toRegister.isEmpty)
        #expect(stillSuspended.toUnregister.isEmpty)

        let restored = router.reconcile(
            configuredHotkeys: hotkeys,
            ignoredBundleIDs: ignored,
            frontmostBundleID: "com.apple.Finder"
        )
        #expect(restored.isSuspended == false)
        #expect(restored.toRegister == hotkeys)
        #expect(restored.toUnregister.isEmpty)
        #expect(router.registeredHotkeys == hotkeys)

        var updatedHotkeys = hotkeys
        let newCombo = KeyCombo(keyCode: 21, modifiers: 0x0100 | 0x0200, displayLabel: "⌘⇧4")
        updatedHotkeys[.captureRegion] = newCombo
        updatedHotkeys.removeValue(forKey: .openHistory)
        let rebinding = router.reconcile(
            configuredHotkeys: updatedHotkeys,
            ignoredBundleIDs: ignored,
            frontmostBundleID: "com.apple.Finder"
        )
        #expect(rebinding.toUnregister == [.captureRegion, .openHistory])
        #expect(rebinding.toRegister == [.captureRegion: newCombo])
    }

    @Test("CarbonModifierFlags formats canonical Apple order and distinguishes non-shift modifiers")
    func carbonModifierFlagsFormattingAndPresence() {
        let all: CarbonModifierFlags = [.command, .shift, .option, .control]
        #expect(all.canonicalSymbolString == "⌃⌥⇧⌘")
        #expect(all.hasNonShiftModifier == true)

        let commandShift: CarbonModifierFlags = [.command, .shift]
        #expect(commandShift.canonicalSymbolString == "⇧⌘")
        #expect(commandShift.hasNonShiftModifier == true)

        let controlOption: CarbonModifierFlags = [.option, .control]
        #expect(controlOption.canonicalSymbolString == "⌃⌥")
        #expect(controlOption.hasNonShiftModifier == true)

        let shiftOnly: CarbonModifierFlags = [.shift]
        #expect(shiftOnly.canonicalSymbolString == "⇧")
        #expect(shiftOnly.hasNonShiftModifier == false)

        let empty: CarbonModifierFlags = []
        #expect(empty.canonicalSymbolString == "")
        #expect(empty.hasNonShiftModifier == false)
    }

    @Test("HotkeyCatalog validates combos, rejects reserved or unmodifiered keys, and maps menu equivalents")
    func hotkeyCatalogValidationAndMenuEquivalents() {
        let cmdShift = CarbonModifierFlags([.command, .shift]).rawValue
        let ctrlOpt = CarbonModifierFlags([.control, .option]).rawValue
        let cmdOnly = CarbonModifierFlags.command.rawValue
        let shiftOnly = CarbonModifierFlags.shift.rawValue

        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 18, carbonModifiers: cmdShift)
                == .success(KeyCombo(keyCode: 18, modifiers: cmdShift, displayLabel: "⇧⌘1"))
        )
        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 31, carbonModifiers: ctrlOpt)
                == .success(KeyCombo(keyCode: 31, modifiers: ctrlOpt, displayLabel: "⌃⌥O"))
        )
        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 96, carbonModifiers: 0)
                == .success(KeyCombo(keyCode: 96, modifiers: 0, displayLabel: "F5"))
        )
        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 111, carbonModifiers: shiftOnly)
                == .success(KeyCombo(keyCode: 111, modifiers: shiftOnly, displayLabel: "⇧F12"))
        )
        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 49, carbonModifiers: ctrlOpt)
                == .success(KeyCombo(keyCode: 49, modifiers: ctrlOpt, displayLabel: "⌃⌥Space"))
        )
        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 126, carbonModifiers: cmdOnly)
                == .success(KeyCombo(keyCode: 126, modifiers: cmdOnly, displayLabel: "⌘↑"))
        )
        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 18, carbonModifiers: cmdShift | 0x0040)
                == .success(KeyCombo(keyCode: 18, modifiers: cmdShift, displayLabel: "⇧⌘1"))
        )

        #expect(HotkeyCatalog.makeKeyCombo(keyCode: 0, carbonModifiers: 0) == .failure(.missingRequiredModifier))
        #expect(HotkeyCatalog.makeKeyCombo(keyCode: 0, carbonModifiers: shiftOnly) == .failure(.missingRequiredModifier))
        #expect(HotkeyCatalog.makeKeyCombo(keyCode: 49, carbonModifiers: 0) == .failure(.missingRequiredModifier))

        for reservedCode: UInt32 in [12, 13, 4, 48, 49] {
            #expect(HotkeyCatalog.makeKeyCombo(keyCode: reservedCode, carbonModifiers: cmdOnly) == .failure(.reservedSystemShortcut))
        }
        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 13, carbonModifiers: cmdShift)
                == .success(KeyCombo(keyCode: 13, modifiers: cmdShift, displayLabel: "⇧⌘W"))
        )
        #expect(
            HotkeyCatalog.makeKeyCombo(keyCode: 4, carbonModifiers: cmdShift)
                == .success(KeyCombo(keyCode: 4, modifiers: cmdShift, displayLabel: "⇧⌘H"))
        )

        #expect(HotkeyCatalog.makeKeyCombo(keyCode: 53, carbonModifiers: cmdOnly) == .failure(.unsupportedKeyCode(53)))
        #expect(HotkeyCatalog.makeKeyCombo(keyCode: 999, carbonModifiers: cmdOnly) == .failure(.unsupportedKeyCode(999)))

        #expect(HotkeyCatalog.isFunctionKey(122) == true)
        #expect(HotkeyCatalog.isFunctionKey(90) == true)
        #expect(HotkeyCatalog.isFunctionKey(18) == false)

        #expect(HotkeyCatalog.keyLabel(for: 18) == "1")
        #expect(HotkeyCatalog.keyLabel(for: 31) == "O")
        #expect(HotkeyCatalog.keyLabel(for: 122) == "F1")
        #expect(HotkeyCatalog.keyLabel(for: 49) == "Space")
        #expect(HotkeyCatalog.keyLabel(for: 126) == "↑")
        #expect(HotkeyCatalog.keyLabel(for: 999) == nil)

        #expect(HotkeyCatalog.menuKeyEquivalent(for: 31) == "o")
        #expect(HotkeyCatalog.menuKeyEquivalent(for: 18) == "1")
        #expect(HotkeyCatalog.menuKeyEquivalent(for: 27) == "-")
        #expect(HotkeyCatalog.menuKeyEquivalent(for: 49) == " ")
        #expect(HotkeyCatalog.menuKeyEquivalent(for: 122) == nil)
        #expect(HotkeyCatalog.menuKeyEquivalent(for: 126) == nil)
        #expect(HotkeyCatalog.menuKeyEquivalent(for: 36) == nil)
        #expect(HotkeyCatalog.menuKeyEquivalent(for: 48) == nil)
        #expect(HotkeyCatalog.menuKeyEquivalent(for: 82) == nil)
    }

    @Test("HotkeyRouter.assign handles fresh bindings, duplicate displacement, same-action rebind, and clear")
    func hotkeyRouterAssignAndClear() {
        let initial = AppPreferences.defaultHotkeys
        let freshCombo = KeyCombo(
            keyCode: 96,
            modifiers: 0,
            displayLabel: "F5"
        )

        let freshOutcome = HotkeyRouter.assign(freshCombo, to: .superSnip, in: initial)
        #expect(freshOutcome.displacedAction == nil)
        #expect(freshOutcome.updatedHotkeys[.superSnip] == freshCombo)
        #expect(freshOutcome.updatedHotkeys[.captureRegion] == initial[.captureRegion])

        let collidingCombo = KeyCombo(
            keyCode: 18,
            modifiers: CarbonModifierFlags([.command, .shift]).rawValue,
            displayLabel: "⇧⌘1"
        )
        let displacedOutcome = HotkeyRouter.assign(collidingCombo, to: .delayedCapture, in: freshOutcome.updatedHotkeys)
        #expect(displacedOutcome.displacedAction == .captureRegion)
        #expect(displacedOutcome.updatedHotkeys[.captureRegion] == nil)
        #expect(displacedOutcome.updatedHotkeys[.delayedCapture] == collidingCombo)

        let sameActionOutcome = HotkeyRouter.assign(collidingCombo, to: .delayedCapture, in: displacedOutcome.updatedHotkeys)
        #expect(sameActionOutcome.displacedAction == nil)
        #expect(sameActionOutcome.updatedHotkeys[.delayedCapture] == collidingCombo)

        let cleared = HotkeyRouter.clear(.delayedCapture, in: sameActionOutcome.updatedHotkeys)
        #expect(cleared[.delayedCapture] == nil)
        #expect(cleared[.superSnip] == freshCombo)
        #expect(HotkeyRouter.clear(.delayedCapture, in: cleared) == cleared)
    }

    @Test("FilenameTemplateRenderer formats dates and dimensions while neutralizing path traversal")
    func filenameTemplateSanitization() {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 24
        components.hour = 9
        components.minute = 5
        components.second = 3
        components.timeZone = TimeZone(secondsFromGMT: 0)
        let date = Calendar(identifier: .gregorian).date(from: components)!

        let normal = FilenameTemplateRenderer.render(
            template: "SuperCapture-{yyyyMMdd-HHmmss}-{w}x{h}",
            date: date,
            width: 1920,
            height: 1080,
            format: .png,
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        #expect(normal == "SuperCapture-20261224-090503-1920x1080.png")

        let hostile = FilenameTemplateRenderer.render(
            template: "../../etc/passwd/{app}-{w}x{h}",
            date: date,
            width: 800,
            height: 600,
            appName: "../Secret/App:Name",
            format: .png,
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        #expect(!hostile.contains("/"))
        #expect(!hostile.contains("\\"))
        #expect(!hostile.contains(".."))
        #expect(!hostile.contains(":"))
        #expect(hostile.hasSuffix(".png"))

        let fallback = FilenameTemplateRenderer.render(
            template: "../../../",
            date: date,
            width: 100,
            height: 100,
            format: .heic,
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        #expect(fallback == "SuperCapture.heic")
    }

    @Test("CLICommandParser parses valid capture and utility commands and rejects invalid flags")
    func cliCommandParsing() throws {
        let regionCmd = try CLICommandParser.parse([
            "capture", "--region", "10,20,300,200", "--delay", "3", "--cursor", "--pin", "--ocr", "--qr", "--output", "/tmp/shot.png"
        ])
        #expect(
            regionCmd == .capture(
                CLICaptureOptions(
                    target: .region(PointRect(x: 10, y: 20, width: 300, height: 200)),
                    delaySeconds: 3,
                    includeCursor: true,
                    pinResult: true,
                    runOCR: true,
                    scanQR: true,
                    outputPath: "/tmp/shot.png"
                )
            )
        )

        #expect(try CLICommandParser.parse(["capture", "--window"]) == .capture(CLICaptureOptions(target: .activeWindow)))
        #expect(try CLICommandParser.parse(["--whiteboard", "--transparent"]) == .whiteboard(transparent: true))
        #expect(try CLICommandParser.parse(["--whiteboard"]) == .whiteboard(transparent: false))
        #expect(try CLICommandParser.parse(["--repeat"]) == .repeatLastCapture)
        #expect(try CLICommandParser.parse(["--history"]) == .openHistory)
        #expect(try CLICommandParser.parse(["--version"]) == .version)
        #expect(try CLICommandParser.parse(["--help"]) == .help)

        #expect(throws: CLIParseError.emptyArguments) {
            _ = try CLICommandParser.parse([])
        }
        #expect(throws: CLIParseError.conflictingFlags("--region", "--window")) {
            _ = try CLICommandParser.parse(["capture", "--region", "0,0,10,10", "--window"])
        }
        #expect(throws: CLIParseError.invalidRegion("10,20,0,100")) {
            _ = try CLICommandParser.parse(["capture", "--region", "10,20,0,100"])
        }
        #expect(throws: CLIParseError.invalidDelay("99")) {
            _ = try CLICommandParser.parse(["capture", "--delay", "99"])
        }
        #expect(throws: CLIParseError.unknownFlag("--bogus")) {
            _ = try CLICommandParser.parse(["capture", "--bogus"])
        }
        #expect(throws: CLIParseError.missingValue(flag: "--output")) {
            _ = try CLICommandParser.parse(["capture", "--output"])
        }
        #expect(throws: CLIParseError.conflictingFlags("--transparent", "--whiteboard")) {
            _ = try CLICommandParser.parse(["--transparent"])
        }
    }
}

@Suite("Web Image Parser")
struct WebImageParserTests {
    @Test("Extracts base64 PNG data URIs and safe HTTPS image URLs while rejecting unsafe schemes")
    func webImageExtractionAndRejection() {
        let payloadBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let base64 = payloadBytes.base64EncodedString()
        let htmlInline = "<figure><img alt=\"logo\" src=\"data:image/png;base64,\(base64)\"></figure>"
        #expect(WebImageParser.extract(html: htmlInline, plainText: nil) == .inlineData(payloadBytes, mimeType: "image/png"))

        let htmlRemote = "<img data-src=\"https://ignored.example/x.png\" src=\"https://cdn.example.com/photo.webp?w=800&amp;q=90\">"
        #expect(
            WebImageParser.extract(html: htmlRemote, plainText: nil)
                == .remoteURL(URL(string: "https://cdn.example.com/photo.webp?w=800&q=90")!)
        )

        #expect(WebImageParser.extract(html: "<img src=\"javascript:alert(1)\">", plainText: nil) == nil)
        #expect(WebImageParser.extract(html: "<img src=\"file:///etc/passwd\">", plainText: nil) == nil)
        #expect(WebImageParser.extract(html: "<img src=\"data:image/svg+xml;base64,\(base64)\">", plainText: nil) == nil)
        #expect(WebImageParser.extract(html: nil, plainText: "file:///Users/example/secret.png") == nil)
        #expect(WebImageParser.extract(html: nil, plainText: "javascript:void(0)") == nil)
        #expect(WebImageParser.extract(html: nil, plainText: "https://") == nil)
        #expect(WebImageParser.extract(html: nil, plainText: "data:image/png;base64,!!!notbase64!!!") == nil)

        let mixedHTML = "<img src=\"javascript:alert(1)\"><img src='http://assets.example.com/pic.jpg'>"
        #expect(
            WebImageParser.extract(html: mixedHTML, plainText: nil)
                == .remoteURL(URL(string: "http://assets.example.com/pic.jpg")!)
        )
        #expect(
            WebImageParser.extract(html: nil, plainText: "data:image/webp;base64,\(base64)")
                == .inlineData(payloadBytes, mimeType: "image/webp")
        )
    }
}

@Suite("Entitlement Engine")
struct EntitlementEngineTests {
    @Test("Evaluates 14-day trial boundaries, yearly, lifetime, and redundant active subscription detection")
    func entitlementEvaluationAndGating() {
        let installDate = Date(timeIntervalSince1970: 1_750_000_000)
        let daySeconds: TimeInterval = 86_400
        let trialSnapshot = EntitlementSnapshot(originalPurchaseDate: installDate)
        let expectedExpiry = installDate.addingTimeInterval(14 * daySeconds)

        let day1 = EntitlementEvaluator.evaluate(snapshot: trialSnapshot, now: installDate)
        #expect(day1 == .trialActive(daysRemaining: 14, expiresAt: expectedExpiry))
        #expect(ProFeatureGate.isUnlocked(.unlimitedPins, state: day1) == true)
        #expect(ProFeatureGate.canAddPin(currentPinCount: 25, state: day1) == true)

        let day14Boundary = EntitlementEvaluator.evaluate(
            snapshot: trialSnapshot,
            now: installDate.addingTimeInterval(13 * daySeconds + 3_600)
        )
        #expect(day14Boundary == .trialActive(daysRemaining: 1, expiresAt: expectedExpiry))
        #expect(ProFeatureGate.isUnlocked(.ocrAndQR, state: day14Boundary) == true)

        let day15Expired = EntitlementEvaluator.evaluate(
            snapshot: trialSnapshot,
            now: installDate.addingTimeInterval(14 * daySeconds)
        )
        #expect(day15Expired == .trialExpired(expiredAt: expectedExpiry))
        #expect(ProFeatureGate.isUnlocked(.coreCaptureAndCopy, state: day15Expired) == true)
        #expect(ProFeatureGate.isUnlocked(.unlimitedPins, state: day15Expired) == false)
        #expect(ProFeatureGate.isUnlocked(.reEditHistory, state: day15Expired) == false)
        #expect(ProFeatureGate.canAddPin(currentPinCount: 0, state: day15Expired) == true)
        #expect(ProFeatureGate.canAddPin(currentPinCount: 1, state: day15Expired) == false)

        let yearlyExpiry = installDate.addingTimeInterval(365 * daySeconds)
        let yearlySnapshot = EntitlementSnapshot(
            originalPurchaseDate: installDate,
            yearlySubscriptionExpiresAt: yearlyExpiry,
            isYearlyInIntroTrial: true
        )
        let yearlyState = EntitlementEvaluator.evaluate(
            snapshot: yearlySnapshot,
            now: installDate.addingTimeInterval(20 * daySeconds)
        )
        #expect(yearlyState == .proYearly(expiresAt: yearlyExpiry, isInIntroTrial: true))
        #expect(yearlyState.isProUnlocked == true)

        let lifetimeOnly = EntitlementSnapshot(
            originalPurchaseDate: installDate,
            hasLifetimePurchase: true
        )
        let lifetimeState = EntitlementEvaluator.evaluate(
            snapshot: lifetimeOnly,
            now: installDate.addingTimeInterval(60 * daySeconds)
        )
        #expect(lifetimeState == .proLifetime(hasRedundantActiveSubscription: false))

        let lifetimePlusActiveYearly = EntitlementSnapshot(
            originalPurchaseDate: installDate,
            hasLifetimePurchase: true,
            yearlySubscriptionExpiresAt: yearlyExpiry,
            isYearlyInIntroTrial: false
        )
        let redundantState = EntitlementEvaluator.evaluate(
            snapshot: lifetimePlusActiveYearly,
            now: installDate.addingTimeInterval(60 * daySeconds)
        )
        #expect(redundantState == .proLifetime(hasRedundantActiveSubscription: true))

        let expiredYearly = EntitlementSnapshot(
            originalPurchaseDate: installDate,
            yearlySubscriptionExpiresAt: installDate.addingTimeInterval(30 * daySeconds)
        )
        #expect(
            EntitlementEvaluator.evaluate(
                snapshot: expiredYearly,
                now: installDate.addingTimeInterval(45 * daySeconds)
            ) == .trialExpired(expiredAt: expectedExpiry)
        )

        let directLicensed = EntitlementSnapshot(
            originalPurchaseDate: installDate,
            directLicenseKeyValid: true
        )
        #expect(
            EntitlementEvaluator.evaluate(
                snapshot: directLicensed,
                now: installDate.addingTimeInterval(100 * daySeconds)
            ) == .proLifetime(hasRedundantActiveSubscription: false)
        )
    }

    @Test("AppStoreRedemptionLink builds Apple Offer Code URLs with trimmed, uppercased, URL-safe codes")
    func appStoreRedemptionLinkURLs() {
        #expect(AppStoreRedemptionLink.appStoreID == "6851541943")

        let baseURL = AppStoreRedemptionLink.offerCodeURL()
        #expect(baseURL.absoluteString == "https://apps.apple.com/redeem?ctx=offercodes&id=6851541943")
        let baseComponents = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        #expect(baseComponents?.queryItems == [
            URLQueryItem(name: "ctx", value: "offercodes"),
            URLQueryItem(name: "id", value: "6851541943")
        ])

        let whitespaceURL = AppStoreRedemptionLink.offerCodeURL(code: "   \t\n  ")
        #expect(whitespaceURL == baseURL)

        let codedURL = AppStoreRedemptionLink.offerCodeURL(code: "  sc-launch-2026 \n")
        #expect(codedURL.absoluteString == "https://apps.apple.com/redeem?ctx=offercodes&id=6851541943&code=SC-LAUNCH-2026")
        let codedComponents = URLComponents(url: codedURL, resolvingAgainstBaseURL: false)
        #expect(codedComponents?.queryItems == [
            URLQueryItem(name: "ctx", value: "offercodes"),
            URLQueryItem(name: "id", value: "6851541943"),
            URLQueryItem(name: "code", value: "SC-LAUNCH-2026")
        ])

        let unsafeURL = AppStoreRedemptionLink.offerCodeURL(code: "a&id=999=b c%20")
        let unsafeComponents = URLComponents(url: unsafeURL, resolvingAgainstBaseURL: false)
        #expect(unsafeComponents?.queryItems?.count == 3)
        #expect(unsafeComponents?.queryItems?.first(where: { $0.name == "id" })?.value == "6851541943")
        #expect(unsafeComponents?.queryItems?.first(where: { $0.name == "code" })?.value == "A&ID=999=B C%20")
        #expect(!unsafeURL.absoluteString.contains("&id=999"))
        #expect(!unsafeURL.absoluteString.contains(" "))
    }

    #if canImport(StoreKit)
    @Test("StoreKit2EntitlementService initializes trial state and supports live onStateChanged callback wiring")
    @MainActor
    func storeKitServiceInitializationAndCallbacks() {
        let installDate = Date(timeIntervalSince1970: 1_750_000_000)
        let service = StoreKit2EntitlementService(fallbackInstallDate: installDate, trialDays: 14)

        let expectedInitial = EntitlementState.trialActive(
            daysRemaining: 14,
            expiresAt: installDate.addingTimeInterval(14 * 86_400)
        )
        #expect(service.state == expectedInitial)
        #expect(service.snapshot.originalPurchaseDate == installDate)
        #expect(service.onStateChanged == nil)

        var observed: [EntitlementState] = []
        service.onStateChanged = { state in
            observed.append(state)
        }
        #expect(service.onStateChanged != nil)

        let unlocked = EntitlementState.proLifetime(hasRedundantActiveSubscription: false)
        service.onStateChanged?(unlocked)
        #expect(observed == [unlocked])

        let finishAndRefreshSignature: (StoreKit2EntitlementService) -> (VerificationResult<Transaction>) async -> EntitlementState? =
            StoreKit2EntitlementService.finishAndRefresh
        _ = finishAndRefreshSignature
    }
    #endif
}
