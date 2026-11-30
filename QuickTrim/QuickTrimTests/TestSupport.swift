//
//  TestSupport.swift
//  QuickTrimTests
//
//  Shared helpers: temporary folders, generated audio files, and waiting
//  for asynchronous state.
//

import Foundation
import XCTest

/// A fresh temporary folder, removed when the test ends.
func makeTemporaryDirectory(for testCase: XCTestCase) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("QuickTrimTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    testCase.addTeardownBlock {
        try? FileManager.default.removeItem(at: url)
    }
    return url
}

/// Writes a 16-bit PCM WAV file containing a sine tone (or silence when
/// `amplitude` is 0).
func writeWAV(
    to url: URL,
    duration: Double,
    sampleRate: Int = 44_100,
    channels: Int = 1,
    frequency: Double = 440,
    amplitude: Double = 0.5
) throws {
    let frameCount = Int(duration * Double(sampleRate))
    let bytesPerSample = 2
    let dataSize = frameCount * channels * bytesPerSample

    var data = Data(capacity: 44 + dataSize)
    func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    data.append(contentsOf: Array("RIFF".utf8))
    append(UInt32(36 + dataSize))
    data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8))
    append(UInt32(16))                                         // chunk size
    append(UInt16(1))                                          // PCM
    append(UInt16(channels))
    append(UInt32(sampleRate))
    append(UInt32(sampleRate * channels * bytesPerSample))    // byte rate
    append(UInt16(channels * bytesPerSample))                 // block align
    append(UInt16(16))                                         // bits per sample
    data.append(contentsOf: Array("data".utf8))
    append(UInt32(dataSize))

    var samples = [Int16](repeating: 0, count: frameCount * channels)
    if amplitude > 0 {
        let step = 2 * Double.pi * frequency / Double(sampleRate)
        for frame in 0..<frameCount {
            let value = Int16((sin(Double(frame) * step) * amplitude * Double(Int16.max)).rounded())
            for channel in 0..<channels {
                samples[frame * channels + channel] = value
            }
        }
    }
    samples.withUnsafeBytes { data.append(contentsOf: $0) }  // little-endian on Apple platforms

    try data.write(to: url)
}

/// Waits (running the main run loop) until `condition` is true.
@MainActor
func waitUntil(
    timeout: TimeInterval = 10,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline {
            XCTFail("Timed out waiting for condition", file: file, line: line)
            return
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
}
