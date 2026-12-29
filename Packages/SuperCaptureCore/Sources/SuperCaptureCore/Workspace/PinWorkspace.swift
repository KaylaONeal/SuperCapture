import Foundation

public enum PinThumbnailMode: Codable, Hashable, Sendable {
    case none
    case fixed(DisplaySize)
    case free(DisplaySize)
}

public enum PinContent: Codable, Hashable, Sendable {
    case image(
        imageData: Data,
        logicalSize: DisplaySize,
        scaleFactor: ScaleFactor,
        colorGamut: ColorGamut,
        nodes: [AnnotationNode],
        presentation: CanvasPresentation
    )
    case colorCard(color: ManagedColor, label: String)
    case textCard(text: String, fontSize: Double)

    public var presentation: CanvasPresentation? {
        if case let .image(_, _, _, _, _, presentation) = self {
            return presentation
        }
        return nil
    }
}

public struct PinItem: Identifiable, Codable, Hashable, Sendable {
    public static let minZoom: Double = 0.1
    public static let maxZoom: Double = 8.0
    public static let minOpacity: Double = 0.1
    public static let maxOpacity: Double = 1.0

    public let id: UUID
    public var groupID: UUID
    public var content: PinContent
    public var frame: PointRect
    public var zoom: Double
    public var opacity: Double
    public var rotationQuarterTurns: Int
    public var mirroredHorizontally: Bool
    public var mirroredVertically: Bool
    public var isTopmost: Bool
    public var isVisible: Bool
    public var isClickThrough: Bool
    public var thumbnailMode: PinThumbnailMode
    public var alphaBackground: AlphaBackgroundMode
    public var sourceWindowID: UInt32?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        groupID: UUID,
        content: PinContent,
        frame: PointRect,
        zoom: Double = 1.0,
        opacity: Double = 1.0,
        rotationQuarterTurns: Int = 0,
        mirroredHorizontally: Bool = false,
        mirroredVertically: Bool = false,
        isTopmost: Bool = true,
        isVisible: Bool = true,
        isClickThrough: Bool = false,
        thumbnailMode: PinThumbnailMode = .none,
        alphaBackground: AlphaBackgroundMode = .checkerboard,
        sourceWindowID: UInt32? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.groupID = groupID
        self.content = content
        self.frame = frame
        self.zoom = Self.clampedZoom(zoom)
        self.opacity = Self.clampedOpacity(opacity)
        self.rotationQuarterTurns = Self.normalizedQuarterTurns(rotationQuarterTurns)
        self.mirroredHorizontally = mirroredHorizontally
        self.mirroredVertically = mirroredVertically
        self.isTopmost = isTopmost
        self.isVisible = isVisible
        self.isClickThrough = isClickThrough
        self.thumbnailMode = thumbnailMode
        self.alphaBackground = alphaBackground
        self.sourceWindowID = sourceWindowID
        self.createdAt = createdAt
    }

    public var isGrayscale: Bool {
        content.presentation?.grayscale ?? false
    }

    public var isColorInverted: Bool {
        content.presentation?.colorInverted ?? false
    }

    public var cropRect: PixelRect? {
        content.presentation?.cropRect
    }

    public var effectiveDisplaySize: DisplaySize {
        switch thumbnailMode {
        case .none:
            var baseWidth = frame.size.width
            var baseHeight = frame.size.height
            if case let .image(_, logicalSize, scaleFactor, _, _, presentation) = content,
               let crop = presentation.cropRect, !crop.isEmpty,
               logicalSize.width > 0, logicalSize.height > 0 {
                let croppedLogical = DisplayCoordinateSpace.toDisplaySize(crop.size, scale: scaleFactor)
                if croppedLogical.width > 0, croppedLogical.height > 0 {
                    baseWidth = croppedLogical.width
                    baseHeight = croppedLogical.height
                }
            }
            if rotationQuarterTurns % 2 == 1 {
                swap(&baseWidth, &baseHeight)
            }
            return DisplaySize(width: baseWidth * zoom, height: baseHeight * zoom)
        case let .fixed(size), let .free(size):
            return DisplaySize(width: max(24, size.width), height: max(24, size.height))
        }
    }

    static func clampedZoom(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minZoom), maxZoom)
    }

    static func clampedOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minOpacity), maxOpacity)
    }

    static func normalizedQuarterTurns(_ value: Int) -> Int {
        ((value % 4) + 4) % 4
    }
}

