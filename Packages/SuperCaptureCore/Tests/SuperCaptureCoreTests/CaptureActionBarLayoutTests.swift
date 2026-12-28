import Foundation
import Testing
@testable import SuperCaptureCore

@Suite("Capture Action Bar Layout")
struct CaptureActionBarLayoutTests {
    private let defaultCanvas = DisplaySize(width: 1440, height: 900)
    private let defaultBar = DisplaySize(width: 548, height: 38)

    @Test("Places bar below selection and right-aligned when space allows")
    func middleOfScreenPlacesBelowRightAligned() {
        let selection = PointRect(x: 300, y: 200, width: 620, height: 320)
        let result = CaptureActionBarLayout.compute(
            selectionRect: selection,
            barSize: defaultBar,
            canvasSize: defaultCanvas
        )

        #expect(result.placement == .belowSelection)
        #expect(result.origin == DisplayPoint(x: 372, y: 530))
        #expect(result.origin.x + defaultBar.width == selection.maxX)
        #expect(result.center == DisplayPoint(x: 646, y: 549))
    }

    @Test("Flips bar above selection when bottom clearance collides with reserved bottom HUD")
    func nearBottomFlipsAboveSelection() {
        let selection = PointRect(x: 300, y: 560, width: 620, height: 240)
        let result = CaptureActionBarLayout.compute(
            selectionRect: selection,
            barSize: defaultBar,
            canvasSize: defaultCanvas
        )

        #expect(result.placement == .aboveSelection)
        #expect(result.origin == DisplayPoint(x: 372, y: 512))
        #expect(result.center == DisplayPoint(x: 646, y: 531))
    }

    @Test("Keeps bar below selection at exact bottom boundary and flips one point lower")
    func exactBottomBoundaryTransition() {
        let fittingSelection = PointRect(x: 300, y: 400, width: 620, height: 364)
        let fitting = CaptureActionBarLayout.compute(
            selectionRect: fittingSelection,
            barSize: defaultBar,
            canvasSize: defaultCanvas
        )
        #expect(fitting.placement == .belowSelection)
        #expect(fitting.origin == DisplayPoint(x: 372, y: 774))

        let overflowingSelection = PointRect(x: 300, y: 400, width: 620, height: 365)
        let overflowing = CaptureActionBarLayout.compute(
            selectionRect: overflowingSelection,
            barSize: defaultBar,
            canvasSize: defaultCanvas
        )
        #expect(overflowing.placement == .aboveSelection)
        #expect(overflowing.origin == DisplayPoint(x: 372, y: 352))
    }

    @Test("Falls back inside bottom and clamps above reserved HUD for full-screen selection")
    func fullScreenSelectionFallsBackInsideBottom() {
        let fullScreen = PointRect(x: 0, y: 0, width: 1440, height: 900)
        let result = CaptureActionBarLayout.compute(
            selectionRect: fullScreen,
            barSize: defaultBar,
            canvasSize: defaultCanvas
        )

        #expect(result.placement == .insideBottom)
        #expect(result.origin == DisplayPoint(x: 880, y: 774))
        #expect(result.origin.y + defaultBar.height <= defaultCanvas.height - 88)
        #expect(result.center == DisplayPoint(x: 1154, y: 793))
    }

    @Test("Falls back inside bottom when top header clearance prevents above placement")
    func topHeaderClearanceTriggersInsideBottom() {
        let tallSelection = PointRect(x: 240, y: 60, width: 700, height: 740)
        let result = CaptureActionBarLayout.compute(
            selectionRect: tallSelection,
            barSize: defaultBar,
            canvasSize: defaultCanvas
        )

        #expect(result.placement == .insideBottom)
        #expect(result.origin == DisplayPoint(x: 392, y: 752))
        #expect(result.center == DisplayPoint(x: 666, y: 771))
    }

    @Test("Clamps narrow selection near left edge to edgeInset")
    func narrowLeftEdgeSelectionClampsToLeftInset() {
        let narrowLeft = PointRect(x: 20, y: 180, width: 120, height: 140)
        let result = CaptureActionBarLayout.compute(
            selectionRect: narrowLeft,
            barSize: defaultBar,
            canvasSize: defaultCanvas
        )

        #expect(result.placement == .belowSelection)
        #expect(result.origin == DisplayPoint(x: 12, y: 330))
        #expect(result.center == DisplayPoint(x: 286, y: 349))
    }

    @Test("Clamps selection near right edge so bar stays inside right edgeInset")
    func nearRightEdgeSelectionClampsToRightInset() {
        let nearRight = PointRect(x: 1100, y: 180, width: 336, height: 140)
        let result = CaptureActionBarLayout.compute(
            selectionRect: nearRight,
            barSize: defaultBar,
            canvasSize: defaultCanvas
        )

        #expect(result.placement == .belowSelection)
        #expect(result.origin == DisplayPoint(x: 880, y: 330))
        #expect(result.origin.x + defaultBar.width <= defaultCanvas.width - 12)
        #expect(result.center == DisplayPoint(x: 1154, y: 349))
    }

    @Test("Handles compact canvas smaller than bar width without negative coordinates")
    func compactCanvasClampsSafelyToEdgeInset() {
        let smallCanvas = DisplaySize(width: 480, height: 120)
        let selection = PointRect(x: 10, y: 10, width: 460, height: 100)
        let result = CaptureActionBarLayout.compute(
            selectionRect: selection,
            barSize: defaultBar,
            canvasSize: smallCanvas
        )

        #expect(result.placement == .insideBottom)
        #expect(result.origin == DisplayPoint(x: 12, y: 12))
        #expect(result.center == DisplayPoint(x: 286, y: 31))
    }
}
