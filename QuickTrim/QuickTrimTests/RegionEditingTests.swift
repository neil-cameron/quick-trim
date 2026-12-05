//
//  RegionEditingTests.swift
//  QuickTrimTests
//
//  Marking, binning, merging, moving markers, undo, and preview-time maths.
//

import XCTest

@MainActor
final class RegionEditingTests: XCTestCase {

    private func makeState(duration: Double = 10, frameRate: Double = 25) -> AppState {
        let state = AppState()
        state.duration = duration
        state.frameRate = frameRate
        state.regions = [Region(startTime: 0, endTime: duration)]
        return state
    }

    /// Marks cuts at the given times.
    private func mark(_ state: AppState, at times: Double...) {
        for time in times {
            state.currentTime = time
            state.markTrim()
        }
    }

    private func bounds(_ state: AppState) -> [[Double]] {
        state.regions.map { [$0.startTime, $0.endTime] }
    }

    // MARK: Marking

    func testMarkTrimSplitsTheRegionAtThePlayhead() {
        let state = makeState()
        mark(state, at: 4)
        XCTAssertEqual(bounds(state), [[0, 4], [4, 10]])
        XCTAssertTrue(state.regions.allSatisfy { !$0.isBinned })
    }

    func testMarkTrimIgnoresCutsWithinAFrameOfAnExistingMarker() {
        let state = makeState(frameRate: 25)  // one frame = 0.04s
        mark(state, at: 4, 4.02)
        XCTAssertEqual(state.regions.count, 2)
    }

    func testMarkTrimIgnoresTheVeryStartAndEnd() {
        let state = makeState()
        mark(state, at: 0, 10)
        XCTAssertEqual(state.regions.count, 1)
    }

    func testMarkingInsideABinnedRegionKeepsBothHalvesBinned() {
        let state = makeState()
        mark(state, at: 4)
        state.toggleBin(for: state.regions[1])
        mark(state, at: 7)
        XCTAssertEqual(state.regions.map(\.isBinned), [false, true, true])
    }

    // MARK: Binning and merging

    func testToggleBinFlipsOnlyThatRegion() {
        let state = makeState()
        mark(state, at: 3, 6)
        state.toggleBin(for: state.regions[1])
        XCTAssertEqual(state.regions.map(\.isBinned), [false, true, false])
        state.toggleBin(for: state.regions[1])
        XCTAssertEqual(state.regions.map(\.isBinned), [false, false, false])
    }

    func testRemovingAMarkerKeepsTheEarlierRegionsState() {
        let state = makeState()
        mark(state, at: 4)
        state.toggleBin(for: state.regions[1])          // kept | binned
        state.removeStartMarker(for: state.regions[1])
        XCTAssertEqual(bounds(state), [[0, 10]])
        XCTAssertFalse(state.regions[0].isBinned, "Deleting the marker must not bin the kept part")
    }

    func testRemovingAMarkerAfterABinnedRegionStaysBinned() {
        let state = makeState()
        mark(state, at: 4)
        state.toggleBin(for: state.regions[0])          // binned | kept
        state.removeStartMarker(for: state.regions[1])
        XCTAssertEqual(state.regions.count, 1)
        XCTAssertTrue(state.regions[0].isBinned)
    }

    func testTheFirstRegionHasNoStartMarkerToRemove() {
        let state = makeState()
        mark(state, at: 4)
        XCTAssertFalse(state.canRemoveStartMarker(for: state.regions[0]))
        XCTAssertTrue(state.canRemoveStartMarker(for: state.regions[1]))
        state.removeStartMarker(for: state.regions[0])
        XCTAssertEqual(state.regions.count, 2)
    }

    // MARK: Moving markers

    func testMovingAMarkerSnapsToWholeFrames() throws {
        let state = makeState(frameRate: 25)
        mark(state, at: 4)
        let applied = try XCTUnwrap(state.moveMarker(at: 0, to: 5.013))
        XCTAssertEqual(applied, 5.0, accuracy: 1e-9)
        XCTAssertEqual(state.regions[0].endTime, 5.0, accuracy: 1e-9)
        XCTAssertEqual(state.regions[1].startTime, 5.0, accuracy: 1e-9)
    }

    func testAMarkerCannotPassItsNeighbours() throws {
        let state = makeState(frameRate: 25)
        mark(state, at: 3, 6)
        let applied = try XCTUnwrap(state.moveMarker(at: 0, to: 8))
        XCTAssertEqual(applied, 6 - 0.04, accuracy: 1e-9, "Stops one frame before the next marker")
        let back = try XCTUnwrap(state.moveMarker(at: 0, to: -2))
        XCTAssertEqual(back, 0.04, accuracy: 1e-9, "Stops one frame after the start")
        XCTAssertNil(state.moveMarker(at: 5, to: 1), "No such marker")
    }

    func testAWholeMarkerDragIsOneUndoStep() {
        let state = makeState()
        mark(state, at: 4)
        state.beginMarkerDrag()
        for time in stride(from: 4.0, through: 7.0, by: 0.5) {
            state.moveMarker(at: 0, to: time)
        }
        XCTAssertEqual(state.regions[0].endTime, 7, accuracy: 1e-9)
        state.undo()
        XCTAssertEqual(bounds(state), [[0, 4], [4, 10]])
    }

    // MARK: Undo

