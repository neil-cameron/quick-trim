//
//  FilmstripLoader.swift
//  QuickTrim
//
//  Loads the timeline's filmstrip frames. Frames are requested in one batch
//  (about 3x faster than one at a time), nearest the playhead first, and
//  shown as they arrive. Frames are cached per file, and while new frames
//  load after a zoom or resize, each tile shows the closest frame already
//  on screen instead of going blank.
//

import AppKit
import AVFoundation

enum ThumbnailLayout {
    /// Preferred on-screen width of one filmstrip frame.
    static let targetWidth: CGFloat = 80
    /// Upper bound on frames per strip: deep zoom (up to 50x) would otherwise
    /// ask for 1,000+ frames per zoom step. Beyond this, tiles widen instead.
    static let maxCount = 300

    static func count(for width: CGFloat) -> Int {
        min(Int(ceil(width / targetWidth)), maxCount)
    }
}

enum FilmstripSizing {
    /// Decoded frame size for a strip of the given height (2x for Retina).
    static func maximumSize(height: CGFloat) -> CGSize {
        CGSize(width: ThumbnailLayout.targetWidth * 2, height: height * 2)
    }

    /// Centre time of each of `count` equal tiles spanning `duration`.
    static func tileTimes(count: Int, duration: Double) -> [Double] {
        guard count > 0, duration > 0 else { return [] }
        let interval = duration / Double(count)
        return (0..<count).map { Double($0) * interval + interval / 2 }
    }
}

/// Decoded filmstrip frames, shared by every strip showing the same file.
final class FilmstripCache {
    static let shared = FilmstripCache()

    private final class Entry {
        let image: NSImage
        init(_ image: NSImage) { self.image = image }
    }

    private let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 96 * 1024 * 1024  // decoded bytes
        return cache
    }()

    /// Frames are keyed to the nearest 10ms of their requested time.
    static func key(url: URL, maximumSize: CGSize, time: Double) -> NSString {
        "\(url.path)|\(Int(maximumSize.width))x\(Int(maximumSize.height))|\(Int((time * 100).rounded()))" as NSString
    }

    func image(for key: NSString) -> NSImage? {
        cache.object(forKey: key)?.image
    }

    func store(_ image: NSImage, pixelCost: Int, for key: NSString) {
        cache.setObject(Entry(image), forKey: key, cost: pixelCost)
    }
}

/// The frames for one filmstrip. Call `update` whenever the file, tile
/// times or tile size change; it is a no-op if nothing changed.
@MainActor
final class FilmstripLoader: ObservableObject {
    struct Tile {
        let time: Double
        var image: NSImage?
    }

    @Published private(set) var tiles: [Tile] = []

    private var url: URL?
    private var times: [Double] = []
    private var maximumSize: CGSize = .zero
    private var asset: AVURLAsset?
    private var generator: AVAssetImageGenerator?
    private var loadTask: Task<Void, Never>?

    /// How long to wait for zooming/resizing to settle before decoding.
    private static let settleDelay: UInt64 = 120_000_000

    deinit {
        loadTask?.cancel()
        generator?.cancelAllCGImageGeneration()
    }

