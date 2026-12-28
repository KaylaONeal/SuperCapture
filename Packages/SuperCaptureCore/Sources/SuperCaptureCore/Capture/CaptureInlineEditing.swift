import Foundation

public enum OverlayInteractionMode: Equatable, Sendable {
    case selecting
    case adjustingSelection
    case annotating(AnnotationToolKind)
}

public enum InlineCaptureRebase {
    public static func rebase(_ editor: inout DocumentEditor, from oldRect: PointRect, to newRect: PointRect) {
        let dx = oldRect.origin.x - newRect.origin.x
        let dy = oldRect.origin.y - newRect.origin.y
        editor.rebase(originDeltaX: dx, originDeltaY: dy, newLogicalSize: newRect.size)
    }
}

public struct CaptureInlineToolbarLayoutResult: Equatable, Sendable {
    public let primaryOrigin: DisplayPoint
    public let primaryCenter: DisplayPoint
    public let optionsOrigin: DisplayPoint?
    public let optionsCenter: DisplayPoint?
    public let placement: CaptureActionBarPlacement

    public init(
        primaryOrigin: DisplayPoint,
        primaryCenter: DisplayPoint,
        optionsOrigin: DisplayPoint?,
        optionsCenter: DisplayPoint?,
        placement: CaptureActionBarPlacement
    ) {
        self.primaryOrigin = primaryOrigin
        self.primaryCenter = primaryCenter
        self.optionsOrigin = optionsOrigin
        self.optionsCenter = optionsCenter
        self.placement = placement
    }
}

public enum CaptureInlineToolbarLayout {
    public static func compute(
        selectionRect: PointRect,
        primaryBarSize: DisplaySize,
        optionsBarSize: DisplaySize?,
        canvasSize: DisplaySize,
        stackSpacing: Double = 6,
        reservedBottomHeight: Double = 88,
        margin: Double = 10,
        edgeInset: Double = 12,
        topHeaderClearance: Double = 32
    ) -> CaptureInlineToolbarLayoutResult {
        guard let optionsSize = optionsBarSize else {
            let primary = CaptureActionBarLayout.compute(
                selectionRect: selectionRect,
                barSize: primaryBarSize,
                canvasSize: canvasSize,
                reservedBottomHeight: reservedBottomHeight,
                margin: margin,
                edgeInset: edgeInset,
                topHeaderClearance: topHeaderClearance
            )
            return CaptureInlineToolbarLayoutResult(
                primaryOrigin: primary.origin,
                primaryCenter: primary.center,
                optionsOrigin: nil,
                optionsCenter: nil,
                placement: primary.placement
            )
        }

        let combinedHeight = primaryBarSize.height + stackSpacing + optionsSize.height
        let combinedWidth = max(primaryBarSize.width, optionsSize.width)
        let stackLayout = CaptureActionBarLayout.compute(
            selectionRect: selectionRect,
            barSize: DisplaySize(width: combinedWidth, height: combinedHeight),
            canvasSize: canvasSize,
            reservedBottomHeight: reservedBottomHeight,
            margin: margin,
            edgeInset: edgeInset,
            topHeaderClearance: topHeaderClearance
        )

        let maxPrimaryOriginX = max(edgeInset, canvasSize.width - edgeInset - primaryBarSize.width)
        let primaryOriginX = min(max(selectionRect.maxX - primaryBarSize.width, edgeInset), maxPrimaryOriginX)
        let primaryRightX = primaryOriginX + primaryBarSize.width

        let maxOptionsOriginX = max(edgeInset, canvasSize.width - edgeInset - optionsSize.width)
        let optionsOriginX = min(max(primaryRightX - optionsSize.width, edgeInset), maxOptionsOriginX)

        let primaryY: Double
        let optionsY: Double

        switch stackLayout.placement {
        case .belowSelection:
            primaryY = stackLayout.origin.y
            optionsY = primaryY + primaryBarSize.height + stackSpacing
        case .aboveSelection, .insideBottom:
            optionsY = stackLayout.origin.y
            primaryY = optionsY + optionsSize.height + stackSpacing
        }

        let primaryOrigin = DisplayPoint(x: primaryOriginX, y: primaryY)
        let primaryCenter = DisplayPoint(
            x: primaryOrigin.x + primaryBarSize.width / 2,
            y: primaryOrigin.y + primaryBarSize.height / 2
        )
        let optionsOrigin = DisplayPoint(x: optionsOriginX, y: optionsY)
        let optionsCenter = DisplayPoint(
            x: optionsOrigin.x + optionsSize.width / 2,
            y: optionsOrigin.y + optionsSize.height / 2
        )

        return CaptureInlineToolbarLayoutResult(
            primaryOrigin: primaryOrigin,
            primaryCenter: primaryCenter,
            optionsOrigin: optionsOrigin,
            optionsCenter: optionsCenter,
            placement: stackLayout.placement
        )
    }
}
