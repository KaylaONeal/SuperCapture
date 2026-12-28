import Foundation

public enum CaptureMode: String, Codable, Hashable, Sendable, CaseIterable {
    case region
    case activeWindow
    case superSnip
    case whiteboard
    case transparentWhiteboard
    case repeatLast
    case refresh
}

public struct CaptureConfig: Codable, Hashable, Sendable {
    public var mode: CaptureMode
    public var delaySeconds: Int
    public var includeCursor: Bool
    public var preferredUnit: SizeUnit
    public var aspectRatio: AspectRatioConstraint
    public var whiteboardSize: DisplaySize
    public var whiteboardBackground: ManagedColor
    public var targetRect: PointRect?
    public var refreshMetadata: CaptureSourceMetadata?
    public var displayID: UInt32?

    public init(
        mode: CaptureMode = .region,
        delaySeconds: Int = 0,
        includeCursor: Bool = false,
        preferredUnit: SizeUnit = .pixels,
        aspectRatio: AspectRatioConstraint = .free,
        whiteboardSize: DisplaySize = DisplaySize(width: 960, height: 640),
        whiteboardBackground: ManagedColor = .studioAlabaster,
        targetRect: PointRect? = nil,
        refreshMetadata: CaptureSourceMetadata? = nil,
        displayID: UInt32? = nil
    ) {
        self.mode = mode
        self.delaySeconds = max(0, min(delaySeconds, 30))
        self.includeCursor = includeCursor
        self.preferredUnit = preferredUnit
        self.aspectRatio = aspectRatio
        self.whiteboardSize = whiteboardSize
        self.whiteboardBackground = whiteboardBackground
        self.targetRect = targetRect
        self.refreshMetadata = refreshMetadata
        self.displayID = displayID
    }
}

public struct DetectedTarget: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let kind: CaptureKind
    public let title: String
    public let ownerBundleID: String?
    public let windowID: UInt32?
    public let frame: PointRect
    public let hierarchy: [DetectedTarget]

    public init(
        id: String,
        kind: CaptureKind,
        title: String,
        ownerBundleID: String? = nil,
        windowID: UInt32? = nil,
        frame: PointRect,
        hierarchy: [DetectedTarget] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.ownerBundleID = ownerBundleID
        self.windowID = windowID
        self.frame = frame
        self.hierarchy = hierarchy
    }

    public func hierarchyChain(
        containing point: DisplayPoint,
        includeElements: Bool
    ) -> [DetectedTarget] {
        guard frame.contains(point) else { return [] }
        if !includeElements && kind == .element {
            return []
        }
        var chain: [DetectedTarget] = [self]
        if includeElements {
            for child in hierarchy {
                let nested = child.hierarchyChain(containing: point, includeElements: true)
                if !nested.isEmpty {
                    chain.append(contentsOf: nested)
                    break
                }
            }
        }
        return chain
    }
}

public struct SelectionState: Codable, Hashable, Sendable {
    public var rect: PointRect
    public var anchorPoint: DisplayPoint?
    public var cursorPoint: DisplayPoint
    public var unit: SizeUnit
    public var aspectRatio: AspectRatioConstraint
    public var activeTarget: DetectedTarget?
    public var targetChain: [DetectedTarget]
    public var targetChainIndex: Int
    public var isSuperSnipActive: Bool
    public var isDragging: Bool
    public var hasCustomSelection: Bool

    public init(
        rect: PointRect = .zero,
        anchorPoint: DisplayPoint? = nil,
        cursorPoint: DisplayPoint = .zero,
        unit: SizeUnit = .pixels,
        aspectRatio: AspectRatioConstraint = .free,
        activeTarget: DetectedTarget? = nil,
        targetChain: [DetectedTarget] = [],
        targetChainIndex: Int = 0,
        isSuperSnipActive: Bool = false,
        isDragging: Bool = false,
        hasCustomSelection: Bool = false
    ) {
        self.rect = rect
        self.anchorPoint = anchorPoint
        self.cursorPoint = cursorPoint
        self.unit = unit
        self.aspectRatio = aspectRatio
        self.activeTarget = activeTarget
        self.targetChain = targetChain
        self.targetChainIndex = targetChainIndex
        self.isSuperSnipActive = isSuperSnipActive
        self.isDragging = isDragging
        self.hasCustomSelection = hasCustomSelection
    }