    func testUndoAndRedoWalkThroughEdits() {
        let state = makeState()
        mark(state, at: 4)
        state.toggleBin(for: state.regions[0])
        state.undo()
        XCTAssertEqual(state.regions.map(\.isBinned), [false, false])
        state.undo()
        XCTAssertEqual(state.regions.count, 1)
        state.redo()
        state.redo()
        XCTAssertEqual(state.regions.map(\.isBinned), [true, false])
    }

    func testANewEditClearsRedo() {
        let state = makeState()
        mark(state, at: 4)
        state.undo()
        mark(state, at: 6)
        state.redo()
        XCTAssertEqual(bounds(state), [[0, 6], [6, 10]])
    }

    // MARK: Lookup and preview

    func testTheRegionAtTheVeryEndIsTheLastRegion() {
        let state = makeState()
        mark(state, at: 4)
        XCTAssertEqual(state.region(containing: 10)?.id, state.regions[1].id)
        XCTAssertEqual(state.region(containing: 4)?.id, state.regions[1].id, "A marker starts the region after it")
        XCTAssertEqual(state.region(containing: 3.99)?.id, state.regions[0].id)
    }

    func testPreviewTimeSkipsBinnedRegions() {
        let state = makeState()
        mark(state, at: 2, 5)
        state.toggleBin(for: state.regions[1])          // keep 0–2, bin 2–5, keep 5–10
        XCTAssertEqual(state.previewDuration, 7, accuracy: 1e-9)
        XCTAssertEqual(state.convertToPreviewTime(1), 1, accuracy: 1e-9)
        XCTAssertEqual(state.convertToPreviewTime(6), 3, accuracy: 1e-9)
        XCTAssertEqual(state.convertFromPreviewTime(3), 6, accuracy: 1e-9)
        XCTAssertEqual(state.convertFromPreviewTime(100), 10, accuracy: 1e-9)
    }

    func testExportNeedsAFileAndAKeptRegion() {
        let state = makeState()
        XCTAssertFalse(state.canExport, "No file open")
        state.videoURL = URL(fileURLWithPath: "/tmp/example.mov")
        XCTAssertTrue(state.canExport)
        state.toggleBin(for: state.regions[0])
        XCTAssertFalse(state.canExport, "Everything binned")
        state.videoURL = nil
    }

    // MARK: Naming

    func testRenamingARegionIsTidiedAndUndoable() {
        let state = makeState()
        mark(state, at: 4)
        state.renameRegion(state.regions[1], to: "  Chorus\nreprise ")
        XCTAssertEqual(state.regions.map(\.name), [nil, "Chorus reprise"])

        state.undo()
        XCTAssertEqual(state.regions.map(\.name), [nil, nil])
        state.redo()
        XCTAssertEqual(state.regions[1].name, "Chorus reprise")
    }

    func testClearingANameGoesBackToTheDefault() {
        let state = makeState()
        state.renameRegion(state.regions[0], to: "Intro")
        state.renameRegion(state.regions[0], to: "   ")
        XCTAssertNil(state.regions[0].name)
    }

    func testRenamingToTheSameNameIsNotAnUndoStep() {
        let state = makeState()
        state.renameRegion(state.regions[0], to: "Intro")
        state.renameRegion(state.regions[0], to: "Intro ")
        state.undo()
        XCTAssertNil(state.regions[0].name, "One undo removes the only rename")
    }

    func testSplittingANamedRegionKeepsTheNameOnBothHalves() {
        let state = makeState()
        state.renameRegion(state.regions[0], to: "Intro")
        mark(state, at: 4)
        XCTAssertEqual(state.regions.map(\.name), ["Intro", "Intro"])
    }

    func testMergingKeepsTheEarlierRegionsName() {
        let state = makeState()
        mark(state, at: 3, 6)
        state.renameRegion(state.regions[0], to: "A")
        state.renameRegion(state.regions[1], to: "B")
        state.removeStartMarker(for: state.regions[1])
        XCTAssertEqual(state.regions.map(\.name), ["A", nil])
    }

    func testMergingIntoAnUnnamedRegionKeepsTheOnlyName() {
        let state = makeState()
        mark(state, at: 3)
        state.renameRegion(state.regions[1], to: "Outro")
        state.removeStartMarker(for: state.regions[1])
        XCTAssertEqual(state.regions.map(\.name), ["Outro"])
    }

    func testMovingAMarkerKeepsNames() {
        let state = makeState()
        mark(state, at: 4)
        state.renameRegion(state.regions[0], to: "A")
        state.beginMarkerDrag()
        state.moveMarker(at: 0, to: 5)
        XCTAssertEqual(state.regions.map(\.name), ["A", nil])
    }

    // MARK: Export All Regions

    func testKeptRegionsUseTheirListedNames() {
        let state = makeState()
        mark(state, at: 2, 5)
        state.regions[1].isBinned = true
        state.regions[2].name = "Ending"
        let kept = state.keptRegionsWithNames
        XCTAssertEqual(kept.map(\.name), ["Region 1", "Ending"])
        XCTAssertEqual(kept.map(\.region.startTime), [0, 5])
    }

    func testExportAllRegionsIsOffForEachNewFile() {
        let state = makeState()
        XCTAssertFalse(state.exportAllRegions)
        state.exportAllRegions = true
        state.cleanUp()
        XCTAssertFalse(state.exportAllRegions)
    }
}
