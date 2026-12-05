//
//  TrimSessionTests.swift
//  QuickTrimTests
//
//  Saved sessions: validation against the file, and the on-disk store.
//

import XCTest

final class TrimSessionTests: XCTestCase {

    private func session(
        path: String = "/tmp/a.mov",
        fileSize: Int64? = 100,
        duration: Double = 10,
        regions: [(Double, Double, Bool)],
        savedAt: Date = Date()
    ) -> TrimSession {
        TrimSession(
            path: path,
            fileSize: fileSize,
            duration: duration,
            regions: regions.map { TrimSession.StoredRegion(start: $0.0, end: $0.1, binned: $0.2) },
            crop: TrimSession.Crop(),
            playhead: 1,
            zoom: 2,
            savedAt: savedAt
        )
    }

    // MARK: Validation

    func testValidRegionsAreRestoredWithExactBoundaries() throws {
        let saved = session(regions: [(0, 4, false), (4, 7, true), (7, 10, false)])
        let regions = try XCTUnwrap(saved.validatedRegions(forDuration: 10))
        XCTAssertEqual(regions.map(\.startTime), [0, 4, 7])
        XCTAssertEqual(regions.map(\.endTime), [4, 7, 10])
        XCTAssertEqual(regions.map(\.isBinned), [false, true, false])
    }

    func testRegionsArePinnedToTheCurrentDurationWithinTolerance() throws {
        let saved = session(duration: 10, regions: [(0, 4, false), (4, 10, false)])
        let regions = try XCTUnwrap(saved.validatedRegions(forDuration: 10.05))
        XCTAssertEqual(regions.last?.endTime, 10.05)
    }

    func testOutOfOrderRegionsAreSorted() throws {
        let saved = session(regions: [(4, 10, true), (0, 4, false)])
        let regions = try XCTUnwrap(saved.validatedRegions(forDuration: 10))
        XCTAssertEqual(regions.map(\.isBinned), [false, true])
    }

    func testAChangedDurationIsRejected() {
        let saved = session(duration: 10, regions: [(0, 10, false)])
        XCTAssertNil(saved.validatedRegions(forDuration: 9))
        XCTAssertNil(saved.validatedRegions(forDuration: 0))
    }

    func testBrokenRegionsAreRejected() {
        XCTAssertNil(session(regions: []).validatedRegions(forDuration: 10), "Empty")
        XCTAssertNil(session(regions: [(0, 4, false), (5, 10, false)]).validatedRegions(forDuration: 10), "Gap")
        XCTAssertNil(session(regions: [(0, 6, false), (4, 10, false)]).validatedRegions(forDuration: 10), "Overlap")
        XCTAssertNil(session(regions: [(0, 4, false), (4, 4, false), (4, 10, false)]).validatedRegions(forDuration: 10), "Zero length")
        XCTAssertNil(session(regions: [(1, 10, false)]).validatedRegions(forDuration: 10), "Doesn't start at 0")
        XCTAssertNil(session(regions: [(0, 8, false)]).validatedRegions(forDuration: 10), "Doesn't reach the end")
        XCTAssertNil(session(regions: [(0, .nan, false)]).validatedRegions(forDuration: 10), "Not a number")
    }

    func testHasEdits() {
        XCTAssertFalse(session(regions: [(0, 10, false)]).hasEdits)
        XCTAssertTrue(session(regions: [(0, 10, true)]).hasEdits)
        XCTAssertTrue(session(regions: [(0, 5, false), (5, 10, false)]).hasEdits)
        var cropped = session(regions: [(0, 10, false)])
        cropped.crop.left = 8
        XCTAssertTrue(cropped.hasEdits)
    }

    // MARK: Store

    private func makeStore() throws -> (SessionStore, URL) {
        let root = try makeTemporaryDirectory(for: self)
        return (SessionStore(directory: root.appendingPathComponent("Sessions")), root)
    }

    private func makeMediaFile(at url: URL, bytes: Int) throws {
        try Data(repeating: 7, count: bytes).write(to: url)
    }

    func testSaveAndLoadRoundTrip() throws {
        let (store, root) = try makeStore()
        let media = root.appendingPathComponent("clip.mov")
        try makeMediaFile(at: media, bytes: 1234)

        var saved = session(
            path: SessionStore.canonicalPath(for: media), fileSize: 1234,
            regions: [(0, 3, false), (3, 10, true)]
        )
        saved.crop = TrimSession.Crop(left: 2, top: 4, right: 6, bottom: 8)
        store.save(saved)

        let loaded = try XCTUnwrap(store.session(for: media, duration: 10))
        XCTAssertEqual(loaded.regions, saved.regions)
        XCTAssertEqual(loaded.crop, saved.crop)
        XCTAssertEqual(loaded.playhead, saved.playhead)
        XCTAssertEqual(loaded.zoom, saved.zoom)
    }