    public func formattedDimensions(scale: ScaleFactor) -> String {
        DisplayCoordinateSpace.formattedDimensions(for: rect, unit: unit, scale: scale)
    }
}

public enum CapturePhase: Codable, Hashable, Sendable {
    case idle
    case countdown(remainingSeconds: Int, pendingConfig: CaptureConfig)
    case selecting(SelectionState)
    case annotating(document: AnnotationDocument)
    case failed(String)
}

public struct CaptureSessionState: Codable, Hashable, Sendable {
    public var phase: CapturePhase
    public var activeConfig: CaptureConfig
    public var display: DisplayDescriptor
    public var channel: DistributionChannel
    public var detectedTargets: [DetectedTarget]
    public var lastCaptureConfig: CaptureConfig?
    public var lastSourceMetadata: CaptureSourceMetadata?

    public init(
        display: DisplayDescriptor,
        channel: DistributionChannel = .direct,
        preferredUnit: SizeUnit = .pixels,
        detectedTargets: [DetectedTarget] = []
    ) {
        self.phase = .idle
        self.activeConfig = CaptureConfig(preferredUnit: preferredUnit, displayID: display.id)
        self.display = display
        self.channel = channel
        self.detectedTargets = detectedTargets
        self.lastCaptureConfig = nil
        self.lastSourceMetadata = nil
    }
}

public enum CaptureSessionEffect: Equatable, Sendable {
    case none
    case startCountdownTimer(seconds: Int)
    case requestScreenCapture(CaptureSourceMetadata)
    case openedWhiteboard(AnnotationDocument)
}

public enum CaptureSessionAction: Sendable {
    case start(CaptureConfig, now: Date = Date())
    case launchWhiteboard(transparent: Bool, size: DisplaySize, background: ManagedColor = .studioAlabaster, now: Date = Date())
    case countdownTick(now: Date = Date())
    case updateDetectedTargets([DetectedTarget])
    case hover(DisplayPoint)
    case cycleTarget(step: Int)
    case beginDrag(DisplayPoint)
    case updateDrag(DisplayPoint)
    case endDrag
    case nudgeCursor(dxPixels: Int, dyPixels: Int)
    case nudgeSelection(dxPixels: Int, dyPixels: Int)
    case toggleUnit
    case setAspectRatio(AspectRatioConstraint)
    case toggleFixedAspectRatio(AspectRatioConstraint)
    case toggleSuperSnip
    case applyCustomSize(String)
    case confirmSelection(now: Date = Date())
    case repeatLastCapture(now: Date = Date())
    case refreshCapture(metadata: CaptureSourceMetadata, now: Date = Date())
    case cancel
}

