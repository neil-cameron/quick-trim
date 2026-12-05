//
//  TrimSession.swift
//  QuickTrim
//
//  Remembers each file's last state (markers, kept/binned regions, crop,
//  playhead and zoom) so reopening a file picks up where you left off.
//  One small JSON file per media file, in
//  ~/Library/Application Support/QuickTrim/Sessions.
//

import Foundation
import CryptoKit

/// A file's saved editing state.
struct TrimSession: Codable, Equatable {
    struct StoredRegion: Codable, Equatable {
        var start: Double
        var end: Double
        var binned: Bool
        /// Absent in sessions saved before regions could be named.
        var name: String? = nil
    }

    struct Crop: Codable, Equatable {
        var left: Int = 0
        var top: Int = 0
        var right: Int = 0
        var bottom: Int = 0
    }

    static let currentVersion = 1

    var version: Int = TrimSession.currentVersion
    /// Path of the media file when last saved.
    var path: String
    /// Size in bytes, used to recognise the file after a move or rename and
    /// to spot that it has been replaced by a different file.
    var fileSize: Int64?
    /// Media duration in seconds when the regions were made.
    var duration: Double
    var regions: [StoredRegion]
    var crop: Crop
    var playhead: Double
    var zoom: Double
    var savedAt: Date

    /// Regions longer or shorter than this (seconds) mean the file changed.
    static let durationTolerance: Double = 0.1

    /// The saved regions, checked against the file as it is now. Returns nil
    /// if the file's duration has changed or the saved regions don't tile it
    /// cleanly, so a stale or damaged session can never produce broken
    /// regions; the file then opens fresh.
    func validatedRegions(forDuration currentDuration: Double) -> [Region]? {
        guard currentDuration > 0,
              abs(duration - currentDuration) <= Self.durationTolerance,
              !regions.isEmpty else { return nil }

        let sorted = regions.sorted { $0.start < $1.start }
        let gapTolerance = 0.001

        guard abs(sorted[0].start) <= gapTolerance,
              let last = sorted.last,
              abs(last.end - currentDuration) <= Self.durationTolerance else { return nil }

        for (index, region) in sorted.enumerated() {
            guard region.start.isFinite, region.end.isFinite, region.end > region.start else { return nil }
            if index > 0, abs(sorted[index - 1].end - region.start) > gapTolerance { return nil }
        }

        // Rebuild with exact shared boundaries, pinned to 0 and the duration
        var result: [Region] = []
        for (index, stored) in sorted.enumerated() {
            let start = index == 0 ? 0 : result[index - 1].endTime
            let end = index == sorted.count - 1 ? currentDuration : stored.end
            guard end > start else { return nil }
            result.append(Region(startTime: start, endTime: end, isBinned: stored.binned,
                                 name: stored.name.flatMap(Region.cleanedName)))
        }
        return result
    }

    /// False if this is just the untouched starting state (one kept,
    /// unnamed region, no crop): nothing worth offering to undo back from.
    var hasEdits: Bool {
        regions.count > 1 || regions.contains { $0.binned || $0.name != nil } || crop != Crop()
    }
}

/// Reads and writes `TrimSession`s, one JSON file per media file.
final class SessionStore {
    /// Replaceable so tests can use a temporary folder.
    static var shared = SessionStore(directory: SessionStore.defaultDirectory)

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("QuickTrim", isDirectory: true)
            .appendingPathComponent("Sessions", isDirectory: true)
    }

    /// Canonical path for a media file, so the same file always maps to the
    /// same session however it was opened.
    static func canonicalPath(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    static func fileSize(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    func sessionFileURL(forPath path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name).appendingPathExtension("json")
    }

    /// The saved session for a media file, if any. Looks up by path first;
    /// if the file has been moved or renamed, falls back to the session of a
    /// no-longer-existing file with the same size and duration (preferring
    /// one with the same name).
    func session(for url: URL, duration: Double) -> TrimSession? {
        let path = Self.canonicalPath(for: url)
        let size = Self.fileSize(of: url)

        if let session = read(sessionFileURL(forPath: path)) {
            // Same path but a different file (e.g. re-exported over the top)
            if let saved = session.fileSize, let size, saved != size { return nil }
            return session
        }

        // Moved or renamed: need the size to be confident it's the same file
        guard let size else { return nil }
        let name = url.lastPathComponent
        let candidates = allSessions().filter {
            $0.fileSize == size
                && abs($0.duration - duration) <= TrimSession.durationTolerance
                && !FileManager.default.fileExists(atPath: $0.path)
        }
        // Prefer one with the same file name, then the most recent
        return candidates.max { a, b in
            let aNamed = (a.path as NSString).lastPathComponent == name
            let bNamed = (b.path as NSString).lastPathComponent == name
            if aNamed != bNamed { return bNamed }
            return a.savedAt < b.savedAt
        }
    }

    /// Saves a session, replacing any earlier one for the same file (and any
    /// it was found under before the file moved).
    func save(_ session: TrimSession, previousPath: String? = nil) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(session)
            try data.write(to: sessionFileURL(forPath: session.path), options: .atomic)

            if let previousPath, previousPath != session.path {
                try? FileManager.default.removeItem(at: sessionFileURL(forPath: previousPath))
            }
        } catch {
            NSLog("QuickTrim: couldn't save session for %@: %@", session.path, error.localizedDescription)
        }
    }

    private func read(_ fileURL: URL) -> TrimSession? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let session = try? decoder.decode(TrimSession.self, from: data),
              session.version <= TrimSession.currentVersion else { return nil }
        return session
    }

    private func allSessions() -> [TrimSession] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap(read)
    }
}
