//
//  SessionRestoreTests.swift
//  QuickTrimTests
//
//  End to end: open a real file, edit it, close it, reopen it.
//

import XCTest

@MainActor
final class SessionRestoreTests: XCTestCase {

    private var originalStore: SessionStore!
    private var folder: URL!

    override func setUp() async throws {
        folder = try makeTemporaryDirectory(for: self)
        originalStore = SessionStore.shared
        // Never touch the real ~/Library/Application Support/QuickTrim
        SessionStore.shared = SessionStore(directory: folder.appendingPathComponent("Sessions"))
    }

    override func tearDown() async throws {
        SessionStore.shared = originalStore
    }

    private func makeAudio(_ name: String = "tone.wav", duration: Double = 6) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try writeWAV(to: url, duration: duration)
        return url
    }

    /// Opens `url` in a new AppState and waits for it to finish loading.
    private func open(_ url: URL) async -> AppState {
        let state = AppState()
        state.openVideo(url: url)
        await waitUntil { !state.regions.isEmpty }
        return state
    }

    func testEditsAreRestoredWhenAFileIsReopened() async throws {
        let url = try makeAudio()

        let first = await open(url)
        XCTAssertEqual(first.regions.count, 1)
        first.currentTime = 2
        first.markTrim()
        first.currentTime = 4
        first.markTrim()
        first.toggleBin(for: first.regions[1])
        first.timelineZoom = 3
        first.cleanUp()  // what closing the window does (via deinit)

        let second = await open(url)
        XCTAssertEqual(second.regions.map(\.isBinned), [false, true, false])
        XCTAssertEqual(second.regions.map(\.startTime), [0, 2, 4])
        XCTAssertEqual(second.regions.last?.endTime, second.duration)
        XCTAssertEqual(second.timelineZoom, 3)
        XCTAssertEqual(second.currentTime, 4, accuracy: 0.01)

        // ...and the player really gets there (not reset by its first update)
        let player = try XCTUnwrap(second.player)
        await waitUntil { abs(player.currentTime().seconds - 4) < 0.05 }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(second.currentTime, 4, accuracy: 0.05)
        XCTAssertEqual(player.currentTime().seconds, 4, accuracy: 0.05)

        // ⌘Z straight after opening returns to a clean slate
        second.undo()
        XCTAssertEqual(second.regions.count, 1)
        XCTAssertFalse(second.regions[0].isBinned)
        second.cleanUp()
    }

    func testAnUntouchedFileOpensWithOneRegionAndNothingToUndo() async throws {
        let url = try makeAudio()
        let first = await open(url)
        first.cleanUp()

        let second = await open(url)
        XCTAssertEqual(second.regions.count, 1)
        second.undo()
        XCTAssertEqual(second.regions.count, 1)
        second.cleanUp()
    }

    func testClosingBeforeTheFileLoadsNeverOverwritesItsSession() async throws {
        let url = try makeAudio()
        let first = await open(url)
        first.currentTime = 3
        first.markTrim()
        first.cleanUp()

        // Open and immediately close, before the async load finishes
        let interrupted = AppState()
        interrupted.openVideo(url: url)
        interrupted.cleanUp()
        try await Task.sleep(nanoseconds: 300_000_000)

        let reopened = await open(url)
        XCTAssertEqual(reopened.regions.count, 2, "The saved markers survived")
        reopened.cleanUp()
    }

    func testAFileThatChangedLengthOpensFresh() async throws {
        let url = try makeAudio(duration: 6)
        let first = await open(url)
        first.currentTime = 3
        first.markTrim()
        first.cleanUp()

        try writeWAV(to: url, duration: 3)  // replaced with a different edit
        let reopened = await open(url)
        XCTAssertEqual(reopened.regions.count, 1)
        reopened.cleanUp()
    }

    func testEditsAreSavedAutomaticallyWithoutClosing() async throws {
        let url = try makeAudio()
        let state = await open(url)
        state.currentTime = 2.5
        state.markTrim()

        // The autosave runs a moment after editing stops
        let store = SessionStore.shared
        await waitUntil(timeout: 5) {
            store.session(for: url, duration: state.duration)?.regions.count == 2
        }
        state.cleanUp()
    }

    func testRegionNamesAreRestoredWhenAFileIsReopened() async throws {
        let url = try makeAudio()
        let first = await open(url)
        first.currentTime = 2
        first.markTrim()
        first.renameRegion(first.regions[1], to: "Verse")
        first.cleanUp()

        let second = await open(url)
        XCTAssertEqual(second.regions.map(\.name), [nil, "Verse"])
        second.cleanUp()
    }

    func testANamedButUncutFileIsRestored() async throws {
        let url = try makeAudio()
        let first = await open(url)
        first.renameRegion(first.regions[0], to: "Keep all")
        first.cleanUp()

        let second = await open(url)
        XCTAssertEqual(second.regions.map(\.name), ["Keep all"])
        second.undo()
        XCTAssertNil(second.regions[0].name, "⌘Z after opening goes back to a clean slate")
        second.cleanUp()
    }
}
