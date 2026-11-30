//
//  FilmstripTests.swift
//  QuickTrimTests
//
//  Filmstrip tile timing and stand-in frames.
//

import XCTest
import AppKit

@MainActor
final class FilmstripTests: XCTestCase {

    func testTilesAreCentredInEqualSlices() {
        let times = FilmstripSizing.tileTimes(count: 4, duration: 8)
        XCTAssertEqual(times, [1, 3, 5, 7])
        XCTAssertTrue(FilmstripSizing.tileTimes(count: 0, duration: 8).isEmpty)
        XCTAssertTrue(FilmstripSizing.tileTimes(count: 4, duration: 0).isEmpty)
    }

    func testTileCountIsCapped() {
        XCTAssertEqual(ThumbnailLayout.count(for: 800), 10)
        XCTAssertEqual(ThumbnailLayout.count(for: 1_000_000), ThumbnailLayout.maxCount)
    }

    func testTheNearestLoadedFrameStandsIn() {
        let a = NSImage(size: NSSize(width: 1, height: 1))
        let b = NSImage(size: NSSize(width: 2, height: 2))
        let c = NSImage(size: NSSize(width: 3, height: 3))
        let tiles = [
            FilmstripLoader.Tile(time: 1, image: a),
            FilmstripLoader.Tile(time: 5, image: b),
            FilmstripLoader.Tile(time: 9, image: c),
        ]
        XCTAssertTrue(FilmstripLoader.nearestImage(to: 0, in: tiles) === a)
        XCTAssertTrue(FilmstripLoader.nearestImage(to: 2.9, in: tiles) === a)
        XCTAssertTrue(FilmstripLoader.nearestImage(to: 3.1, in: tiles) === b)
        XCTAssertTrue(FilmstripLoader.nearestImage(to: 8, in: tiles) === c)
        XCTAssertTrue(FilmstripLoader.nearestImage(to: 99, in: tiles) === c)
        XCTAssertNil(FilmstripLoader.nearestImage(to: 1, in: []))
    }

    func testCacheKeysRoundToTenMilliseconds() {
        let url = URL(fileURLWithPath: "/tmp/a.mov")
        let size = CGSize(width: 160, height: 200)
        XCTAssertEqual(FilmstripCache.key(url: url, maximumSize: size, time: 1.234),
                       FilmstripCache.key(url: url, maximumSize: size, time: 1.2341))
        XCTAssertNotEqual(FilmstripCache.key(url: url, maximumSize: size, time: 1.23),
                          FilmstripCache.key(url: url, maximumSize: size, time: 1.24))
    }
}