public struct PinGroup: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var isVisible: Bool
    public var accentHex: String

    public init(
        id: UUID = UUID(),
        name: String,
        isVisible: Bool = true,
        accentHex: String = "#2E7CF6"
    ) {
        self.id = id
        self.name = name
        self.isVisible = isVisible
        self.accentHex = accentHex
    }
}

public struct SoloSnapshot: Codable, Hashable, Sendable {
    public let soloPinID: UUID
    public let priorPinVisibility: [UUID: Bool]
    public let priorGroupVisibility: [UUID: Bool]

    public init(
        soloPinID: UUID,
        priorPinVisibility: [UUID: Bool],
        priorGroupVisibility: [UUID: Bool]
    ) {
        self.soloPinID = soloPinID
        self.priorPinVisibility = priorPinVisibility
        self.priorGroupVisibility = priorGroupVisibility
    }
}

public struct PinWorkspaceState: Codable, Hashable, Sendable {
    public let defaultGroupID: UUID
    public var groups: [PinGroup]
    public var pins: [PinItem]
    public var selectedPinIDs: Set<UUID>
    public var soloSnapshot: SoloSnapshot?

    public init(
        defaultGroupID: UUID = UUID(),
        groups: [PinGroup]? = nil,
        pins: [PinItem] = [],
        selectedPinIDs: Set<UUID> = [],
        soloSnapshot: SoloSnapshot? = nil
    ) {
        self.defaultGroupID = defaultGroupID
        var resolvedGroups = groups ?? [PinGroup(id: defaultGroupID, name: "Default", isVisible: true, accentHex: "#2E7CF6")]
        if !resolvedGroups.contains(where: { $0.id == defaultGroupID }) {
            resolvedGroups.insert(PinGroup(id: defaultGroupID, name: "Default", isVisible: true, accentHex: "#2E7CF6"), at: 0)
        }
        self.groups = resolvedGroups
        let validGroupIDs = Set(resolvedGroups.map(\.id))
        let sanitizedPins = pins.map { pin -> PinItem in
            var copy = pin
            if !validGroupIDs.contains(copy.groupID) {
                copy.groupID = defaultGroupID
            }
            copy.zoom = PinItem.clampedZoom(copy.zoom)
            copy.opacity = PinItem.clampedOpacity(copy.opacity)
            copy.rotationQuarterTurns = PinItem.normalizedQuarterTurns(copy.rotationQuarterTurns)
            return copy
        }
        self.pins = sanitizedPins
        let validIDs = Set(sanitizedPins.map(\.id))
        self.selectedPinIDs = selectedPinIDs.intersection(validIDs)
        if let soloSnapshot, validIDs.contains(soloSnapshot.soloPinID) {
            self.soloSnapshot = soloSnapshot
        } else {
            self.soloSnapshot = nil
        }
    }

    public var activeSoloPinID: UUID? {
        soloSnapshot?.soloPinID
    }

    public func pin(id: UUID) -> PinItem? {
        pins.first(where: { $0.id == id })
    }

    public func group(id: UUID) -> PinGroup? {
        groups.first(where: { $0.id == id })
    }

    public func pins(inGroup groupID: UUID) -> [PinItem] {
        pins.filter { $0.groupID == groupID }
    }

    public func isEffectivelyVisible(pinID: UUID) -> Bool {
        guard let pin = pin(id: pinID),
              let group = group(id: pin.groupID) else {
            return false
        }
        return pin.isVisible && group.isVisible
    }
}

