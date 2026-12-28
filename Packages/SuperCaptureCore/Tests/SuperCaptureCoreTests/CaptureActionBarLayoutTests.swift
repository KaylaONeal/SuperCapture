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

@Suite("Capture Inline Editing & Stacked Toolbar Layout")
struct CaptureInlineEditingTests {
    private let defaultCanvas = DisplaySize(width: 1440, height: 900)
    private let primaryBar = DisplaySize(width: 620, height: 38)
    private let optionsBar = DisplaySize(width: 400, height: 34)

    @Test("Single-bar inline toolbar matches CaptureActionBarLayout exactly")
    func singleBarMatchesActionBarLayout() {
        let selection = PointRect(x: 300, y: 200, width: 620, height: 320)
        let baseline = CaptureActionBarLayout.compute(
            selectionRect: selection,
            barSize: primaryBar,
            canvasSize: defaultCanvas
        )
        let stacked = CaptureInlineToolbarLayout.compute(
            selectionRect: selection,
            primaryBarSize: primaryBar,
            optionsBarSize: nil,
            canvasSize: defaultCanvas
        )

        #expect(stacked.placement == baseline.placement)
        #expect(stacked.primaryOrigin == baseline.origin)
        #expect(stacked.primaryCenter == baseline.center)
        #expect(stacked.optionsOrigin == nil)
        #expect(stacked.optionsCenter == nil)
    }

    @Test("Stacked toolbar places primary on top and options directly below when space allows")
    func stackedBelowSelectionOrdersPrimaryThenOptions() {
        let selection = PointRect(x: 280, y: 200, width: 640, height: 300)
        let result = CaptureInlineToolbarLayout.compute(
            selectionRect: selection,
            primaryBarSize: primaryBar,
            optionsBarSize: optionsBar,
            canvasSize: defaultCanvas,
            stackSpacing: 6,
            reservedBottomHeight: 16
        )

        #expect(result.placement == .belowSelection)
        #expect(result.primaryOrigin == DisplayPoint(x: 300, y: 510))
        #expect(result.primaryOrigin.x + primaryBar.width == selection.maxX)
        #expect(result.optionsOrigin == DisplayPoint(x: 520, y: 554))
        #expect(result.optionsOrigin!.x + optionsBar.width == result.primaryOrigin.x + primaryBar.width)
        #expect(result.primaryCenter == DisplayPoint(x: 610, y: 529))
        #expect(result.optionsCenter == DisplayPoint(x: 720, y: 571))
    }

    @Test("Stacked toolbar flips above selection keeping primary closest to selection box")
    func stackedAboveSelectionKeepsPrimaryNearestSelection() {
        let selection = PointRect(x: 280, y: 580, width: 640, height: 260)
        let result = CaptureInlineToolbarLayout.compute(
            selectionRect: selection,
            primaryBarSize: primaryBar,
            optionsBarSize: optionsBar,
            canvasSize: defaultCanvas,
            stackSpacing: 6,
            reservedBottomHeight: 16
        )

        #expect(result.placement == .aboveSelection)
        #expect(result.optionsOrigin == DisplayPoint(x: 520, y: 492))
        #expect(result.primaryOrigin == DisplayPoint(x: 300, y: 532))
        #expect(result.primaryOrigin.y + primaryBar.height == selection.minY - 10)
        #expect(result.primaryOrigin.y == result.optionsOrigin!.y + optionsBar.height + 6)
        #expect(result.optionsOrigin!.x + optionsBar.width == result.primaryOrigin.x + primaryBar.width)
    }

