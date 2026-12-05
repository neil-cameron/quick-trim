//
//  PlayheadTests.swift
//  QuickTrimTests
//
//  Seeking lands where asked, and the playhead's region is the right one.
//

import XCTest

@MainActor
final class PlayheadTests: XCTestCase {

    func testSeekTimesAreNotRoundedDown() {
        let start = 1558.846595792  // a marker made at an arbitrary playhead time
        XCTAssertEqual(AppState.playerTime(start).seconds, start, accuracy: 1e-8)
    }

    func testAPlayheadAHairBeforeAMarkerIsInTheNextRegion() {
        let state = AppState()
        state.duration = 10
        state.regions = [Region(startTime: 0, endTime: 4.123456), Region(startTime: 4.123456, endTime: 10)]

        XCTAssertEqual(state.region(containing: 4.123456)?.id, state.regions[1].id)
        XCTAssertEqual(state.region(containing: 4.1230)?.id, state.regions[1].id, "0.5ms short still counts")
        XCTAssertEqual(state.region(containing: 4.12)?.id, state.regions[0].id)
        XCTAssertEqual(state.region(containing: 0)?.id, state.regions[0].id)
    }

    /// Clicking a region in the list seeks to its start; the highlight must
    /// stay on that region once the player reports where it landed.
    func testSeekingToARegionsStartKeepsThatRegionCurrent() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let original = SessionStore.shared
        SessionStore.shared = SessionStore(directory: folder.appendingPathComponent("Sessions"))
        defer { SessionStore.shared = original }

        let url = folder.appendingPathComponent("tone.wav")
        try writeWAV(to: url, duration: 10)
        let state = AppState()
        state.openVideo(url: url)
        await waitUntil { !state.regions.isEmpty }

        // Markers off the 1/600 s grid, as real ones almost always are
        for time in [3.123456789, 6.987654321] {
            state.currentTime = time
            state.markTrim()
        }
        let player = try XCTUnwrap(state.player)
        await waitUntil { player.currentItem?.status == .readyToPlay }

        for target in [state.regions[1], state.regions[2], state.regions[0]] {
            state.seek(to: target.startTime)
            await waitUntil { abs(player.currentTime().seconds - target.startTime) < 0.01 }
            try await Task.sleep(nanoseconds: 200_000_000)  // let the time observer report
            XCTAssertEqual(state.currentRegionID, target.id,
                           "Landed at \(state.currentTime) for a region starting at \(target.startTime)")
        }
        state.cleanUp()
    }
}