public enum CaptureSessionReducer {
    @discardableResult
    public static func reduce(
        _ state: inout CaptureSessionState,
        action: CaptureSessionAction
    ) throws -> CaptureSessionEffect {
        switch action {
        case let .start(config, now):
            return try startCapture(&state, config: config, now: now)

        case let .launchWhiteboard(transparent, size, background, now):
            let config = CaptureConfig(
                mode: transparent ? .transparentWhiteboard : .whiteboard,
                preferredUnit: state.activeConfig.preferredUnit,
                whiteboardSize: size,
                whiteboardBackground: background,
                displayID: state.display.id
            )
            return try startCapture(&state, config: config, now: now)

        case let .countdownTick(now):
            guard case let .countdown(remaining, pending) = state.phase else {
                return .none
            }
            if remaining > 1 {
                state.phase = .countdown(remainingSeconds: remaining - 1, pendingConfig: pending)
                return .none
            }
            var immediate = pending
            immediate.delaySeconds = 0
            return try startCapture(&state, config: immediate, now: now)

        case let .updateDetectedTargets(targets):
            state.detectedTargets = targets
            if case var .selecting(selection) = state.phase, !selection.isDragging {
                refreshHoverTarget(&selection, at: selection.cursorPoint, state: state)
                state.phase = .selecting(selection)
            }
            return .none

        case let .hover(point):
            guard case var .selecting(selection) = state.phase else { return .none }
            selection.cursorPoint = point
            if !selection.isDragging {
                refreshHoverTarget(&selection, at: point, state: state)
            }
            state.phase = .selecting(selection)
            return .none

        case let .cycleTarget(step):
            guard case var .selecting(selection) = state.phase,
                  !selection.targetChain.isEmpty else {
                return .none
            }
            let count = selection.targetChain.count
            let nextIndex = ((selection.targetChainIndex + step) % count + count) % count
            selection.targetChainIndex = nextIndex
            let chosen = selection.targetChain[nextIndex]
            selection.activeTarget = chosen
            selection.hasCustomSelection = false
            selection.rect = DisplayCoordinateSpace.clamped(chosen.frame, to: state.display.logicalFrame)
            state.phase = .selecting(selection)
            return .none

        case let .beginDrag(point):
            guard case var .selecting(selection) = state.phase else { return .none }
            selection.cursorPoint = point
            selection.anchorPoint = point
            selection.isDragging = true
            selection.hasCustomSelection = true
            selection.activeTarget = nil
            selection.rect = PointRect(origin: point, size: .zero)
            state.phase = .selecting(selection)
            return .none

        case let .updateDrag(point):
            guard case var .selecting(selection) = state.phase,
                  selection.isDragging,
                  let anchor = selection.anchorPoint else {
                return .none
            }
            selection.cursorPoint = point
            let clamped = constrainedRectWithinBounds(
                anchor: anchor,
                current: point,
                constraint: selection.aspectRatio,
                bounds: state.display.logicalFrame
            )
            selection.rect = DisplayCoordinateSpace.pixelAligned(clamped, scale: state.display.scaleFactor)
            state.phase = .selecting(selection)
            return .none

        case .endDrag:
            guard case var .selecting(selection) = state.phase else { return .none }
            selection.isDragging = false
            selection.anchorPoint = nil
            if selection.rect.isEmpty {
                selection.hasCustomSelection = false
            }
            state.phase = .selecting(selection)
            return .none

        case let .nudgeCursor(dxPixels, dyPixels):
            guard case var .selecting(selection) = state.phase else { return .none }
            let moved = DisplayCoordinateSpace.nudge(
                selection.cursorPoint,
                dxPixels: dxPixels,
                dyPixels: dyPixels,
                scale: state.display.scaleFactor
            )
            let clampedPoint = DisplayPoint(
                x: min(max(moved.x, state.display.logicalFrame.minX), state.display.logicalFrame.maxX),
                y: min(max(moved.y, state.display.logicalFrame.minY), state.display.logicalFrame.maxY)
            )
            selection.cursorPoint = clampedPoint
            if selection.isDragging, let anchor = selection.anchorPoint {
                selection.rect = DisplayCoordinateSpace.pixelAligned(
                    constrainedRectWithinBounds(
                        anchor: anchor,
                        current: clampedPoint,
                        constraint: selection.aspectRatio,
                        bounds: state.display.logicalFrame
                    ),
                    scale: state.display.scaleFactor
                )
            } else {
                refreshHoverTarget(&selection, at: clampedPoint, state: state)
            }
            state.phase = .selecting(selection)
            return .none

        case let .nudgeSelection(dxPixels, dyPixels):
            guard case var .selecting(selection) = state.phase, !selection.rect.isEmpty else {
                return .none
            }
            let movedOrigin = DisplayCoordinateSpace.nudge(
                selection.rect.origin,
                dxPixels: dxPixels,
                dyPixels: dyPixels,
                scale: state.display.scaleFactor
            )
            let bounds = state.display.logicalFrame
            let clampedX = min(max(movedOrigin.x, bounds.minX), max(bounds.minX, bounds.maxX - selection.rect.size.width))
            let clampedY = min(max(movedOrigin.y, bounds.minY), max(bounds.minY, bounds.maxY - selection.rect.size.height))
            selection.rect = PointRect(origin: DisplayPoint(x: clampedX, y: clampedY), size: selection.rect.size)
            selection.activeTarget = nil
            selection.hasCustomSelection = true
            state.phase = .selecting(selection)
            return .none

        case .toggleUnit:
            let nextUnit: SizeUnit = state.activeConfig.preferredUnit == .pixels ? .points : .pixels
            state.activeConfig.preferredUnit = nextUnit
            if case var .selecting(selection) = state.phase {
                selection.unit = nextUnit
                state.phase = .selecting(selection)
            }
            return .none

        case let .setAspectRatio(ratio):
            state.activeConfig.aspectRatio = ratio
            if case var .selecting(selection) = state.phase {
                selection.aspectRatio = ratio
                applyAspectRatioToRect(&selection, bounds: state.display.logicalFrame, scale: state.display.scaleFactor)
                state.phase = .selecting(selection)
            }
            return .none

        case let .toggleFixedAspectRatio(ratio):
            let nextRatio: AspectRatioConstraint = state.activeConfig.aspectRatio == ratio ? .free : ratio
            state.activeConfig.aspectRatio = nextRatio
            if case var .selecting(selection) = state.phase {
                selection.aspectRatio = nextRatio
                applyAspectRatioToRect(&selection, bounds: state.display.logicalFrame, scale: state.display.scaleFactor)
                state.phase = .selecting(selection)
            }
            return .none

        case .toggleSuperSnip:
            guard case var .selecting(selection) = state.phase else { return .none }
            selection.isSuperSnipActive.toggle()
            if selection.isSuperSnipActive {
                selection.hasCustomSelection = false
                refreshHoverTarget(&selection, at: selection.cursorPoint, state: state)
            }
            state.phase = .selecting(selection)
            return .none

        case let .applyCustomSize(expression):
            guard case var .selecting(selection) = state.phase else { return .none }
            let parsedSize = try DisplayCoordinateSpace.parseRegionSize(
                expression,
                unit: selection.unit,
                scale: state.display.scaleFactor
            )
            let bounds = state.display.logicalFrame
            let targetWidth = min(parsedSize.width, bounds.size.width)
            let targetHeight = min(parsedSize.height, bounds.size.height)
            let originX: Double
            let originY: Double
            if selection.rect.isEmpty {
                originX = bounds.midX - targetWidth / 2
                originY = bounds.midY - targetHeight / 2
            } else {
                originX = min(max(selection.rect.origin.x, bounds.minX), bounds.maxX - targetWidth)
                originY = min(max(selection.rect.origin.y, bounds.minY), bounds.maxY - targetHeight)
            }
            selection.rect = DisplayCoordinateSpace.pixelAligned(
                PointRect(x: originX, y: originY, width: targetWidth, height: targetHeight),
                scale: state.display.scaleFactor
            )
            selection.activeTarget = nil
            selection.isDragging = false
            selection.hasCustomSelection = true
            state.phase = .selecting(selection)
            return .none

        case let .confirmSelection(now):
            guard case let .selecting(selection) = state.phase else {
                throw DomainError.emptySelection
            }
            guard !selection.rect.isEmpty else {
                throw DomainError.emptySelection
            }
            let target = selection.hasCustomSelection ? nil : selection.activeTarget
            let kind: CaptureKind = target?.kind ?? .region
            let metadata = CaptureSourceMetadata(
                captureKind: kind,
                windowID: target?.windowID,
                windowTitle: target?.title,
                ownerBundleID: target?.ownerBundleID,
                sourceRect: selection.rect,
                includedCursor: state.activeConfig.includeCursor,
                capturedAt: now
            )
            var savedConfig = state.activeConfig
            savedConfig.preferredUnit = selection.unit
            savedConfig.aspectRatio = selection.aspectRatio
            savedConfig.targetRect = selection.rect
            savedConfig.refreshMetadata = metadata
            state.lastCaptureConfig = savedConfig
            state.lastSourceMetadata = metadata

            let document = makeDocument(for: metadata, display: state.display, presentation: CanvasPresentation())
            state.phase = .annotating(document: document)
            return .requestScreenCapture(metadata)

        case let .repeatLastCapture(now):
            guard let lastConfig = state.lastCaptureConfig else {
                throw DomainError.emptySelection
            }
            if lastConfig.mode == .whiteboard || lastConfig.mode == .transparentWhiteboard {
                var immediate = lastConfig
                immediate.delaySeconds = 0
                return try startCapture(&state, config: immediate, now: now)
            }
            let metadata: CaptureSourceMetadata
            if let prior = state.lastSourceMetadata {
                metadata = CaptureSourceMetadata(
                    captureKind: prior.captureKind,
                    windowID: prior.windowID,
                    windowTitle: prior.windowTitle,
                    ownerBundleID: prior.ownerBundleID,
                    sourceRect: lastConfig.targetRect ?? prior.sourceRect,
                    includedCursor: lastConfig.includeCursor,
                    capturedAt: now
                )
            } else if let rect = lastConfig.targetRect, !rect.isEmpty {
                metadata = CaptureSourceMetadata(
                    captureKind: .region,
                    sourceRect: rect,
                    includedCursor: lastConfig.includeCursor,
                    capturedAt: now
                )
            } else {
                throw DomainError.emptySelection
            }
            state.activeConfig = lastConfig
            state.lastSourceMetadata = metadata
            let document = makeDocument(for: metadata, display: state.display, presentation: CanvasPresentation())
            state.phase = .annotating(document: document)
            return .requestScreenCapture(metadata)

        case let .refreshCapture(priorMetadata, now):
            guard !priorMetadata.sourceRect.isEmpty else {
                throw DomainError.emptySelection
            }
            let refreshed = CaptureSourceMetadata(
                captureKind: priorMetadata.captureKind,
                windowID: priorMetadata.windowID,
                windowTitle: priorMetadata.windowTitle,
                ownerBundleID: priorMetadata.ownerBundleID,
                sourceRect: priorMetadata.sourceRect,
                includedCursor: priorMetadata.includedCursor,
                capturedAt: now
            )
            state.lastSourceMetadata = refreshed
            let document = makeDocument(for: refreshed, display: state.display, presentation: CanvasPresentation())
            state.phase = .annotating(document: document)
            return .requestScreenCapture(refreshed)

        case .cancel:
            state.phase = .idle
            return .none
        }
    }