    @Test("Stacked toolbar falls back inside bottom with options above primary within canvas bounds")
    func stackedInsideBottomKeepsBothBarsInsideCanvas() {
        let fullScreen = PointRect(x: 0, y: 0, width: 1440, height: 900)
        let result = CaptureInlineToolbarLayout.compute(
            selectionRect: fullScreen,
            primaryBarSize: primaryBar,
            optionsBarSize: optionsBar,
            canvasSize: defaultCanvas,
            stackSpacing: 6,
            reservedBottomHeight: 16
        )

        #expect(result.placement == .insideBottom)
        #expect(result.optionsOrigin == DisplayPoint(x: 1028, y: 806))
        #expect(result.primaryOrigin == DisplayPoint(x: 808, y: 846))
        #expect(result.primaryOrigin.y + primaryBar.height <= defaultCanvas.height - 16)
        #expect(result.primaryOrigin.y == result.optionsOrigin!.y + optionsBar.height + 6)
    }

    @Test("Stacked toolbar clamps primary and options bars cleanly at left and right edges")
    func stackedClampsAtLeftAndRightEdges() {
        let narrowLeft = PointRect(x: 24, y: 180, width: 110, height: 140)
        let leftResult = CaptureInlineToolbarLayout.compute(
            selectionRect: narrowLeft,
            primaryBarSize: primaryBar,
            optionsBarSize: optionsBar,
            canvasSize: defaultCanvas,
            stackSpacing: 6,
            reservedBottomHeight: 16
        )
        #expect(leftResult.primaryOrigin.x == 12)
        #expect(leftResult.optionsOrigin!.x == 12 + primaryBar.width - optionsBar.width)
        #expect(leftResult.optionsOrigin!.x >= 12)

        let nearRight = PointRect(x: 1120, y: 180, width: 316, height: 140)
        let rightResult = CaptureInlineToolbarLayout.compute(
            selectionRect: nearRight,
            primaryBarSize: primaryBar,
            optionsBarSize: optionsBar,
            canvasSize: defaultCanvas,
            stackSpacing: 6,
            reservedBottomHeight: 16
        )
        #expect(rightResult.primaryOrigin.x + primaryBar.width == defaultCanvas.width - 12)
        #expect(rightResult.optionsOrigin!.x + optionsBar.width == defaultCanvas.width - 12)

        let widerOptions = DisplaySize(width: 680, height: 34)
        let leftWideOptions = CaptureInlineToolbarLayout.compute(
            selectionRect: narrowLeft,
            primaryBarSize: DisplaySize(width: 500, height: 38),
            optionsBarSize: widerOptions,
            canvasSize: defaultCanvas,
            stackSpacing: 6,
            reservedBottomHeight: 16
        )
        #expect(leftWideOptions.primaryOrigin.x == 12)
        #expect(leftWideOptions.optionsOrigin!.x == 12)
    }