public enum PinWorkspaceAction: Hashable, Sendable {
    case addPin(PinItem)
    case removePins(Set<UUID>)
    case movePin(id: UUID, origin: DisplayPoint)
    case movePinsBy(ids: Set<UUID>, delta: DisplayPoint)
    case resizePin(id: UUID, size: DisplaySize)
    case setZoom(id: UUID, zoom: Double)
    case setOpacity(id: UUID, opacity: Double)
    case adjustOpacity(ids: Set<UUID>, delta: Double)
    case rotate90(ids: Set<UUID>, clockwise: Bool)
    case mirrorHorizontal(ids: Set<UUID>)
    case mirrorVertical(ids: Set<UUID>)
    case toggleTopmost(ids: Set<UUID>)
    case toggleClickThrough(ids: Set<UUID>)
    case setThumbnailMode(ids: Set<UUID>, mode: PinThumbnailMode)
    case toggleGrayscale(ids: Set<UUID>)
    case toggleColorInvert(ids: Set<UUID>)
    case setAlphaBackground(ids: Set<UUID>, mode: AlphaBackgroundMode)
    case cropPin(id: UUID, cropRect: PixelRect?)
    case updateColorCard(id: UUID, color: ManagedColor, label: String)
    case updateTextCard(id: UUID, text: String, fontSize: Double)
    case createGroup(id: UUID, name: String, accentHex: String)
    case renameGroup(id: UUID, name: String)
    case deleteGroup(id: UUID, movePinsToDefault: Bool)
    case movePins(ids: Set<UUID>, toGroup: UUID)
    case toggleGroupVisibility(id: UUID)
    case setPinVisibility(id: UUID, isVisible: Bool)
    case setAllVisible(Bool)
    case disableAllClickThrough
    case toggleSolo(pinID: UUID)
    case selectPins(Set<UUID>)
    case togglePinSelection(UUID)
    case clearSelection

    public static func createGroup(name: String, accentHex: String = "#2E7CF6") -> PinWorkspaceAction {
        .createGroup(id: UUID(), name: name, accentHex: accentHex)
    }
}

public enum PinWorkspaceReducer {
    public static func reducing(_ state: PinWorkspaceState, action: PinWorkspaceAction) -> PinWorkspaceState {
        var next = state
        reduce(&next, action: action)
        return next
    }