    private static func startCapture(
        _ state: inout CaptureSessionState,
        config: CaptureConfig,
        now: Date
    ) throws -> CaptureSessionEffect {
        if config.delaySeconds > 0 {
            state.activeConfig = config
            state.phase = .countdown(remainingSeconds: config.delaySeconds, pendingConfig: config)
            return .startCountdownTimer(seconds: config.delaySeconds)
        }

        switch config.mode {
        case .region, .superSnip:
            state.activeConfig = config
            let initialRect = config.targetRect ?? .zero
            let selection = SelectionState(
                rect: initialRect,
                cursorPoint: DisplayPoint(x: state.display.logicalFrame.midX, y: state.display.logicalFrame.midY),
                unit: config.preferredUnit,
                aspectRatio: config.aspectRatio,
                isSuperSnipActive: config.mode == .superSnip,
                hasCustomSelection: !initialRect.isEmpty
            )
            state.phase = .selecting(selection)
            return .none

        case .activeWindow:
            state.activeConfig = config
            let windowTarget = state.detectedTargets.first(where: { $0.kind == .window })
                ?? state.detectedTargets.first
            let rect = windowTarget.map { DisplayCoordinateSpace.clamped($0.frame, to: state.display.logicalFrame) }
                ?? state.display.logicalFrame
            let metadata = CaptureSourceMetadata(
                captureKind: .window,
                windowID: windowTarget?.windowID,
                windowTitle: windowTarget?.title,
                ownerBundleID: windowTarget?.ownerBundleID,
                sourceRect: rect,
                includedCursor: config.includeCursor,
                capturedAt: now
            )
            var saved = config
            saved.targetRect = rect
            saved.refreshMetadata = metadata
            state.lastCaptureConfig = saved
            state.lastSourceMetadata = metadata
            let document = makeDocument(for: metadata, display: state.display, presentation: CanvasPresentation())
            state.phase = .annotating(document: document)
            return .requestScreenCapture(metadata)

        case .whiteboard, .transparentWhiteboard:
            state.activeConfig = config
            let isTransparent = config.mode == .transparentWhiteboard
            let metadata = CaptureSourceMetadata(
                captureKind: .whiteboard,
                sourceRect: PointRect(origin: .zero, size: config.whiteboardSize),
                includedCursor: false,
                capturedAt: now
            )
            let presentation = CanvasPresentation(
                whiteboardMode: isTransparent ? .transparent : .opaque(config.whiteboardBackground),
                alphaBackground: isTransparent ? .checkerboard : .solid(config.whiteboardBackground)
            )
            let document = AnnotationDocument(
                logicalSize: config.whiteboardSize,
                scaleFactor: state.display.scaleFactor,
                colorGamut: gamut(for: state.display),
                sourceMetadata: metadata,
                presentation: presentation
            )
            state.lastCaptureConfig = config
            state.lastSourceMetadata = metadata
            state.phase = .annotating(document: document)
            return .openedWhiteboard(document)

        case .repeatLast:
            return try reduce(&state, action: .repeatLastCapture(now: now))

        case .refresh:
            guard let metadata = config.refreshMetadata ?? state.lastSourceMetadata else {
                throw DomainError.emptySelection
            }
            state.activeConfig = config
            return try reduce(&state, action: .refreshCapture(metadata: metadata, now: now))
        }
    }