    func testAReplacedFileOfADifferentSizeIsNotMatched() throws {
        let (store, root) = try makeStore()
        let media = root.appendingPathComponent("clip.mov")
        try makeMediaFile(at: media, bytes: 1234)
        store.save(session(path: SessionStore.canonicalPath(for: media), fileSize: 999, regions: [(0, 10, true)]))
        XCTAssertNil(store.session(for: media, duration: 10))
    }

    func testAMovedFileIsFoundAndItsOldEntryReplacedOnSave() throws {
        let (store, root) = try makeStore()
        let original = root.appendingPathComponent("clip.mov")
        let moved = root.appendingPathComponent("Renamed clip.mov")
        try makeMediaFile(at: original, bytes: 4321)
        let oldPath = SessionStore.canonicalPath(for: original)
        store.save(session(path: oldPath, fileSize: 4321, regions: [(0, 5, false), (5, 10, true)]))

        try FileManager.default.moveItem(at: original, to: moved)

        let found = try XCTUnwrap(store.session(for: moved, duration: 10))
        XCTAssertEqual(found.path, oldPath)

        var updated = found
        updated.path = SessionStore.canonicalPath(for: moved)
        store.save(updated, previousPath: found.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.sessionFileURL(forPath: oldPath).path))
        XCTAssertNotNil(store.session(for: moved, duration: 10))
    }

    func testACopyDoesNotInheritTheOriginalsSession() throws {
        let (store, root) = try makeStore()
        let original = root.appendingPathComponent("clip.mov")
        let copy = root.appendingPathComponent("clip copy.mov")
        try makeMediaFile(at: original, bytes: 555)
        try makeMediaFile(at: copy, bytes: 555)
        store.save(session(path: SessionStore.canonicalPath(for: original), fileSize: 555, regions: [(0, 10, true)]))
        XCTAssertNil(store.session(for: copy, duration: 10), "The original still exists, so this is a different file")
    }

    func testAMovedFileNeedsAMatchingDuration() throws {
        let (store, root) = try makeStore()
        let original = root.appendingPathComponent("clip.mov")
        try makeMediaFile(at: original, bytes: 555)
        store.save(session(path: SessionStore.canonicalPath(for: original), fileSize: 555, duration: 10, regions: [(0, 10, true)]))
        let moved = root.appendingPathComponent("moved.mov")
        try FileManager.default.moveItem(at: original, to: moved)
        XCTAssertNil(store.session(for: moved, duration: 20))
    }

    func testDamagedOrNewerSessionFilesAreIgnored() throws {
        let (store, root) = try makeStore()
        let media = root.appendingPathComponent("clip.mov")
        try makeMediaFile(at: media, bytes: 10)
        let path = SessionStore.canonicalPath(for: media)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)

        try Data("not json".utf8).write(to: store.sessionFileURL(forPath: path))
        XCTAssertNil(store.session(for: media, duration: 10))

        var future = session(path: path, fileSize: 10, regions: [(0, 10, false)])
        future.version = TrimSession.currentVersion + 1
        store.save(future)
        XCTAssertNil(store.session(for: media, duration: 10))
    }

    // MARK: Names

    func testNamesAreRestoredAndTidied() throws {
        var saved = session(regions: [(0, 4, false), (4, 10, true)])
        saved.regions[0].name = "Intro"
        saved.regions[1].name = "   "
        let regions = try XCTUnwrap(saved.validatedRegions(forDuration: 10))
        XCTAssertEqual(regions.map(\.name), ["Intro", nil])
    }

    func testANameAloneCountsAsAnEdit() {
        var saved = session(regions: [(0, 10, false)])
        saved.regions[0].name = "Whole thing"
        XCTAssertTrue(saved.hasEdits)
    }

    func testSessionsSavedBeforeNamesStillLoad() throws {
        let json = #"{"start":0,"end":10,"binned":false}"#
        let region = try JSONDecoder().decode(TrimSession.StoredRegion.self, from: Data(json.utf8))
        XCTAssertNil(region.name)

        let unnamed = try JSONEncoder().encode(TrimSession.StoredRegion(start: 0, end: 1, binned: false))
        XCTAssertFalse(String(decoding: unnamed, as: UTF8.self).contains("name"),
                       "Unnamed regions are saved exactly as before")
    }
}
