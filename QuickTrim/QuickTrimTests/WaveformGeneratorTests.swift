//
//  WaveformGeneratorTests.swift
//  QuickTrimTests
//
//  Decoding audio into the waveform peak cache.
//

import XCTest

final class WaveformGeneratorTests: XCTestCase {

    func testAToneDecodesToItsPeakAndLoudness() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let url = folder.appendingPathComponent("tone.wav")
        try writeWAV(to: url, duration: 2, frequency: 1000, amplitude: 0.5)

        let data = try await WaveformGenerator.decode(url: url)

        XCTAssertEqual(data.duration, 2, accuracy: 0.01)
        XCTAssertEqual(Double(data.peakLevel), 0.5, accuracy: 0.01)
        let middle = data.bucketCount / 2
        XCTAssertEqual(Double(data.maxSamples[middle]), 0.5, accuracy: 0.02)
        XCTAssertEqual(Double(data.minSamples[middle]), -0.5, accuracy: 0.02)
        XCTAssertEqual(Double(data.rmsSamples[middle]), 0.5 / 2.0.squareRoot(), accuracy: 0.02)
    }

    /// 44.1kHz doesn't divide evenly into 5ms buckets; rounding the bucket
    /// size used to make long waveforms drift seconds out of sync.
    func testBucketsStayInSyncAt44_1kHz() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let url = folder.appendingPathComponent("long.wav")
        try writeWAV(to: url, duration: 120, sampleRate: 44_100, amplitude: 0.3)

        let data = try await WaveformGenerator.decode(url: url)
        let coveredSeconds = Double(data.bucketCount) / data.bucketsPerSecond
        XCTAssertEqual(coveredSeconds, 120, accuracy: 0.02)
    }

    func testSilenceHasNoPeakAndNoBoost() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let url = folder.appendingPathComponent("silence.wav")
        try writeWAV(to: url, duration: 1, amplitude: 0)

        let data = try await WaveformGenerator.decode(url: url)
        XCTAssertEqual(data.peakLevel, 0)
        XCTAssertEqual(data.normalizationGain(targetFill: 0.9), 1)
    }

    func testNormalizationBoostsQuietAudioUpToALimit() {
        func data(peak: Float) -> WaveformData {
            WaveformData(minSamples: [], maxSamples: [], rmsSamples: [], duration: 1, peakLevel: peak, bucketsPerSecond: 200)
        }
        XCTAssertEqual(data(peak: 0.45).normalizationGain(targetFill: 0.9), 2, accuracy: 1e-6)
        XCTAssertEqual(data(peak: 1).normalizationGain(targetFill: 0.9), 1, "Never shrinks loud audio")
        XCTAssertEqual(data(peak: 0.001).normalizationGain(targetFill: 0.9, maxBoost: 10), 10, "Capped")
    }

    func testAFileWithoutAudioIsAnError() async throws {
        let folder = try makeTemporaryDirectory(for: self)
        let url = folder.appendingPathComponent("not-audio.wav")
        try Data("hello".utf8).write(to: url)
        do {
            _ = try await WaveformGenerator.decode(url: url)
            XCTFail("Expected an error")
        } catch {
            // expected
        }
    }
}
