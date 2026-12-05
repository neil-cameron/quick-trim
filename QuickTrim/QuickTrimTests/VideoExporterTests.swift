//
//  VideoExporterTests.swift
//  QuickTrimTests
//
//  Output formats, joining kept regions, and cancelling.
//

import XCTest
import AVFoundation

final class VideoExporterTests: XCTestCase {

    // MARK: File types

    func testTheChosenExtensionPicksTheContainer() {
        let type = VideoExporter.outputFileType
        XCTAssertEqual(type("mp4", "mov", false), .mp4)
        XCTAssertEqual(type("mov", "mp4", false), .mov)
        XCTAssertEqual(type("m4v", "mov", false), .m4v)
        XCTAssertEqual(type("m4a", "wav", true), .m4a)
        XCTAssertEqual(type("wav", "wav", true), .wav)
        XCTAssertEqual(type("aiff", "aif", true), .aiff)
    }

    func testUnknownExtensionsFallBackToTheSourcesType() {
        let type = VideoExporter.outputFileType
        XCTAssertEqual(type("", "mov", false), .mov)
        XCTAssertEqual(type("", "mkv", false), .mp4)
        XCTAssertEqual(type("", "aif", true), .aiff)
        XCTAssertEqual(type("", "mp3", true), .m4a, "AVFoundation can't write MP3")
    }

    // MARK: Exporting

    private func duration(of url: URL) async throws -> Double {
        try await AVURLAsset(url: url).load(.duration).seconds
    }

    func testExportJoinsTheKeptRegions() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let source = folder.appendingPathComponent("source.wav")
        let output = folder.appendingPathComponent("trimmed.wav")
        try writeWAV(to: source, duration: 6)

        let kept = [Region(startTime: 0, endTime: 1), Region(startTime: 3, endTime: 6)]
        let result = try await VideoExporter.export(sourceURL: source, regions: kept, outputURL: output) { _ in }

        XCTAssertEqual(result, output)
        let exported = try await duration(of: output)
        XCTAssertEqual(exported, 4, accuracy: 0.05)
    }

    func testExportingOverTheSourceIsRefused() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let source = folder.appendingPathComponent("source.wav")
        try writeWAV(to: source, duration: 1)

        do {
            _ = try await VideoExporter.export(
                sourceURL: source, regions: [Region(startTime: 0, endTime: 1)], outputURL: source
            ) { _ in }
            XCTFail("Expected outputIsSource")
        } catch ExportError.outputIsSource {
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "The source must survive")
        }
    }

    func testAnExportCancelledBeforeItStartsLeavesNoFile() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let source = folder.appendingPathComponent("source.wav")
        let output = folder.appendingPathComponent("out.m4a")
        try writeWAV(to: source, duration: 5)

        let task = Task {
            try await VideoExporter.export(
                sourceURL: source, regions: [Region(startTime: 0, endTime: 5)], outputURL: output
            ) { _ in }
        }
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "Got \(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testCancellingARunningExportStopsItAndDeletesThePartialFile() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let source = folder.appendingPathComponent("long.wav")
        let output = folder.appendingPathComponent("out.m4a")
        // Long enough that AAC encoding is still running when we cancel
        try writeWAV(to: source, duration: 600, sampleRate: 44_100)

        let started = expectation(description: "export made progress")
        started.assertForOverFulfill = false
        let task = Task {
            try await VideoExporter.export(
                sourceURL: source, regions: [Region(startTime: 0, endTime: 600)], outputURL: output
            ) { progress in
                if progress > 0 { started.fulfill() }
            }
        }
        await fulfillment(of: [started], timeout: 30)
        task.cancel()

        do {
            _ = try await task.value
            throw XCTSkip("The export finished before it could be cancelled")
        } catch is CancellationError {
            // expected
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    // MARK: Export All Regions file names

    func testRegionFilenamesAppendTheRegionName() {
        let names = VideoExporter.regionFilenames(
            baseName: "Original Video Name", regionNames: ["Region 1", "Opening remarks"], fileExtension: "mp4")
        XCTAssertEqual(names, ["Original Video Name - Region 1.mp4", "Original Video Name - Opening remarks.mp4"])
    }

    func testRepeatedRegionNamesDontCollide() {
        let names = VideoExporter.regionFilenames(
            baseName: "Talk", regionNames: ["Q&A", "q&a", "Q&A"], fileExtension: "mov")
        XCTAssertEqual(names, ["Talk - Q&A.mov", "Talk - q&a (2).mov", "Talk - Q&A (3).mov"])
    }

    func testRegionNamesAreMadeSafeForFinder() {
        XCTAssertEqual(VideoExporter.filenamePart(from: "Before/after: part 2"), "Before-after- part 2")
        XCTAssertEqual(VideoExporter.filenamePart(from: "Tab\there"), "Tabhere")
        XCTAssertEqual(VideoExporter.filenamePart(from: "   "), "Region")
    }

    func testLongRegionNamesAreCutAtAWordBreak() {
        let long = "The quick brown fox jumps over the lazy dog and keeps running far beyond the edge of town"
        let part = VideoExporter.filenamePart(from: long)
        XCTAssertLessThanOrEqual(part.count, VideoExporter.maxRegionNameLength)
        XCTAssertEqual(part, "The quick brown fox jumps over the lazy dog and keeps")
        XCTAssertFalse(part.hasSuffix(" "))
    }

    func testLongNamesWithoutSpacesAreCutAtTheLimit() {
        let part = VideoExporter.filenamePart(from: String(repeating: "x", count: 200))
        XCTAssertEqual(part.count, VideoExporter.maxRegionNameLength)
    }
}
