import Foundation

public enum CaptureActionBarPlacement: String, Equatable, Sendable {
    case belowSelection
    case aboveSelection
    case insideBottom
}

public struct CaptureActionBarLayoutResult: Equatable, Sendable {
    public let origin: DisplayPoint
    public let center: DisplayPoint
    public let placement: CaptureActionBarPlacement

    public init(origin: DisplayPoint, center: DisplayPoint, placement: CaptureActionBarPlacement) {
        self.origin = origin
        self.center = center
        self.placement = placement
    }
}

public enum CaptureActionBarLayout {
    public static func compute(
        selectionRect: PointRect,
        barSize: DisplaySize,
        canvasSize: DisplaySize,
        reservedBottomHeight: Double = 88,
        margin: Double = 10,
        edgeInset: Double = 12,
        topHeaderClearance: Double = 32
    ) -> CaptureActionBarLayoutResult {
        let maxOriginX = max(edgeInset, canvasSize.width - edgeInset - barSize.width)
        let rawOriginX = selectionRect.maxX - barSize.width
        let originX = min(max(rawOriginX, edgeInset), maxOriginX)

        let maxVisibleBottomY = canvasSize.height - reservedBottomHeight
        let belowY = selectionRect.maxY + margin
        let aboveY = selectionRect.minY - margin - barSize.height

        let placement: CaptureActionBarPlacement
        let originY: Double

        if belowY + barSize.height <= maxVisibleBottomY {
            placement = .belowSelection
            originY = belowY
        } else if aboveY >= edgeInset + topHeaderClearance {
            placement = .aboveSelection
            originY = aboveY
        } else {
            placement = .insideBottom
            let maxInsideY = max(edgeInset, maxVisibleBottomY - barSize.height)
            let rawInsideY = selectionRect.maxY - margin - barSize.height
            originY = min(max(rawInsideY, edgeInset), maxInsideY)
        }

        let origin = DisplayPoint(x: originX, y: originY)
        let center = DisplayPoint(
            x: origin.x + barSize.width / 2,
            y: origin.y + barSize.height / 2
        )
        return CaptureActionBarLayoutResult(origin: origin, center: center, placement: placement)
    }
}