    public static func reduce(_ state: inout PinWorkspaceState, action: PinWorkspaceAction) {
        switch action {
        case var .addPin(pin):
            if !state.groups.contains(where: { $0.id == pin.groupID }) {
                pin.groupID = state.defaultGroupID
            }
            pin.zoom = PinItem.clampedZoom(pin.zoom)
            pin.opacity = PinItem.clampedOpacity(pin.opacity)
            pin.rotationQuarterTurns = PinItem.normalizedQuarterTurns(pin.rotationQuarterTurns)
            if var snapshot = state.soloSnapshot, snapshot.soloPinID != pin.id {
                var updatedPrior = snapshot.priorPinVisibility
                updatedPrior[pin.id] = pin.isVisible
                snapshot = SoloSnapshot(
                    soloPinID: snapshot.soloPinID,
                    priorPinVisibility: updatedPrior,
                    priorGroupVisibility: snapshot.priorGroupVisibility
                )
                state.soloSnapshot = snapshot
                pin.isVisible = false
            }
            if let existingIndex = state.pins.firstIndex(where: { $0.id == pin.id }) {
                state.pins[existingIndex] = pin
            } else {
                state.pins.append(pin)
            }

        case let .removePins(ids):
            removePins(ids, in: &state)

        case let .movePin(id, origin):
            guard origin.x.isFinite, origin.y.isFinite else { return }
            mutatePin(id, in: &state) { pin in
                pin.frame.origin = origin
            }

        case let .movePinsBy(ids, delta):
            guard delta.x.isFinite, delta.y.isFinite else { return }
            mutatePins(ids, in: &state) { pin in
                pin.frame.origin = DisplayPoint(
                    x: pin.frame.origin.x + delta.x,
                    y: pin.frame.origin.y + delta.y
                )
            }

        case let .resizePin(id, size):
            guard size.width.isFinite, size.height.isFinite else { return }
            mutatePin(id, in: &state) { pin in
                pin.frame.size = DisplaySize(width: max(1, size.width), height: max(1, size.height))
            }

        case let .setZoom(id, zoom):
            mutatePin(id, in: &state) { pin in
                pin.zoom = PinItem.clampedZoom(zoom)
            }

        case let .setOpacity(id, opacity):
            mutatePin(id, in: &state) { pin in
                pin.opacity = PinItem.clampedOpacity(opacity)
            }

        case let .adjustOpacity(ids, delta):
            guard delta.isFinite else { return }
            mutatePins(ids, in: &state) { pin in
                pin.opacity = PinItem.clampedOpacity(pin.opacity + delta)
            }

        case let .rotate90(ids, clockwise):
            let step = clockwise ? 1 : -1
            mutatePins(ids, in: &state) { pin in
                pin.rotationQuarterTurns = PinItem.normalizedQuarterTurns(pin.rotationQuarterTurns + step)
            }

        case let .mirrorHorizontal(ids):
            mutatePins(ids, in: &state) { pin in
                pin.mirroredHorizontally.toggle()
            }

        case let .mirrorVertical(ids):
            mutatePins(ids, in: &state) { pin in
                pin.mirroredVertically.toggle()
            }

        case let .toggleTopmost(ids):
            mutatePins(ids, in: &state) { pin in
                pin.isTopmost.toggle()
            }

        case let .toggleClickThrough(ids):
            mutatePins(ids, in: &state) { pin in
                pin.isClickThrough.toggle()
            }

        case let .setThumbnailMode(ids, mode):
            mutatePins(ids, in: &state) { pin in
                pin.thumbnailMode = mode
            }

        case let .toggleGrayscale(ids):
            mutateImagePresentation(ids, in: &state) { presentation in
                presentation.grayscale.toggle()
            }

        case let .toggleColorInvert(ids):
            mutateImagePresentation(ids, in: &state) { presentation in
                presentation.colorInverted.toggle()
            }

        case let .setAlphaBackground(ids, mode):
            mutatePins(ids, in: &state) { pin in
                pin.alphaBackground = mode
                if case .image(let data, let size, let scale, let gamut, let nodes, var presentation) = pin.content {
                    presentation.alphaBackground = mode
                    pin.content = .image(
                        imageData: data,
                        logicalSize: size,
                        scaleFactor: scale,
                        colorGamut: gamut,
                        nodes: nodes,
                        presentation: presentation
                    )
                }
            }

        case let .cropPin(id, cropRect):
            mutatePin(id, in: &state) { pin in
                guard case .image(let data, let size, let scale, let gamut, let nodes, var presentation) = pin.content else {
                    return
                }
                if let cropRect {
                    let bounds = DisplayCoordinateSpace.toPixelSize(size, scale: scale)
                    let clamped = clampedCropRect(cropRect, within: bounds)
                    guard !clamped.isEmpty else { return }
                    presentation.cropRect = clamped
                } else {
                    presentation.cropRect = nil
                }
                pin.content = .image(
                    imageData: data,
                    logicalSize: size,
                    scaleFactor: scale,
                    colorGamut: gamut,
                    nodes: nodes,
                    presentation: presentation
                )
            }

        case let .updateColorCard(id, color, label):
            mutatePin(id, in: &state) { pin in
                guard case .colorCard = pin.content else { return }
                pin.content = .colorCard(color: color, label: label)
            }

        case let .updateTextCard(id, text, fontSize):
            mutatePin(id, in: &state) { pin in
                guard case .textCard = pin.content else { return }
                pin.content = .textCard(text: text, fontSize: min(max(fontSize, 8), 160))
            }

        case let .createGroup(id, name, accentHex):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !state.groups.contains(where: { $0.id == id }) else {
                return
            }
            state.groups.append(PinGroup(id: id, name: trimmed, isVisible: true, accentHex: accentHex))

        case let .renameGroup(id, name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let index = state.groups.firstIndex(where: { $0.id == id }) else {
                return
            }
            state.groups[index].name = trimmed

        case let .deleteGroup(id, movePinsToDefault):
            guard id != state.defaultGroupID,
                  let groupIndex = state.groups.firstIndex(where: { $0.id == id }) else {
                return
            }
            if movePinsToDefault {
                for index in state.pins.indices where state.pins[index].groupID == id {
                    state.pins[index].groupID = state.defaultGroupID
                }
                if let soloID = state.soloSnapshot?.soloPinID,
                   state.pin(id: soloID)?.groupID == state.defaultGroupID,
                   let defaultIdx = state.groups.firstIndex(where: { $0.id == state.defaultGroupID }) {
                    state.groups[defaultIdx].isVisible = true
                }
            } else {
                let idsInGroup = Set(state.pins.filter { $0.groupID == id }.map(\.id))
                removePins(idsInGroup, in: &state)
            }
            state.groups.remove(at: groupIndex)

        case let .movePins(ids, toGroup):
            guard state.groups.contains(where: { $0.id == toGroup }) else { return }
            mutatePins(ids, in: &state) { pin in
                pin.groupID = toGroup
            }
            if let soloID = state.soloSnapshot?.soloPinID, ids.contains(soloID),
               let groupIndex = state.groups.firstIndex(where: { $0.id == toGroup }) {
                state.groups[groupIndex].isVisible = true
            }

        case let .toggleGroupVisibility(id):
            guard let index = state.groups.firstIndex(where: { $0.id == id }) else { return }
            if let soloID = state.soloSnapshot?.soloPinID,
               state.pin(id: soloID)?.groupID == id,
               state.groups[index].isVisible {
                return
            }
            state.groups[index].isVisible.toggle()

        case let .setPinVisibility(id, isVisible):
            mutatePin(id, in: &state) { pin in
                pin.isVisible = isVisible
            }

        case let .setAllVisible(visible):
            state.soloSnapshot = nil
            for index in state.groups.indices {
                state.groups[index].isVisible = visible
            }
            for index in state.pins.indices {
                state.pins[index].isVisible = visible
            }

        case .disableAllClickThrough:
            for index in state.pins.indices {
                state.pins[index].isClickThrough = false
            }

        case let .toggleSolo(pinID):
            handleToggleSolo(pinID: pinID, in: &state)

        case let .selectPins(ids):
            let existingIDs = Set(state.pins.map(\.id))
            state.selectedPinIDs = ids.intersection(existingIDs)

        case let .togglePinSelection(id):
            guard state.pins.contains(where: { $0.id == id }) else { return }
            if state.selectedPinIDs.contains(id) {
                state.selectedPinIDs.remove(id)
            } else {
                state.selectedPinIDs.insert(id)
            }

        case .clearSelection:
            state.selectedPinIDs.removeAll()
        }
    }

    private static func removePins(_ ids: Set<UUID>, in state: inout PinWorkspaceState) {
        guard !ids.isEmpty else { return }
        let removedSoloPin = state.soloSnapshot.map { ids.contains($0.soloPinID) } ?? false
        state.pins.removeAll { ids.contains($0.id) }
        state.selectedPinIDs.subtract(ids)
        if removedSoloPin, let snapshot = state.soloSnapshot {
            restoreVisibility(from: snapshot, in: &state)
            state.soloSnapshot = nil
        }
    }

    private static func handleToggleSolo(pinID: UUID, in state: inout PinWorkspaceState) {
        if let existing = state.soloSnapshot {
            if existing.soloPinID == pinID {
                restoreVisibility(from: existing, in: &state)
                state.soloSnapshot = nil
                return
            }
            guard let targetPin = state.pin(id: pinID) else { return }
            restoreVisibility(from: existing, in: &state)
            state.soloSnapshot = SoloSnapshot(
                soloPinID: pinID,
                priorPinVisibility: existing.priorPinVisibility,
                priorGroupVisibility: existing.priorGroupVisibility
            )
            applySoloVisibility(for: targetPin, in: &state)
            return
        }

        guard let targetPin = state.pin(id: pinID) else { return }
        let priorPins = Dictionary(uniqueKeysWithValues: state.pins.map { ($0.id, $0.isVisible) })
        let priorGroups = Dictionary(uniqueKeysWithValues: state.groups.map { ($0.id, $0.isVisible) })
        state.soloSnapshot = SoloSnapshot(
            soloPinID: pinID,
            priorPinVisibility: priorPins,
            priorGroupVisibility: priorGroups
        )
        applySoloVisibility(for: targetPin, in: &state)
    }

    private static func applySoloVisibility(for targetPin: PinItem, in state: inout PinWorkspaceState) {
        for index in state.pins.indices {
            state.pins[index].isVisible = (state.pins[index].id == targetPin.id)
        }
        if let groupIndex = state.groups.firstIndex(where: { $0.id == targetPin.groupID }) {
            state.groups[groupIndex].isVisible = true
        }
    }

    private static func restoreVisibility(from snapshot: SoloSnapshot, in state: inout PinWorkspaceState) {
        for index in state.pins.indices {
            state.pins[index].isVisible = snapshot.priorPinVisibility[state.pins[index].id] ?? true
        }
        for index in state.groups.indices {
            if let wasVisible = snapshot.priorGroupVisibility[state.groups[index].id] {
                state.groups[index].isVisible = wasVisible
            }
        }
    }

    private static func mutatePin(_ id: UUID, in state: inout PinWorkspaceState, _ body: (inout PinItem) -> Void) {
        guard let index = state.pins.firstIndex(where: { $0.id == id }) else { return }
        body(&state.pins[index])
    }

    private static func mutatePins(_ ids: Set<UUID>, in state: inout PinWorkspaceState, _ body: (inout PinItem) -> Void) {
        guard !ids.isEmpty else { return }
        for index in state.pins.indices where ids.contains(state.pins[index].id) {
            body(&state.pins[index])
        }
    }

    private static func mutateImagePresentation(
        _ ids: Set<UUID>,
        in state: inout PinWorkspaceState,
        _ body: (inout CanvasPresentation) -> Void
    ) {
        mutatePins(ids, in: &state) { pin in
            guard case .image(let data, let size, let scale, let gamut, let nodes, var presentation) = pin.content else {
                return
            }
            body(&presentation)
            pin.content = .image(
                imageData: data,
                logicalSize: size,
                scaleFactor: scale,
                colorGamut: gamut,
                nodes: nodes,
                presentation: presentation
            )
        }
    }

    private static func clampedCropRect(_ rect: PixelRect, within bounds: PixelSize) -> PixelRect {
        let minX = min(max(0, rect.origin.x), bounds.width)
        let minY = min(max(0, rect.origin.y), bounds.height)
        let maxX = min(max(minX, rect.origin.x + rect.size.width), bounds.width)
        let maxY = min(max(minY, rect.origin.y + rect.size.height), bounds.height)
        return PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

public enum PinGeometry {
    public static func framePreservingTopLeft(
        currentFrame: PointRect,
        newSize: DisplaySize,
        clampTo visibleBounds: PointRect? = nil
    ) -> PointRect {
        let topY = currentFrame.origin.y + currentFrame.size.height
        let rawOrigin = DisplayPoint(x: currentFrame.origin.x, y: topY - newSize.height)
        let origin = clampedOrigin(rawOrigin, size: newSize, to: visibleBounds)
        return PointRect(origin: origin, size: newSize)
    }

    public static func framePreservingCenter(
        currentFrame: PointRect,
        newSize: DisplaySize,
        clampTo visibleBounds: PointRect? = nil
    ) -> PointRect {
        let centerX = currentFrame.origin.x + currentFrame.size.width / 2
        let centerY = currentFrame.origin.y + currentFrame.size.height / 2
        let rawOrigin = DisplayPoint(
            x: centerX - newSize.width / 2,
            y: centerY - newSize.height / 2
        )
        let origin = clampedOrigin(rawOrigin, size: newSize, to: visibleBounds)
        return PointRect(origin: origin, size: newSize)
    }

    public static func resizedDisplaySize(
        startSize: DisplaySize,
        deltaX: Double,
        deltaY: Double,
        lockAspectRatio: Bool,
        minDimension: Double = 44
    ) -> DisplaySize {
        let safeMin = minDimension.isFinite ? max(1, minDimension) : 44
        let dx = deltaX.isFinite ? deltaX : 0
        let dy = deltaY.isFinite ? deltaY : 0
        let candidateW = startSize.width + dx
        let candidateH = startSize.height - dy

        if lockAspectRatio, startSize.width > 0, startSize.height > 0 {
            let relX = abs(dx / startSize.width)
            let relY = abs(-dy / startSize.height)
            let chosenScale = relX >= relY
                ? (candidateW / startSize.width)
                : (candidateH / startSize.height)
            let minScale = max(safeMin / startSize.width, safeMin / startSize.height)
            let scale = max(minScale, chosenScale)
            return DisplaySize(
                width: startSize.width * scale,
                height: startSize.height * scale
            )
        }

        return DisplaySize(
            width: max(safeMin, candidateW),
            height: max(safeMin, candidateH)
        )
    }

    private static func clampedOrigin(
        _ origin: DisplayPoint,
        size: DisplaySize,
        to visibleBounds: PointRect?
    ) -> DisplayPoint {
        guard let bounds = visibleBounds, !bounds.isEmpty else {
            return origin
        }
        let maxOriginX = max(bounds.minX, bounds.maxX - size.width)
        let maxOriginY = max(bounds.minY, bounds.maxY - size.height)
        return DisplayPoint(
            x: min(max(origin.x, bounds.minX), maxOriginX),
            y: min(max(origin.y, bounds.minY), maxOriginY)
        )
    }
}