    /// - Parameters:
    ///   - times: source time (seconds) of each tile, left to right.
    ///   - focusTime: frames nearest this time load first (the playhead).
    func update(url: URL?, times: [Double], maximumSize: CGSize, focusTime: Double) {
        guard url != self.url || times != self.times || maximumSize != self.maximumSize else { return }

        let urlChanged = url != self.url
        self.url = url
        self.times = times
        self.maximumSize = maximumSize
        cancelLoading()

        guard let url, !times.isEmpty else {
            tiles = []
            return
        }

        // Fill every tile straight away: a cached frame for its exact time,
        // or else the nearest frame already showing (nothing, for a new file).
        let previous = urlChanged ? [] : tiles.filter { $0.image != nil }
        var missing: [Int] = []
        var newTiles: [Tile] = []
        newTiles.reserveCapacity(times.count)
        for (index, time) in times.enumerated() {
            let key = FilmstripCache.key(url: url, maximumSize: maximumSize, time: time)
            if let image = FilmstripCache.shared.image(for: key) {
                newTiles.append(Tile(time: time, image: image))
            } else {
                newTiles.append(Tile(time: time, image: Self.nearestImage(to: time, in: previous)))
                missing.append(index)
            }
        }
        tiles = newTiles
        guard !missing.isEmpty else { return }

        // Load the rest, nearest the playhead first
        missing.sort { abs(times[$0] - focusTime) < abs(times[$1] - focusTime) }
        let generator = makeImageGenerator(for: url, maximumSize: maximumSize)
        let requestedTimes = missing.map { CMTime(seconds: times[$0], preferredTimescale: 600) }
        // Results are matched back to tiles by their requested time
        var tilesForTime: [CMTimeValue: [Int]] = [:]
        for (index, time) in zip(missing, requestedTimes) {
            tilesForTime[time.convertScale(600, method: .default).value, default: []].append(index)
        }
        let waitFirst = !previous.isEmpty  // zoom/resize in progress: let it settle

        loadTask = Task { [weak self] in
            if waitFirst {
                try? await Task.sleep(nanoseconds: Self.settleDelay)
                if Task.isCancelled { return }
            }

            var pending: [(index: Int, image: NSImage)] = []
            var lastFlush = Date()

            for await result in generator.images(for: requestedTimes) {
                if Task.isCancelled { return }
                guard case let .success(requestedTime, cgImage, _) = result,
                      let indices = tilesForTime[requestedTime.convertScale(600, method: .default).value] else { continue }

                let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                for index in indices {
                    let key = FilmstripCache.key(url: url, maximumSize: maximumSize, time: times[index])
                    FilmstripCache.shared.store(image, pixelCost: cgImage.width * cgImage.height * 4, for: key)
                    pending.append((index, image))
                }

                // Publish in small batches so 300 tiles don't mean 300 redraws
                if pending.count >= 24 || Date().timeIntervalSince(lastFlush) > 0.1 {
                    self?.apply(pending, times: times)
                    pending.removeAll(keepingCapacity: true)
                    lastFlush = Date()
                }
            }
            if !Task.isCancelled {
                self?.apply(pending, times: times)
            }
        }
    }

    private func apply(_ results: [(index: Int, image: NSImage)], times: [Double]) {
        // Ignore results for a layout that has since been replaced
        guard !results.isEmpty, times == self.times, tiles.count == times.count else { return }
        var updated = tiles
        for result in results {
            updated[result.index].image = result.image
        }
        tiles = updated
    }

    private func cancelLoading() {
        loadTask?.cancel()
        loadTask = nil
        generator?.cancelAllCGImageGeneration()
        generator = nil
    }

    /// A fresh generator per batch (the asset is reused), so cancelling an
    /// old batch can never cancel frames requested by the next one.
    private func makeImageGenerator(for url: URL, maximumSize: CGSize) -> AVAssetImageGenerator {
        if asset?.url != url {
            asset = AVURLAsset(url: url)
        }
        let generator = AVAssetImageGenerator(asset: asset ?? AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        self.generator = generator
        return generator
    }

    /// The image of the tile closest in time (tiles are sorted by time).
    static func nearestImage(to time: Double, in tiles: [Tile]) -> NSImage? {
        guard !tiles.isEmpty else { return nil }
        var low = 0
        var high = tiles.count - 1
        while low < high {
            let mid = (low + high) / 2
            if tiles[mid].time < time { low = mid + 1 } else { high = mid }
        }
        if low > 0, abs(tiles[low - 1].time - time) <= abs(tiles[low].time - time) {
            return tiles[low - 1].image
        }
        return tiles[low].image
    }
}