    @Test("InlineCaptureRebase preserves screen-pixel alignment on top-left expand, shrink, bottom-right resize, and Undo/Redo")
    func rebasePreservesScreenAlignmentAcrossResizesAndHistory() {
        let initialSelection = PointRect(x: 400, y: 200, width: 300, height: 200)
        let baseDoc = AnnotationDocument(
            logicalSize: initialSelection.size,
            scaleFactor: .retina2x,
            colorGamut: .displayP3,
            sourceMetadata: CaptureSourceMetadata(captureKind: .region, sourceRect: initialSelection)
        )
        var editor = DocumentEditor(document: baseDoc)

        let mosaicNode = AnnotationNode(geometry: .mosaic(
            region: .rectangle(PointRect(x: 60, y: 40, width: 80, height: 30)),
            blockSize: 10
        ))
        let arrowNode = AnnotationNode(geometry: .arrow(
            start: DisplayPoint(x: 180, y: 150),
            end: DisplayPoint(x: 100, y: 70),
            headStyle: .singleFilled,
            style: StrokeStyleSpec(color: .studioAmber, sizeIndex: 2)
        ))
        let mosaicID = editor.addNode(mosaicNode)
        let arrowID = editor.addNode(arrowNode)

        let screenMosaicOrigin = DisplayPoint(
            x: initialSelection.origin.x + 60,
            y: initialSelection.origin.y + 40
        )
        let screenArrowStart = DisplayPoint(
            x: initialSelection.origin.x + 180,
            y: initialSelection.origin.y + 150
        )

        let expandedTopLeft = PointRect(x: 340, y: 150, width: 360, height: 250)
        InlineCaptureRebase.rebase(&editor, from: initialSelection, to: expandedTopLeft)

        #expect(editor.document.logicalSize == expandedTopLeft.size)
        #expect(editor.document.sourceMetadata.sourceRect.size == expandedTopLeft.size)
        if case let .mosaic(.rectangle(rect), _) = editor.document.nodes.first(where: { $0.id == mosaicID })?.geometry {
            #expect(expandedTopLeft.origin.x + rect.origin.x == screenMosaicOrigin.x)
            #expect(expandedTopLeft.origin.y + rect.origin.y == screenMosaicOrigin.y)
            #expect(rect.origin == DisplayPoint(x: 120, y: 90))
        } else {
            Issue.record("Expected mosaic rectangle after top-left expansion")
        }

        let shrunkTopLeft = PointRect(x: 425, y: 220, width: 275, height: 180)
        InlineCaptureRebase.rebase(&editor, from: expandedTopLeft, to: shrunkTopLeft)

        #expect(editor.document.logicalSize == shrunkTopLeft.size)
        #expect(editor.document.sourceMetadata.sourceRect.size == shrunkTopLeft.size)
        if case let .arrow(start, end, _, _) = editor.document.nodes.first(where: { $0.id == arrowID })?.geometry {
            #expect(shrunkTopLeft.origin.x + start.x == screenArrowStart.x)
            #expect(shrunkTopLeft.origin.y + start.y == screenArrowStart.y)
            #expect(start == DisplayPoint(x: 155, y: 130))
            #expect(end == DisplayPoint(x: 75, y: 50))
        } else {
            Issue.record("Expected arrow after top-left shrink")
        }

        let bottomRightExpanded = PointRect(x: 425, y: 220, width: 410, height: 310)
        InlineCaptureRebase.rebase(&editor, from: shrunkTopLeft, to: bottomRightExpanded)

        #expect(editor.document.logicalSize == bottomRightExpanded.size)
        #expect(editor.document.sourceMetadata.sourceRect.size == bottomRightExpanded.size)
        if case let .mosaic(.rectangle(rect), _) = editor.document.nodes.first(where: { $0.id == mosaicID })?.geometry {
            #expect(bottomRightExpanded.origin.x + rect.origin.x == screenMosaicOrigin.x)
            #expect(bottomRightExpanded.origin.y + rect.origin.y == screenMosaicOrigin.y)
        } else {
            Issue.record("Expected mosaic rectangle after bottom-right resize")
        }

        let didUndo = editor.undo()
        #expect(didUndo)
        #expect(editor.document.nodes.count == 1)
        #expect(editor.document.logicalSize == bottomRightExpanded.size)
        #expect(editor.document.sourceMetadata.sourceRect.size == bottomRightExpanded.size)
        if case let .mosaic(.rectangle(rect), _) = editor.document.nodes.first?.geometry {
            #expect(bottomRightExpanded.origin.x + rect.origin.x == screenMosaicOrigin.x)
            #expect(bottomRightExpanded.origin.y + rect.origin.y == screenMosaicOrigin.y)
        } else {
            Issue.record("Expected undone snapshot to preserve screen-pixel mosaic alignment")
        }

        let didRedo = editor.redo()
        #expect(didRedo)
        #expect(editor.document.nodes.count == 2)
        if case let .arrow(start, _, _, _) = editor.document.nodes.first(where: { $0.id == arrowID })?.geometry {
            #expect(bottomRightExpanded.origin.x + start.x == screenArrowStart.x)
            #expect(bottomRightExpanded.origin.y + start.y == screenArrowStart.y)
        } else {
            Issue.record("Expected redone snapshot to preserve screen-pixel arrow alignment")
        }
    }
}