    private static func refreshHoverTarget(
        _ selection: inout SelectionState,
        at point: DisplayPoint,
        state: CaptureSessionState
    ) {
        if selection.hasCustomSelection {
            return
        }
        let includeElements = DistributionPolicy.isSupported(.accessibilityElementHierarchy, in: state.channel)
        var chain: [DetectedTarget] = []
        for target in state.detectedTargets {
            let matched = target.hierarchyChain(containing: point, includeElements: includeElements)
            if !matched.isEmpty {
                chain = matched
                break
            }
        }
        selection.targetChain = chain
        if chain.isEmpty {
            selection.targetChainIndex = 0
            if selection.isSuperSnipActive {
                selection.activeTarget = nil
            }
            return
        }
        let defaultIndex = selection.isSuperSnipActive ? chain.count - 1 : 0
        selection.targetChainIndex = defaultIndex
        selection.activeTarget = chain[defaultIndex]
        if selection.isSuperSnipActive || selection.rect.isEmpty {
            selection.rect = DisplayCoordinateSpace.clamped(chain[defaultIndex].frame, to: state.display.logicalFrame)
        }
    }

    private static func constrainedRectWithinBounds(
        anchor: DisplayPoint,
        current: DisplayPoint,
        constraint: AspectRatioConstraint,
        bounds: PointRect
    ) -> PointRect {
        let clampedCurrent = DisplayPoint(
            x: min(max(current.x, bounds.minX), bounds.maxX),
            y: min(max(current.y, bounds.minY), bounds.maxY)
        )
        let raw = DisplayCoordinateSpace.constrainedRect(
            anchor: anchor,
            current: clampedCurrent,
            constraint: constraint
        )
        guard let ratio = constraint.ratio else {
            return DisplayCoordinateSpace.clamped(raw, to: bounds)
        }
        let dirX = clampedCurrent.x < anchor.x ? -1.0 : 1.0
        let dirY = clampedCurrent.y < anchor.y ? -1.0 : 1.0
        let maxAvailW = dirX < 0 ? max(0, anchor.x - bounds.minX) : max(0, bounds.maxX - anchor.x)
        let maxAvailH = dirY < 0 ? max(0, anchor.y - bounds.minY) : max(0, bounds.maxY - anchor.y)
        var w = min(raw.size.width, maxAvailW)
        var h = w / ratio
        if h > maxAvailH {
            h = maxAvailH
            w = h * ratio
        }
        return PointRect(x: anchor.x, y: anchor.y, width: dirX * w, height: dirY * h)
    }

