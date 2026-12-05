//
//  VTTRegionsTests.swift
//  QuickTrimTests
//
//  Reading VTT timestamp lines and turning them into kept/binned regions.
//

import XCTest

final class VTTRegionsTests: XCTestCase {

    // MARK: Parsing

    func testTheExampleLinesAreRead() {
        let result = VTTRegions.parse("""
        00:01:15.200 --> 00:01:42.800
        00:04:12.000 --> 00:05:03.500
        00:12:30.100 --> 00:13:10.000
        """)
        XCTAssertEqual(result.ranges, [
            KeepRange(start: 75.2, end: 102.8),
            KeepRange(start: 252, end: 303.5),
            KeepRange(start: 750.1, end: 790),
        ])
        XCTAssertEqual(result.unrecognisedLines, 0)
    }

    func testTextAfterTheTimesBecomesTheName() {
        let result = VTTRegions.parse("""
        00:01:15.200 --> 00:01:42.800 Text of comment 1
        00:04:12.000 --> 00:05:03.500
        00:12:30.100 --> 00:13:10.000    Text of comment 3   
        """)
        XCTAssertEqual(result.ranges.map(\.name), ["Text of comment 1", nil, "Text of comment 3"])
    }

    func testOtherVTTLinesAreSkippedAndCounted() {
        let result = VTTRegions.parse("""
        WEBVTT

        1
        00:00:01.000 --> 00:00:02.000
        Hello there
        """)
        XCTAssertEqual(result.ranges.count, 1)
        XCTAssertEqual(result.unrecognisedLines, 3)
    }

    func testTimestampVariants() {
        XCTAssertEqual(VTTRegions.seconds(from: "01:02:03.500"), 3723.5)
        XCTAssertEqual(VTTRegions.seconds(from: "02:03.5"), 123.5, "Hours are optional in VTT")
        XCTAssertEqual(VTTRegions.seconds(from: "00:00:01,250"), 1.25, "SRT's comma")
        XCTAssertEqual(VTTRegions.seconds(from: "00:00:07"), 7)
        XCTAssertNil(VTTRegions.seconds(from: "00:61:00.000"))
        XCTAssertNil(VTTRegions.seconds(from: "00:00:75.000"))
        XCTAssertEqual(VTTRegions.parse("00:00:01.000 –> 00:00:02.000").ranges.count, 1,
                       "A smart-dash arrow still works")
    }

    // MARK: Building regions

    private func plan(_ ranges: [KeepRange], duration: Double = 100) -> VTTRegions.Plan? {
        VTTRegions.plan(for: ranges, duration: duration, minimumLength: 0.04)
    }

    private func layout(_ plan: VTTRegions.Plan?) -> [String] {
        (plan?.regions ?? []).map {
            "\($0.isBinned ? "bin" : "keep") \($0.startTime)-\($0.endTime)\($0.name.map { " " + $0 } ?? "")"
        }
    }

    func testEverythingOutsideTheRangesIsBinned() {
        let result = plan([KeepRange(start: 10, end: 20, name: "A"), KeepRange(start: 50, end: 60)])
        XCTAssertEqual(layout(result), [
            "bin 0.0-10.0", "keep 10.0-20.0 A", "bin 20.0-50.0", "keep 50.0-60.0", "bin 60.0-100.0",
        ])
        XCTAssertEqual(result?.keptCount, 2)
    }

    func testRangesAtTheVeryStartAndEndNeedNoBinnedEdges() {
        let result = plan([KeepRange(start: 0, end: 30), KeepRange(start: 70, end: 100)])
        XCTAssertEqual(layout(result), ["keep 0.0-30.0", "bin 30.0-70.0", "keep 70.0-100.0"])
    }

    func testRangesBeyondTheEndAreIgnoredAndOverhangsAreCut() {
        let result = plan([
            KeepRange(start: 90, end: 120, name: "Overhang"),
            KeepRange(start: 150, end: 160, name: "Beyond"),
            KeepRange(start: 100, end: 110),
        ])
        XCTAssertEqual(layout(result), ["bin 0.0-90.0", "keep 90.0-100.0 Overhang"])
        XCTAssertEqual(result?.ignoredRanges, 2)
    }

    func testNothingUsableGivesNoPlan() {
        XCTAssertNil(plan([KeepRange(start: 150, end: 160)]))
        XCTAssertNil(plan([KeepRange(start: 20, end: 10)]))
        XCTAssertNil(plan([]))
    }

    func testOutOfOrderAndOverlappingRangesAreSortedAndJoined() {
        let result = plan([
            KeepRange(start: 50, end: 60, name: "Later"),
            KeepRange(start: 10, end: 25, name: "First"),
            KeepRange(start: 20, end: 30, name: "Overlaps"),
        ])
        XCTAssertEqual(layout(result), [
            "bin 0.0-10.0", "keep 10.0-30.0 First", "bin 30.0-50.0", "keep 50.0-60.0 Later", "bin 60.0-100.0",
        ])
    }

    func testTouchingRangesStaySeparateRegions() {
        let result = plan([KeepRange(start: 10, end: 20, name: "A"), KeepRange(start: 20, end: 30, name: "B")])
        XCTAssertEqual(layout(result), ["bin 0.0-10.0", "keep 10.0-20.0 A", "keep 20.0-30.0 B", "bin 30.0-100.0"])
    }

    func testSliversShorterThanAFrameAreAbsorbed() {
        let result = plan([
            KeepRange(start: 0.01, end: 20),        // starts a hair after 0
            KeepRange(start: 20.02, end: 40),       // a hair after the previous one ends
            KeepRange(start: 60, end: 60.01),       // shorter than a frame
            KeepRange(start: 80, end: 99.99),       // ends a hair before the end
        ])
        XCTAssertEqual(layout(result), ["keep 0.0-20.0", "keep 20.0-40.0", "bin 40.0-80.0", "keep 80.0-100.0"])
        XCTAssertEqual(result?.ignoredRanges, 1)
    }

    func testTheRegionsTileTheWholeFile() throws {
        let result = try XCTUnwrap(plan([KeepRange(start: 3.3, end: 7.7), KeepRange(start: 41.25, end: 99)]))
        XCTAssertEqual(result.regions.first?.startTime, 0)
        XCTAssertEqual(result.regions.last?.endTime, 100)
        for (a, b) in zip(result.regions, result.regions.dropFirst()) {
            XCTAssertEqual(a.endTime, b.startTime)
        }
    }

    // MARK: Applying

    @MainActor
    func testDefiningReplacesTheRegionsInOneUndoStep() throws {
        let state = AppState()
        state.duration = 100
        state.frameRate = 25
        state.regions = [Region(startTime: 0, endTime: 100)]
        state.currentTime = 40
        state.markTrim()
        state.renameRegion(state.regions[0], to: "Old")

        let parsed = VTTRegions.parse("00:00:10.000 --> 00:00:20.000 Intro")
        state.defineRegions(try XCTUnwrap(state.vttPlan(for: parsed.ranges)))
        XCTAssertEqual(state.regions.map(\.isBinned), [true, false, true])
        XCTAssertEqual(state.regions.map(\.name), [nil, "Intro", nil])

        state.undo()
        XCTAssertEqual(state.regions.map(\.name), ["Old", nil], "One ⌘Z brings the old regions back")
    }
}
