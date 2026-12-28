import Foundation

public enum CaptureKind: String, Codable, Hashable, Sendable, CaseIterable {
    case region
    case window
    case element
    case whiteboard
    case clipboard
    case file
}

public struct CaptureSourceMetadata: Codable, Hashable, Sendable {
    public var captureKind: CaptureKind
    public var windowID: UInt32?
    public var windowTitle: String?
    public var ownerBundleID: String?
    public var sourceRect: PointRect
    public var includedCursor: Bool
    public var capturedAt: Date

    public init(
        captureKind: CaptureKind,
        windowID: UInt32? = nil,
        windowTitle: String? = nil,
        ownerBundleID: String? = nil,
        sourceRect: PointRect = .zero,
        includedCursor: Bool = false,
        capturedAt: Date = Date()
    ) {
        self.captureKind = captureKind
        self.windowID = windowID
        self.windowTitle = windowTitle
        self.ownerBundleID = ownerBundleID
        self.sourceRect = sourceRect
        self.includedCursor = includedCursor
        self.capturedAt = capturedAt
    }
}

public struct AnnotationDocument: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var logicalSize: DisplaySize
    public var scaleFactor: ScaleFactor
    public var colorGamut: ColorGamut
    public var sourceMetadata: CaptureSourceMetadata
    public var nodes: [AnnotationNode]
    public var presentation: CanvasPresentation

    public init(
        id: UUID = UUID(),
        logicalSize: DisplaySize,
        scaleFactor: ScaleFactor = .retina2x,
        colorGamut: ColorGamut = .displayP3,
        sourceMetadata: CaptureSourceMetadata,
        nodes: [AnnotationNode] = [],
        presentation: CanvasPresentation = CanvasPresentation()
    ) {
        self.id = id
        self.logicalSize = logicalSize
        self.scaleFactor = scaleFactor
        self.colorGamut = colorGamut
        self.sourceMetadata = sourceMetadata
        self.nodes = nodes
        self.presentation = presentation
    }

    public var pixelSize: PixelSize {
        DisplayCoordinateSpace.toPixelSize(logicalSize, scale: scaleFactor)
    }

    public var orderedNodes: [AnnotationNode] {
        nodes.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.zIndex != rhs.element.zIndex {
                    return lhs.element.zIndex < rhs.element.zIndex
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    public var requiresRenderingForAnalysis: Bool {
        !nodes.isEmpty
            || presentation.cropRect != nil
            || presentation.grayscale
            || presentation.colorInverted
            || presentation.whiteboardMode != .none
    }
}

public struct DocumentEditor: Codable, Hashable, Sendable {
    private var history: [AnnotationDocument]
    public private(set) var currentStep: Int
    public let maxHistorySteps: Int

    public init(document: AnnotationDocument, maxHistorySteps: Int = 500) {
        self.history = [document]
        self.currentStep = 0
        self.maxHistorySteps = max(2, maxHistorySteps)
    }

    public var document: AnnotationDocument {
        history[currentStep]
    }

    public var historyCount: Int {
        history.count
    }

    public var canUndo: Bool {
        currentStep > 0
    }

    public var canRedo: Bool {
        currentStep < history.count - 1
    }

    public func snapshot(atStep step: Int) -> AnnotationDocument {
        let clamped = min(max(step, 0), history.count - 1)
        return history[clamped]
    }

    @discardableResult
    public mutating func jumpToStep(_ step: Int) -> AnnotationDocument {
        currentStep = min(max(step, 0), history.count - 1)
        return document
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard canUndo else { return false }
        currentStep -= 1
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard canRedo else { return false }
        currentStep += 1
        return true
    }

    @discardableResult
    public mutating func addNode(_ node: AnnotationNode) -> UUID {
        var next = document
        var inserted = node
        let nextZ = (next.nodes.map(\.zIndex).max() ?? -1) + 1
        inserted.zIndex = max(inserted.zIndex, nextZ)
        if let existingIndex = next.nodes.firstIndex(where: { $0.id == inserted.id }) {
            next.nodes[existingIndex] = inserted
        } else {
            next.nodes.append(inserted)
        }
        commit(next)
        return inserted.id
    }

    @discardableResult
    public mutating func recolorNodes(ids: Set<UUID>, color: ManagedColor) -> Bool {
        guard !ids.isEmpty else { return false }
        var next = document
        var changed = false
        for index in next.nodes.indices where ids.contains(next.nodes[index].id) {
            let updated = next.nodes[index].geometry.recolored(with: color)
            if updated != next.nodes[index].geometry {
                next.nodes[index].geometry = updated
                changed = true
            }
        }
        guard changed else { return false }
        return commit(next)
    }

    @discardableResult
    public mutating func updateNode(_ node: AnnotationNode) -> Bool {
        var next = document
        guard let index = next.nodes.firstIndex(where: { $0.id == node.id }) else {
            return false
        }
        next.nodes[index] = AnnotationNode(
            id: node.id,
            zIndex: node.zIndex,
            rotationRadians: node.rotationRadians,
            opacity: node.opacity,
            geometry: node.geometry
        )
        return commit(next)
    }

    @discardableResult
    public mutating func removeNodes(ids: Set<UUID>) -> Int {
        guard !ids.isEmpty else { return 0 }
        var next = document
        let before = next.nodes.count
        next.nodes.removeAll { ids.contains($0.id) }
        let removed = before - next.nodes.count
        guard removed > 0 else { return 0 }
        commit(next)
        return removed
    }

    @discardableResult
    public mutating func moveNodes(ids: Set<UUID>, dx: Double, dy: Double) -> Bool {
        guard !ids.isEmpty, dx != 0 || dy != 0 else { return false }
        var next = document
        var moved = false
        for index in next.nodes.indices where ids.contains(next.nodes[index].id) {
            next.nodes[index].geometry = next.nodes[index].geometry.translated(dx: dx, dy: dy)
            moved = true
        }
        guard moved else { return false }
        return commit(next)
    }

    @discardableResult
    public mutating func rotateNode(id: UUID, radians: Double) -> Bool {
        var next = document
        guard let index = next.nodes.firstIndex(where: { $0.id == id }),
              next.nodes[index].geometry.toolKind.supportsRotation else {
            return false
        }
        next.nodes[index].rotationRadians = radians
        return commit(next)
    }

    @discardableResult
    public mutating func setOpacity(id: UUID, opacity: Double) -> Bool {
        var next = document
        guard let index = next.nodes.firstIndex(where: { $0.id == id }) else {
            return false
        }
        next.nodes[index].opacity = min(max(opacity, 0.05), 1.0)
        return commit(next)
    }

    @discardableResult
    public mutating func bringToFront(id: UUID) -> Bool {
        var next = document
        guard let index = next.nodes.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let maxZ = next.nodes.map(\.zIndex).max() ?? 0
        if next.nodes[index].zIndex == maxZ && next.nodes.filter({ $0.zIndex == maxZ }).count == 1 {
            return false
        }
        next.nodes[index].zIndex = maxZ + 1
        return commit(next)
    }

    @discardableResult
    public mutating func sendToBack(id: UUID) -> Bool {
        var next = document
        guard let index = next.nodes.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let minZ = next.nodes.map(\.zIndex).min() ?? 0
        if next.nodes[index].zIndex == minZ && next.nodes.filter({ $0.zIndex == minZ }).count == 1 {
            return false
        }
        next.nodes[index].zIndex = minZ - 1
        return commit(next)
    }

    public func nextCounterNumber() -> Int {
        var maxNumber = 0
        for node in document.nodes {
            if case let .counter(_, number, _, _, _) = node.geometry {
                maxNumber = max(maxNumber, number)
            }
        }
        return maxNumber + 1
    }

    @discardableResult
    public mutating func updatePresentation(_ presentation: CanvasPresentation) -> Bool {
        var next = document
        next.presentation = presentation
        return commit(next)
    }

    @discardableResult
    public mutating func updatePresentation(_ transform: (inout CanvasPresentation) -> Void) -> Bool {
        var next = document
        transform(&next.presentation)
        return commit(next)
    }

    public mutating func rebase(originDeltaX dx: Double, originDeltaY dy: Double, newLogicalSize: DisplaySize) {
        let shouldTranslate = dx != 0 || dy != 0
        for index in history.indices {
            var snapshot = history[index]
            if shouldTranslate {
                for nodeIndex in snapshot.nodes.indices {
                    snapshot.nodes[nodeIndex].geometry = snapshot.nodes[nodeIndex].geometry.translated(dx: dx, dy: dy)
                }
                snapshot.sourceMetadata.sourceRect.origin = DisplayPoint(
                    x: snapshot.sourceMetadata.sourceRect.origin.x - dx,
                    y: snapshot.sourceMetadata.sourceRect.origin.y - dy
                )
                if let crop = snapshot.presentation.cropRect {
                    let s = snapshot.scaleFactor.rawValue
                    let pxDX = Int((dx * s).rounded())
                    let pxDY = Int((dy * s).rounded())
                    let newBounds = DisplayCoordinateSpace.toPixelSize(newLogicalSize, scale: snapshot.scaleFactor)
                    let minX = min(max(0, crop.origin.x + pxDX), newBounds.width)
                    let minY = min(max(0, crop.origin.y + pxDY), newBounds.height)
                    let maxX = min(max(minX, crop.origin.x + crop.size.width + pxDX), newBounds.width)
                    let maxY = min(max(minY, crop.origin.y + crop.size.height + pxDY), newBounds.height)
                    let rebasedCrop = PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                    snapshot.presentation.cropRect = rebasedCrop.isEmpty ? nil : rebasedCrop
                }
            }
            snapshot.logicalSize = newLogicalSize
            snapshot.sourceMetadata.sourceRect.size = newLogicalSize
            history[index] = snapshot
        }
    }

    @discardableResult
    public mutating func applyRemoteDocument(_ remote: AnnotationDocument) -> Bool {
        let current = document
        guard remote != current else { return false }

        let currentByID = Dictionary(current.nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let remoteByID = Dictionary(remote.nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

        let newlyAddedRemoteNodes: [AnnotationNode] = remote.nodes.filter { currentByID[$0.id] == nil }
        let updatedExistingRemoteNodes: [AnnotationNode] = remote.nodes.filter { node in
            if let existing = currentByID[node.id] {
                return existing != node
            }
            return false
        }
        let removedIDs = Set(currentByID.keys).subtracting(remoteByID.keys)
        let presentationChanged = remote.presentation != current.presentation

        for index in history.indices {
            if index == currentStep {
                history[index] = remote
                continue
            }
            var snapshot = history[index]
            if !removedIDs.isEmpty {
                snapshot.nodes.removeAll { removedIDs.contains($0.id) }
            }
            for remoteNode in newlyAddedRemoteNodes {
                if let existingIndex = snapshot.nodes.firstIndex(where: { $0.id == remoteNode.id }) {
                    snapshot.nodes[existingIndex] = remoteNode
                } else {
                    snapshot.nodes.append(remoteNode)
                }
            }
            for remoteNode in updatedExistingRemoteNodes {
                if let existingIndex = snapshot.nodes.firstIndex(where: { $0.id == remoteNode.id }) {
                    snapshot.nodes[existingIndex] = remoteNode
                }
            }
            if presentationChanged {
                snapshot.presentation = remote.presentation
            }
            snapshot.logicalSize = remote.logicalSize
            snapshot.scaleFactor = remote.scaleFactor
            snapshot.colorGamut = remote.colorGamut
            history[index] = snapshot
        }
        return true
    }

    public func hitTest(point: DisplayPoint, tolerance: Double = 6.0) -> UUID? {
        let effectiveTolerance = max(0, tolerance)
        for node in document.orderedNodes.reversed() {
            if Self.nodeContains(node, point: point, tolerance: effectiveTolerance) {
                return node.id
            }
        }
        return nil
    }

    public func selectNodes(inLassoPolygon polygon: [DisplayPoint]) -> Set<UUID> {
        guard polygon.count >= 3 else { return [] }
        var selected: Set<UUID> = []
        for node in document.nodes {
            let bounds = node.geometry.boundingRect
            let center = DisplayPoint(x: bounds.midX, y: bounds.midY)
            let samplePoints: [DisplayPoint] = [
                center,
                Self.rotate(DisplayPoint(x: bounds.minX, y: bounds.minY), around: center, radians: node.rotationRadians),
                Self.rotate(DisplayPoint(x: bounds.maxX, y: bounds.minY), around: center, radians: node.rotationRadians),
                Self.rotate(DisplayPoint(x: bounds.maxX, y: bounds.maxY), around: center, radians: node.rotationRadians),
                Self.rotate(DisplayPoint(x: bounds.minX, y: bounds.maxY), around: center, radians: node.rotationRadians)
            ]
            if samplePoints.contains(where: { Self.pointInPolygon($0, polygon: polygon) }) {
                selected.insert(node.id)
            }
        }
        return selected
    }

    public static func pointInPolygon(_ point: DisplayPoint, polygon: [DisplayPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i]
            let pj = polygon[j]
            if distanceToSegment(point: point, start: pj, end: pi) <= 1e-6 {
                return true
            }
            if (pi.y > point.y) != (pj.y > point.y) {
                let intersectX = (pj.x - pi.x) * (point.y - pi.y) / (pj.y - pi.y) + pi.x
                if point.x < intersectX {
                    inside.toggle()
                }
            }
            j = i
        }
        return inside
    }

    @discardableResult
    private mutating func commit(_ next: AnnotationDocument) -> Bool {
        guard next != document else { return false }
        if currentStep < history.count - 1 {
            history.removeSubrange((currentStep + 1)...)
        }
        history.append(next)
        if history.count > maxHistorySteps {
            let overflow = history.count - maxHistorySteps
            history.removeFirst(overflow)
        }
        currentStep = history.count - 1
        return true
    }

    private static func rotate(_ point: DisplayPoint, around center: DisplayPoint, radians: Double) -> DisplayPoint {
        guard radians != 0 else { return point }
        let dx = point.x - center.x
        let dy = point.y - center.y
        let cosA = cos(radians)
        let sinA = sin(radians)
        return DisplayPoint(
            x: center.x + dx * cosA - dy * sinA,
            y: center.y + dx * sinA + dy * cosA
        )
    }

    private static func nodeContains(_ node: AnnotationNode, point: DisplayPoint, tolerance: Double) -> Bool {
        let bounds = node.geometry.boundingRect
        let center = DisplayPoint(x: bounds.midX, y: bounds.midY)
        let local = rotate(point, around: center, radians: -node.rotationRadians)

        switch node.geometry {
        case let .rectangle(rect, _, style, fillColor):
            let pad = tolerance + style.lineWidth / 2
            let inOuter = rect.insetBy(dx: -pad, dy: -pad).contains(local)
            guard inOuter else { return false }
            if fillColor != nil || rect.size.width <= pad * 2.5 || rect.size.height <= pad * 2.5 {
                return true
            }
            let inner = rect.insetBy(dx: pad, dy: pad)
            return !inner.contains(local)
        case let .ellipse(rect, style, fillColor):
            let pad = tolerance + style.lineWidth / 2
            guard ellipseContains(local, rect: rect, padding: pad) else { return false }
            if fillColor != nil || rect.size.width <= pad * 2.5 || rect.size.height <= pad * 2.5 {
                return true
            }
            return !ellipseContains(local, rect: rect, padding: -pad)
        case let .line(start, end, style):
            return distanceToSegment(point: local, start: start, end: end) <= tolerance + style.lineWidth / 2
        case let .arrow(start, end, _, style):
            let headReach = max(tolerance + style.lineWidth / 2, style.lineWidth * 1.5)
            return distanceToSegment(point: local, start: start, end: end) <= headReach
        case let .lineStrip(points, style), let .pencil(points, style):
            return polylineContains(local, points: points, threshold: tolerance + style.lineWidth / 2)
        case let .marker(region, _), let .mosaic(region, _), let .blur(region, _), let .spotlight(region, _), let .eraser(region):
            return maskedRegionContains(local, region: region, tolerance: tolerance)
        case .text:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(local)
        case let .counter(center, _, radius, _, _), let .magnify(center, radius, _, _):
            return hypot(local.x - center.x, local.y - center.y) <= radius + tolerance
        }
    }

    private static func maskedRegionContains(_ point: DisplayPoint, region: MaskedRegionGeometry, tolerance: Double) -> Bool {
        switch region {
        case let .rectangle(rect):
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case let .ellipse(rect):
            return ellipseContains(point, rect: rect, padding: tolerance)
        case let .stroke(points, width):
            return polylineContains(point, points: points, threshold: width / 2 + tolerance)
        }
    }

    private static func ellipseContains(_ point: DisplayPoint, rect: PointRect, padding: Double) -> Bool {
        let rx = rect.size.width / 2 + padding
        let ry = rect.size.height / 2 + padding
        guard rx > 0, ry > 0 else { return false }
        let nx = (point.x - rect.midX) / rx
        let ny = (point.y - rect.midY) / ry
        return nx * nx + ny * ny <= 1.0
    }

    private static func polylineContains(_ point: DisplayPoint, points: [DisplayPoint], threshold: Double) -> Bool {
        guard let first = points.first else { return false }
        if points.count == 1 {
            return hypot(point.x - first.x, point.y - first.y) <= threshold
        }
        for i in 0..<(points.count - 1) {
            if distanceToSegment(point: point, start: points[i], end: points[i + 1]) <= threshold {
                return true
            }
        }
        return false
    }

    private static func distanceToSegment(point: DisplayPoint, start: DisplayPoint, end: DisplayPoint) -> Double {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lenSq = dx * dx + dy * dy
        if lenSq <= 1e-12 {
            return hypot(point.x - start.x, point.y - start.y)
        }
        let t = min(max(((point.x - start.x) * dx + (point.y - start.y) * dy) / lenSq, 0), 1)
        let projX = start.x + t * dx
        let projY = start.y + t * dy
        return hypot(point.x - projX, point.y - projY)
    }
}
