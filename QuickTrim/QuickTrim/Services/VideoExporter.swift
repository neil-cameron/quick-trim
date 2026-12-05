//
//  VideoExporter.swift
//  QuickTrim
//
//  Handles lossless video export using AVFoundation
//

import Foundation
import AVFoundation

enum ExportError: LocalizedError {
    case noVideoURL
    case noRegionsToExport
    case exportFailed(String)
    case assetLoadFailed
    case compositionFailed
    case outputIsSource

    var errorDescription: String? {
        switch self {
        case .noVideoURL:
            return "No video file loaded"
        case .noRegionsToExport:
            return "No regions selected for export"
        case .exportFailed(let message):
            return "Export failed: \(message)"
        case .assetLoadFailed:
            return "Failed to load video asset"
        case .compositionFailed:
            return "Failed to create video composition"
        case .outputIsSource:
            return "QuickTrim can't overwrite the file it's trimming. Choose a different name or location."
        }
    }
}

struct ExportOptions {
    var removeAudio: Bool = false
    var transcodeOutput: Bool = false
    var cropLeft: Int = 0
    var cropTop: Int = 0
    var cropRight: Int = 0
    var cropBottom: Int = 0
    var videoSize: CGSize = .zero

    var hasCrop: Bool {
        cropLeft > 0 || cropTop > 0 || cropRight > 0 || cropBottom > 0
    }
}

class VideoExporter {