    private static func applyAspectRatioToRect(
        _ selection: inout SelectionState,
        bounds: PointRect,
        scale: ScaleFactor
    ) {
        guard !selection.rect.isEmpty, let ratio = selection.aspectRatio.ratio else { return }
        let maxAvailW = max(0, bounds.maxX - selection.rect.origin.x)
        let maxAvailH = max(0, bounds.maxY - selection.rect.origin.y)
        var width = min(selection.rect.size.width, maxAvailW)
        var height = width / ratio
        if height > maxAvailH {
            height = maxAvailH
            width = height * ratio
        }
        let adjusted = PointRect(origin: selection.rect.origin, size: DisplaySize(width: width, height: height))
        selection.rect = DisplayCoordinateSpace.pixelAligned(adjusted, scale: scale)
    }

    private static func gamut(for display: DisplayDescriptor) -> ColorGamut {
        display.colorSpaceName.localizedCaseInsensitiveContains("P3") ? .displayP3 : .sRGB
    }

    private static func makeDocument(
        for metadata: CaptureSourceMetadata,
        display: DisplayDescriptor,
        presentation: CanvasPresentation
    ) -> AnnotationDocument {
        AnnotationDocument(
            logicalSize: metadata.sourceRect.size,
            scaleFactor: display.scaleFactor,
            colorGamut: gamut(for: display),
            sourceMetadata: metadata,
            presentation: presentation
        )
    }
}