    static func export(
        sourceURL: URL,
        regions: [Region],
        outputURL: URL,
        options: ExportOptions = ExportOptions(),
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard !regions.isEmpty else {
            throw ExportError.noRegionsToExport
        }

        // Sort regions by start time
        let sortedRegions = regions.sorted { $0.startTime < $1.startTime }

        // The output is deleted before exporting (the user confirmed Replace in
        // the save panel) — if that's the source itself, we'd destroy the
        // original before reading it.
        if outputURL.standardizedFileURL.resolvingSymlinksInPath()
            == sourceURL.standardizedFileURL.resolvingSymlinksInPath() {
            throw ExportError.outputIsSource
        }

        // Remove existing file if it exists (user chose to overwrite via save panel)
        try? FileManager.default.removeItem(at: outputURL)

        // Load source asset
        let sourceAsset = AVURLAsset(url: sourceURL)

        // Try to use AVAssetExportSession with passthrough for near-lossless export.
        // A failed or cancelled export leaves a partial file behind; remove it
        // (the user already agreed to replace whatever was there before).
        let success: Bool
        do {
            success = try await exportWithComposition(
                sourceAsset: sourceAsset,
                regions: sortedRegions,
                outputURL: outputURL,
                options: options,
                progressHandler: progressHandler
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            // However the cancellation surfaced (an asset load or the
            // session), report it as a cancellation, not a failure
            if Task.isCancelled { throw CancellationError() }
            throw error
        }

        if success {
            return outputURL
        } else {
            throw ExportError.exportFailed("Export session failed")
        }
    }

    private static func exportWithComposition(
        sourceAsset: AVURLAsset,
        regions: [Region],
        outputURL: URL,
        options: ExportOptions,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws -> Bool {

        // Create composition
        let composition = AVMutableComposition()

        // Get tracks from source
        let videoTracks = try await sourceAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await sourceAsset.loadTracks(withMediaType: .audio)

        let isAudioOnly = videoTracks.isEmpty && !audioTracks.isEmpty

        // Require at least one track type
        guard !videoTracks.isEmpty || !audioTracks.isEmpty else {
            throw ExportError.assetLoadFailed
        }

        // Add composition tracks
        var compositionVideoTrack: AVMutableCompositionTrack?
        // Keep every audio track (screen recordings often carry mic +
        // system audio as separate tracks), paired with its source track.
        var audioTrackPairs: [(source: AVAssetTrack, destination: AVMutableCompositionTrack)] = []

        if videoTracks.first != nil {
            compositionVideoTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
        }

        if !options.removeAudio {
            for sourceAudioTrack in audioTracks {
                if let destination = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) {
                    audioTrackPairs.append((sourceAudioTrack, destination))
                }
            }
        }

        // Insert time ranges from each region
        var currentTime = CMTime.zero

        for region in regions {
            let startTime = CMTime(seconds: region.startTime, preferredTimescale: 600)
            let endTime = CMTime(seconds: region.endTime, preferredTimescale: 600)
            let timeRange = CMTimeRange(start: startTime, end: endTime)

            do {
                // Insert video if available
                if let sourceVideoTrack = videoTracks.first,
                   let videoTrack = compositionVideoTrack {
                    try videoTrack.insertTimeRange(
                        timeRange,
                        of: sourceVideoTrack,
                        at: currentTime
                    )
                }

                for (sourceAudioTrack, destinationTrack) in audioTrackPairs {
                    try destinationTrack.insertTimeRange(
                        timeRange,
                        of: sourceAudioTrack,
                        at: currentTime
                    )
                }

                currentTime = CMTimeAdd(currentTime, CMTimeSubtract(endTime, startTime))
            } catch {
                print("Failed to insert time range: \(error)")
                throw ExportError.compositionFailed
            }
        }

        // Preserve video orientation if video exists
        var preferredTransform: CGAffineTransform = .identity
        if let sourceVideoTrack = videoTracks.first,
           let videoTrack = compositionVideoTrack {
            preferredTransform = try await sourceVideoTrack.load(.preferredTransform)
            videoTrack.preferredTransform = preferredTransform
        }

        // Build video composition for crop if needed
        var videoComposition: AVVideoComposition? = nil
        if options.hasCrop, let videoTrack = compositionVideoTrack {
            // Round down to even: H.264/HEVC encoders require even dimensions
            let croppedWidth = max(2, (Int(options.videoSize.width) - options.cropLeft - options.cropRight) & ~1)
            let croppedHeight = max(2, (Int(options.videoSize.height) - options.cropTop - options.cropBottom) & ~1)

            let cropTranslation = CGAffineTransform(
                translationX: -CGFloat(options.cropLeft),
                y: -CGFloat(options.cropTop)
            )

            let mutableVC = AVMutableVideoComposition()
            mutableVC.renderSize = CGSize(width: croppedWidth, height: croppedHeight)

            let nominalFrameRate: Float
            if let sourceVideoTrack = videoTracks.first {
                nominalFrameRate = try await sourceVideoTrack.load(.nominalFrameRate)
            } else {
                nominalFrameRate = 30
            }
            mutableVC.frameDuration = CMTime(value: 1, timescale: CMTimeScale(nominalFrameRate > 0 ? nominalFrameRate : 30))

            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, end: composition.duration)

            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            layerInstruction.setTransform(
                preferredTransform.concatenating(cropTranslation),
                at: .zero
            )

            instruction.layerInstructions = [layerInstruction]
            mutableVC.instructions = [instruction]
            videoComposition = mutableVC
        }

        let outputFileType = Self.outputFileType(
            outputExtension: outputURL.pathExtension.lowercased(),
            sourceExtension: sourceAsset.url.pathExtension.lowercased(),
            isAudioOnly: isAudioOnly
        )

        // If transcoding or crop requested, skip passthrough and re-encode directly
        if options.transcodeOutput || options.hasCrop {
            return try await exportWithHighQuality(
                composition: composition,
                outputURL: outputURL,
                outputFileType: outputFileType,
                videoComposition: videoComposition,
                progressHandler: progressHandler
            )
        }

        // Create export session - try passthrough first
        if let exportSession = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) {
            exportSession.outputURL = outputURL
            exportSession.outputFileType = outputFileType
            exportSession.shouldOptimizeForNetworkUse = false

            try await run(exportSession, progressHandler: progressHandler)

            switch exportSession.status {
            case .completed:
                await MainActor.run { progressHandler(1.0) }
                return true
            case .failed:
                // Cancelling can surface as a failure; don't start a re-encode
                try Task.checkCancellation()
                // If passthrough failed, try high quality encoding
                try? FileManager.default.removeItem(at: outputURL)
                return try await exportWithHighQuality(
                    composition: composition,
                    outputURL: outputURL,
                    outputFileType: outputFileType,
                    progressHandler: progressHandler
                )
            case .cancelled:
                throw CancellationError()
            default:
                throw ExportError.exportFailed("Unexpected export status: \(exportSession.status.rawValue)")
            }
        } else {
            // Fall back to high quality preset
            return try await exportWithHighQuality(
                composition: composition,
                outputURL: outputURL,
                outputFileType: outputFileType,
                progressHandler: progressHandler
            )
        }
    }

    /// Container for the export. The extension the user chose in the save
    /// panel wins (so "clip.mp4" really is an MP4); the source's type is the
    /// fallback for unrecognised extensions.
    static func outputFileType(
        outputExtension: String,
        sourceExtension: String,
        isAudioOnly: Bool
    ) -> AVFileType {
        if isAudioOnly {
            switch outputExtension {
            case "m4a": return .m4a
            case "wav", "wave": return .wav
            case "aif", "aiff": return .aiff
            default: break
            }
            switch sourceExtension {
            case "aiff", "aif": return .aiff
            case "wav", "wave": return .wav
            default: return .m4a  // incl. MP3, which AVFoundation can't write
            }
        } else {
            switch outputExtension {
            case "mov": return .mov
            case "m4v": return .m4v
            case "mp4": return .mp4
            default: break
            }
            switch sourceExtension {
            case "mov": return .mov
            case "m4v": return .m4v
            default: return .mp4
            }
        }
    }

    private static func exportWithHighQuality(
        composition: AVComposition,
        outputURL: URL,
        outputFileType: AVFileType,
        videoComposition: AVVideoComposition? = nil,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws -> Bool {

        // Remove existing file if any (from failed passthrough attempt)
        try? FileManager.default.removeItem(at: outputURL)

        // Determine preset based on whether this is audio-only.
        // AppleM4A only writes .m4a containers; WAV/AIFF hold LPCM already,
        // so passthrough is the correct (and lossless) writer for them —
        // pairing AppleM4A with a .wav/.aiff file type fails the session.
        let presetName: String
        switch outputFileType {
        case .m4a:
            presetName = AVAssetExportPresetAppleM4A
        case .wav, .aiff:
            presetName = AVAssetExportPresetPassthrough
        default:
            presetName = AVAssetExportPresetHighestQuality
        }

        guard let exportSession = AVAssetExportSession(
            asset: composition,
            presetName: presetName
        ) else {
            throw ExportError.exportFailed("Could not create export session")
        }

        exportSession.outputURL = outputURL
        exportSession.outputFileType = outputFileType
        exportSession.shouldOptimizeForNetworkUse = false
        exportSession.videoComposition = videoComposition

        try await run(exportSession, progressHandler: progressHandler)

        switch exportSession.status {
        case .completed:
            await MainActor.run { progressHandler(1.0) }
            return true
        case .failed:
            try Task.checkCancellation()
            if let error = exportSession.error {
                throw ExportError.exportFailed(error.localizedDescription)
            }
            throw ExportError.exportFailed("Unknown error")
        case .cancelled:
            throw CancellationError()
        default:
            throw ExportError.exportFailed("Unexpected export status: \(exportSession.status.rawValue)")
        }
    }

    /// Runs an export session to completion while reporting its progress.
    /// Cancelling the calling task cancels the session (it then finishes
    /// with status `.cancelled`).
    private static func run(
        _ exportSession: AVAssetExportSession,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws {
        // Don't start a session for an export that was already cancelled
        try Task.checkCancellation()

        // Monitor progress in background
        let progressTask = Task.detached {
            while !Task.isCancelled {
                let progress = exportSession.progress
                await MainActor.run {
                    progressHandler(Double(progress))
                }
                try? await Task.sleep(nanoseconds: 100_000_000) // 0.1 seconds
            }
        }

        await withTaskCancellationHandler {
            await exportSession.export()
        } onCancel: {
            exportSession.cancelExport()
        }

        progressTask.cancel()
    }

}

// MARK: - Export All Regions file names

extension VideoExporter {
    /// Region names longer than this are cut down in file names.
    static let maxRegionNameLength = 60

    /// "<base> - <region name>.<ext>" for each region, in order. Names are
    /// made safe for Finder and cut to `maxRegionNameLength`; repeats get
    /// " (2)", " (3)"… so no two files collide (ignoring case, as macOS does).
    static func regionFilenames(baseName: String, regionNames: [String], fileExtension: String) -> [String] {
        var used = Set<String>()
        return regionNames.map { name in
            let stem = "\(baseName) - \(filenamePart(from: name))"
            var candidate = stem
            var number = 2
            while used.contains(candidate.lowercased()) {
                candidate = "\(stem) (\(number))"
                number += 1
            }
            used.insert(candidate.lowercased())
            return fileExtension.isEmpty ? candidate : "\(candidate).\(fileExtension)"
        }
    }

    /// A region name as part of a file name: slashes and colons (which
    /// Finder can't show in names) become hyphens, control characters go,
    /// and long names are cut at a word break near the limit if there is one.
    static func filenamePart(from name: String, maxLength: Int = maxRegionNameLength) -> String {
        let cleaned = String(String.UnicodeScalarView(name.unicodeScalars.compactMap { scalar in
            if scalar == "/" || scalar == ":" { return "-" }
            return CharacterSet.controlCharacters.contains(scalar) ? nil : scalar
        }))
        var text = cleaned.trimmingCharacters(in: .whitespaces)

        if text.count > maxLength {
            var cut = String(text.prefix(maxLength))
            if let space = cut.lastIndex(of: " "),
               cut.distance(from: cut.startIndex, to: space) >= maxLength * 3 / 4 {
                cut = String(cut[..<space])
            }
            text = cut.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—,;.")))
        }
        return text.isEmpty ? "Region" : text
    }
}
