//
//  AppState.swift
//  QuickTrim
//

import SwiftUI
import AVFoundation
import Combine
import UniformTypeIdentifiers

class AppState: ObservableObject {
    /// Tolerance for time comparisons (seconds). Accounts for floating-point imprecision in seek operations.
    static let timeTolerance: Double = 0.01

    /// A playhead this close before a marker counts as being in the region
    /// after it. Seeks can land a hair short of the requested time, and
    /// clicking a region must not leave the playhead "in" the one before.
    static let boundarySnap: Double = 0.001

    /// Seek times use nanoseconds: a coarse timescale such as 1/600 s rounds
    /// down, so seeking to a region's start would land just before it.
    static func playerTime(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
    }

    // Media state
    @Published var videoURL: URL?
    @Published var player: AVPlayer?
    @Published var duration: Double = 0
    @Published var currentTime: Double = 0
    @Published var frameRate: Double = 30
    @Published var isPlaying: Bool = false
    @Published var isAudioOnly: Bool = false
    @Published var hasAudioTrack: Bool = false

    // Regions
    @Published var regions: [Region] = []

    // Timeline
    @Published var timelineZoom: Double = 1.0
    @Published var skimmingEnabled: Bool = true  // Enabled by default
    @Published var previewModeEnabled: Bool = false
    @Published var capturePlayheadEnabled: Bool = false  // Auto-scroll to keep playhead visible

    // Preview mode computed properties
    var keptRegions: [Region] {
        regions.filter { !$0.isBinned }.sorted { $0.startTime < $1.startTime }
    }

    var previewDuration: Double {
        keptRegions.reduce(0) { $0 + $1.duration }
    }

    var previewCurrentTime: Double {
        convertToPreviewTime(currentTime)
    }

    // Convert source time to preview time (collapsed timeline position)
    func convertToPreviewTime(_ sourceTime: Double) -> Double {
        var previewTime: Double = 0

        for region in keptRegions {
            if sourceTime < region.startTime {
                // Before this region
                return previewTime
            } else if sourceTime >= region.startTime && sourceTime <= region.endTime {
                // Inside this region
                return previewTime + (sourceTime - region.startTime)
            } else {
                // After this region, accumulate its duration
                previewTime += region.duration
            }
        }

        return previewTime
    }

    // Convert preview time back to source time
    func convertFromPreviewTime(_ previewTime: Double) -> Double {
        var remainingTime = previewTime

        for region in keptRegions {
            if remainingTime <= region.duration {
                return region.startTime + remainingTime
            }
            remainingTime -= region.duration
        }

        // If we're past all regions, return end of last region
        return keptRegions.last?.endTime ?? 0
    }

    // UI state
    @Published var isExporting: Bool = false
    @Published var exportProgress: Double = 0
    /// Cancel was pressed; the export is winding down.
    /// File › Define Regions from VTT sheet.
    @Published var isShowingVTTSheet = false
    @Published var isCancellingExport: Bool = false
    private var exportTask: Task<Void, Never>?

    // Export options
    @Published var exportRemoveAudio: Bool = false
    @Published var exportTranscode: Bool = false
    /// Export each kept region as its own file into a chosen folder. Off
    /// for each file opened.
    @Published var exportAllRegions: Bool = false

    // Crop
    @Published var cropLeft: Int = 0
    @Published var cropTop: Int = 0
    @Published var cropRight: Int = 0
    @Published var cropBottom: Int = 0
    @Published var isCropModeActive: Bool = false
    @Published var videoNativeSize: CGSize = .zero

    var hasCrop: Bool {
        cropLeft > 0 || cropTop > 0 || cropRight > 0 || cropBottom > 0
    }

    var croppedSize: CGSize {
        let w = max(1, Int(videoNativeSize.width) - cropLeft - cropRight)
        let h = max(1, Int(videoNativeSize.height) - cropTop - cropBottom)
        return CGSize(width: w, height: h)
    }

    func resetCrop() {
        cropLeft = 0
        cropTop = 0
        cropRight = 0
        cropBottom = 0
    }

    // Undo/Redo
    private var undoStack: [RegionState] = []
    private var redoStack: [RegionState] = []

    // Session persistence (see TrimSession.swift). Each file's markers,
    // crop, playhead and zoom are saved as you work and restored on reopen.
    /// True once the open file's regions are set up; nothing is saved before
    /// then, so a half-loaded file can never overwrite its saved session.
    private var sessionReady = false
    private var sessionFileSize: Int64?
    /// Where the session was found if the file has since moved (that old
    /// entry is replaced on the next save).
    private var sessionPreviousPath: String?
    private var lastSavedSession: TrimSession?
    private var autosaveCancellable: AnyCancellable?

    var canExport: Bool {
        guard videoURL != nil, !regions.isEmpty else { return false }
        // At least one region must NOT be binned
        return regions.contains { !$0.isBinned }
    }

    var currentRegionID: Region.ID? {
        region(containing: currentTime)?.id
    }

    private var timeObserver: Any?
    private var cancellables = Set<AnyCancellable>()
    private var isAccessingSecurityScopedResource = false

    // Audio skimming
    private var skimStopTask: Task<Void, Never>?
    @Published var isSkimming: Bool = false

    // Set by seekToStart so togglePlayPause always seek-then-plays from
    // the intended position, avoiding AVPlayer race conditions.
    // Cleared only by togglePlayPause after it has used the value.
    private var pendingSeekTime: Double?

    // Set when play starts from a known-good position (e.g. after Home+Space).
    // Prevents handlePreviewModePlayback from interfering before the time
    // observer has caught up to the actual seek position.
    private var safePlaybackStartTime: Double?

    init() {
        // Save a moment after editing, seeking or playback settles
        let changes: [AnyPublisher<Void, Never>] = [
            $regions.map { _ in () }.eraseToAnyPublisher(),
            $cropLeft.map { _ in () }.eraseToAnyPublisher(),
            $cropTop.map { _ in () }.eraseToAnyPublisher(),
            $cropRight.map { _ in () }.eraseToAnyPublisher(),
            $cropBottom.map { _ in () }.eraseToAnyPublisher(),
            $timelineZoom.map { _ in () }.eraseToAnyPublisher(),
            $currentTime.map { _ in () }.eraseToAnyPublisher(),
        ]
        autosaveCancellable = Publishers.MergeMany(changes)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.saveSession() }
    }

    deinit {
        cleanUp()
    }

    func openVideo(url: URL) {
        // Clean up previous video
        cleanUp()

        // Start accessing security-scoped resource for sandboxed apps
        isAccessingSecurityScopedResource = url.startAccessingSecurityScopedResource()

        videoURL = url

        let asset = AVURLAsset(url: url)
        let playerItem = AVPlayerItem(asset: asset)
        player = AVPlayer(playerItem: playerItem)

        // Get duration and frame rate
        Task { @MainActor in
            do {
                let durationValue = try await asset.load(.duration)

                // Check for video and audio tracks
                let videoTracks = try await asset.loadTracks(withMediaType: .video)
                let audioTracks = try await asset.loadTracks(withMediaType: .audio)

                // If another file was opened while this one loaded, drop
                // these results rather than overwrite the newer file's state.
                guard self.videoURL == url else { return }

                self.duration = CMTimeGetSeconds(durationValue)

                self.hasAudioTrack = audioTracks.first != nil

                if let videoTrack = videoTracks.first {
                    // Has video track - treat as video file
                    self.isAudioOnly = false
                    // Some variable-frame-rate files report 0; fall back so
                    // frame stepping (1/frameRate) never divides by zero.
                    let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)

                    // Load native video size (accounting for rotation)
                    let naturalSize = try await videoTrack.load(.naturalSize)
                    let preferredTransform = try await videoTrack.load(.preferredTransform)
                    guard self.videoURL == url else { return }

                    self.frameRate = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0
                    let transformedSize = naturalSize.applying(preferredTransform)
                    self.videoNativeSize = CGSize(width: abs(transformedSize.width), height: abs(transformedSize.height))
                } else if audioTracks.first != nil {
                    // No video track but has audio - audio-only file
                    self.isAudioOnly = true
                    self.frameRate = 30.0  // Use standard rate for UI timeline
                } else {
                    // No usable tracks
                    self.presentOpenFailure(
                        for: url,
                        reason: "The file contains no playable video or audio."
                    )
                    return
                }

                // Pick up where you left off, or start with a single region
                // covering the entire media
                self.restoreSession(for: url)

            } catch {
                guard self.videoURL == url else { return }
                self.presentOpenFailure(for: url, reason: error.localizedDescription)
            }
        }

        // Observe playback time
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player?.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            let newTime = CMTimeGetSeconds(time)
            self.currentTime = newTime

            // In preview mode, skip binned regions during playback
            if self.previewModeEnabled && self.isPlaying {
                self.handlePreviewModePlayback(currentTime: newTime)
            }
        }

        // Observe playing state
        player?.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                self?.isPlaying = status == .playing
            }
            .store(in: &cancellables)
    }

    /// Tell the user a file couldn't be opened and reset to the drop zone
    /// instead of leaving the window half-loaded.
    private func presentOpenFailure(for url: URL, reason: String) {
        cleanUp()

        let alert = NSAlert()
        alert.messageText = "Could Not Open \u{201C}\(url.lastPathComponent)\u{201D}"
        alert.informativeText = reason
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    func cleanUp() {
        // Save the outgoing file's state before it's cleared
        saveSession()
        sessionReady = false
        sessionFileSize = nil
        sessionPreviousPath = nil
        lastSavedSession = nil

        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
        player?.pause()
        player = nil

        // Stop accessing security-scoped resource
        if isAccessingSecurityScopedResource, let url = videoURL {
            url.stopAccessingSecurityScopedResource()
            isAccessingSecurityScopedResource = false
        }

        videoURL = nil
        duration = 0
        currentTime = 0
        isAudioOnly = false
        hasAudioTrack = false
        videoNativeSize = .zero
        cropLeft = 0
        cropTop = 0
        cropRight = 0
        cropBottom = 0
        isCropModeActive = false
        isShowingVTTSheet = false
        exportAllRegions = false
        regions = []
        undoStack = []
        redoStack = []
        cancellables.removeAll()

        // Transient playback state from the previous file (e.g. a pending
        // Home target) must not leak into the next one.
        isPlaying = false
        skimStopTask?.cancel()
        skimStopTask = nil
        isSkimming = false
        pendingSeekTime = nil
        safePlaybackStartTime = nil
    }

    // MARK: - Session Persistence

    /// Restores the file's saved session if there is a valid one, otherwise
    /// starts fresh. Called once the duration and tracks are known.
    private func restoreSession(for url: URL) {
        let freshRegions = [Region(startTime: 0, endTime: duration)]
        undoStack = []
        redoStack = []
        sessionFileSize = SessionStore.fileSize(of: url)

        guard let session = SessionStore.shared.session(for: url, duration: duration),
              let restored = session.validatedRegions(forDuration: duration) else {
            regions = freshRegions
            sessionReady = true
            return
        }

        regions = restored
        // ⌘Z right after opening goes back to a clean slate
        if restored.count > 1 || restored.contains(where: { $0.isBinned || $0.name != nil }) {
            undoStack = [RegionState(regions: freshRegions)]
        }

        let crop = session.crop
        let width = Int(videoNativeSize.width)
        let height = Int(videoNativeSize.height)
        if !isAudioOnly, width > 0, height > 0,
           min(crop.left, crop.top, crop.right, crop.bottom) >= 0,
           crop.left + crop.right < width, crop.top + crop.bottom < height {
            cropLeft = crop.left
            cropTop = crop.top
            cropRight = crop.right
            cropBottom = crop.bottom
        }

        if session.playhead > 0, session.playhead < duration {
            restorePlayhead(to: session.playhead)
        }
        if session.zoom.isFinite {
            timelineZoom = min(max(session.zoom, 1.0), Self.maxTimelineZoom)
        }

        let path = SessionStore.canonicalPath(for: url)
        sessionPreviousPath = session.path != path ? session.path : nil
        lastSavedSession = sessionPreviousPath == nil ? session : nil
        sessionReady = true
    }

    /// Seeks to a restored playhead once the player can seek. (The
    /// subscription lives in `cancellables`, so it's dropped if another file
    /// is opened first.)
    private func restorePlayhead(to time: Double) {
        currentTime = time
        guard let item = player?.currentItem else { return }
        if item.status == .readyToPlay {
            seek(to: time)
            return
        }
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .first { $0 == .readyToPlay }
            .sink { [weak self] _ in
                self?.seek(to: time)
            }
            .store(in: &cancellables)
    }

    /// Saves the open file's state (no-op until it has finished loading, or
    /// if nothing changed since the last save).
    func saveSession() {
        guard sessionReady, let url = videoURL, duration > 0, !regions.isEmpty else { return }

        let session = TrimSession(
            path: SessionStore.canonicalPath(for: url),
            fileSize: sessionFileSize,
            duration: duration,
            regions: regions
                .sorted { $0.startTime < $1.startTime }
                .map { TrimSession.StoredRegion(start: $0.startTime, end: $0.endTime,
                                                binned: $0.isBinned, name: $0.name) },
            crop: TrimSession.Crop(left: cropLeft, top: cropTop, right: cropRight, bottom: cropBottom),
            playhead: currentTime,
            zoom: timelineZoom,
            savedAt: Date()
        )

        if let last = lastSavedSession {
            var unchanged = session
            unchanged.savedAt = last.savedAt
            if unchanged == last { return }
        }

        SessionStore.shared.save(session, previousPath: sessionPreviousPath)
        sessionPreviousPath = nil
        lastSavedSession = session
    }

    // MARK: - Region Management

    private func saveStateForUndo() {
        undoStack.append(RegionState(regions: regions))
        redoStack.removeAll()
    }

    func markTrim() {
        guard duration > 0 else { return }
        guard currentTime > 0 && currentTime < duration else { return }

        // Find the region containing the current time
        guard let regionIndex = regions.firstIndex(where: { $0.contains(time: currentTime) }) else { return }

        let region = regions[regionIndex]

        // Don't split within a frame of the region's edges — otherwise two
        // marks at (nearly) the same spot create a zero-length region.
        let minGap = max(Self.timeTolerance, 1.0 / frameRate)
        if abs(currentTime - region.startTime) < minGap || abs(currentTime - region.endTime) < minGap {
            return
        }

        saveStateForUndo()

        // Split the region at current time; both halves keep its name
        let leftRegion = Region(startTime: region.startTime, endTime: currentTime,
                                isBinned: region.isBinned, name: region.name)
        let rightRegion = Region(startTime: currentTime, endTime: region.endTime,
                                 isBinned: region.isBinned, name: region.name)

        regions.remove(at: regionIndex)
        regions.insert(contentsOf: [leftRegion, rightRegion], at: regionIndex)
    }

    func toggleBin(for region: Region) {
        guard let index = regions.firstIndex(where: { $0.id == region.id }) else { return }

        saveStateForUndo()
        regions[index].isBinned.toggle()
    }

    /// Regions for the open file from VTT-style timestamp lines, or nil if
    /// none of them can be used.
    func vttPlan(for ranges: [KeepRange]) -> VTTRegions.Plan? {
        VTTRegions.plan(for: ranges, duration: duration, minimumLength: 1.0 / frameRate)
    }

    /// Replaces every region with `plan`'s, as one undoable step.
    func defineRegions(_ plan: VTTRegions.Plan) {
        guard duration > 0, !plan.regions.isEmpty else { return }
        saveStateForUndo()
        regions = plan.regions
    }

        /// Renames a region. An empty name goes back to the numbered default.
    func renameRegion(_ region: Region, to text: String) {
        guard let index = regions.firstIndex(where: { $0.id == region.id }) else { return }
        let name = Region.cleanedName(text)
        guard regions[index].name != name else { return }

        saveStateForUndo()
        regions[index].name = name
    }

    func toggleBinForCurrentRegion() {
        guard let region = region(containing: currentTime) else { return }
        toggleBin(for: region)
    }

    func canRemoveStartMarker(for region: Region) -> Bool {
        guard let index = regions.firstIndex(where: { $0.id == region.id }) else { return false }
        return index > 0
    }

    func removeStartMarker(for region: Region) {
        guard let index = regions.firstIndex(where: { $0.id == region.id }), index > 0 else { return }

        saveStateForUndo()

        // The region is absorbed into the previous one, so the previous
        // region's kept/binned state wins (deleting the marker between a
        // kept and a binned region must not bin the kept part). Its name
        // wins too, unless only the absorbed region was named.
        let previousRegion = regions[index - 1]
        let mergedRegion = Region(
            startTime: previousRegion.startTime,
            endTime: regions[index].endTime,
            isBinned: previousRegion.isBinned,
            name: previousRegion.name ?? regions[index].name
        )

        regions.removeSubrange((index - 1)...index)
        regions.insert(mergedRegion, at: index - 1)
    }

    // MARK: - Marker Dragging

    /// Call once when a marker drag starts, so the whole drag is one undo step.
    func beginMarkerDrag() {
        saveStateForUndo()
    }

    /// Move marker `index` (the boundary between regions[index] and
    /// regions[index + 1]) to `time`, snapped to a frame and clamped so
    /// neither neighbouring region gets shorter than one frame.
    /// Returns the time actually applied.
    @discardableResult
    func moveMarker(at index: Int, to time: Double) -> Double? {
        guard index >= 0, index + 1 < regions.count else { return nil }

        let frameDuration = 1.0 / frameRate
        let lowerBound = regions[index].startTime + frameDuration
        let upperBound = regions[index + 1].endTime - frameDuration
        guard lowerBound <= upperBound else { return nil }

        let snapped = (time * frameRate).rounded() / frameRate
        let clamped = min(max(snapped, lowerBound), upperBound)

        regions[index].endTime = clamped
        regions[index + 1].startTime = clamped
        return clamped
    }

    func removeStartMarkerForCurrentRegion() {
        guard let region = region(containing: currentTime) else { return }
        removeStartMarker(for: region)
    }

    func region(containing time: Double) -> Region? {
        guard !regions.isEmpty else { return nil }

        let clampedTime = max(0, min(time, duration))
        if clampedTime >= duration - Self.timeTolerance {
            return regions.max { $0.endTime < $1.endTime }
        }

        return regions.first { $0.contains(time: clampedTime + Self.boundarySnap) }
    }

    // MARK: - Undo/Redo

    func undo() {
        guard let previousState = undoStack.popLast() else { return }
        redoStack.append(RegionState(regions: regions))
        regions = previousState.regions
    }

    func redo() {
        guard let nextState = redoStack.popLast() else { return }
        undoStack.append(RegionState(regions: regions))
        regions = nextState.regions
    }

    // MARK: - Playback

    func togglePlayPause() {
        // Always cancel any pending skim stop so it doesn't interfere with playback
        skimStopTask?.cancel()
        if isSkimming {
            isSkimming = false
        }

        if isPlaying {
            player?.pause()
            safePlaybackStartTime = nil
        } else {
            guard let player = player else { return }

            // If seekToStart set a pending target, always seek-then-play from there.
            // In preview mode, nudge one frame forward from the region boundary to
            // avoid AVPlayer edge cases where playback silently fails at exact
            // region start positions.
            if let seekTarget = pendingSeekTime {
                pendingSeekTime = nil
                let playFrom: Double
                if previewModeEnabled {
                    playFrom = seekTarget + (1.0 / frameRate)
                } else {
                    playFrom = seekTarget
                }
                safePlaybackStartTime = playFrom
                let cmTime = Self.playerTime(playFrom)
                player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    self?.player?.play()
                }
                return
            }

            let actualTime = CMTimeGetSeconds(player.currentTime())

            // Determine the valid playback end point
            let endTime: Double
            if previewModeEnabled {
                endTime = keptRegions.last?.endTime ?? duration
            } else {
                endTime = duration
            }

            // If we're at or past the end, seek to start first, then play
            if actualTime >= endTime - Self.timeTolerance {
                let startTime: Double
                if previewModeEnabled {
                    startTime = keptRegions.first?.startTime ?? 0
                } else {
                    startTime = 0
                }
                let cmTime = Self.playerTime(startTime)
                player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    self?.player?.play()
                }
                return
            }

            // In preview mode, check if we need to jump to a kept region first
            if previewModeEnabled {
                let inBinnedRegion = regions.contains { region in
                    region.isBinned && actualTime >= region.startTime - Self.timeTolerance && actualTime < region.endTime
                }

                if inBinnedRegion {
                    // Find the next kept region
                    if let nextKept = keptRegions.first(where: { $0.startTime >= actualTime - Self.timeTolerance }) {
                        let cmTime = Self.playerTime(nextKept.startTime)
                        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                            self?.player?.play()
                        }
                        return
                    } else if let firstKept = keptRegions.first {
                        let cmTime = Self.playerTime(firstKept.startTime)
                        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                            self?.player?.play()
                        }
                        return
                    }
                }
            }

            player.play()
        }
    }

    func seek(to time: Double, completion: ((Bool) -> Void)? = nil) {
        let targetTime = max(0, min(time, duration))
        currentTime = targetTime

        let cmTime = Self.playerTime(targetTime)
        if let completion = completion {
            player?.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: completion)
        } else {
            player?.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    /// Seek and briefly play audio for skimming feedback (FCP-style)
    func skimTo(time: Double) {
        // Never hijack real playback: hovering the timeline while playing
        // would otherwise seek the playhead and pause 150ms later.
        if isPlaying && !isSkimming { return }

        seek(to: time)

        // Play audio briefly during skimming for all media types
        guard skimmingEnabled else { return }

        // Cancel any pending stop task
        skimStopTask?.cancel()

        // Start playing if not already
        if !isSkimming {
            isSkimming = true
            player?.play()
        }

        // Schedule stop after brief playback
        skimStopTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000) // 150ms
            if !Task.isCancelled {
                player?.pause()
                isSkimming = false
            }
        }
    }

    /// Stop audio skimming
    func stopSkimming() {
        skimStopTask?.cancel()
        if isSkimming {
            player?.pause()
            isSkimming = false
        }
    }

    func stepFrame(forward: Bool) {
        player?.pause()
        let frameDuration = 1.0 / frameRate
        let newTime = forward ? currentTime + frameDuration : currentTime - frameDuration
        seek(to: newTime)
    }

    func stepFrames(_ count: Int) {
        player?.pause()
        let frameDuration = 1.0 / frameRate
        let newTime = currentTime + (Double(count) * frameDuration)
        seek(to: newTime)
    }

    func stepSeconds(_ seconds: Double) {
        player?.pause()
        seek(to: currentTime + seconds)
    }

    func seekToStart() {
        player?.pause()

        let targetTime: Double
        if previewModeEnabled {
            targetTime = keptRegions.first?.startTime ?? 0
        } else {
            targetTime = 0
        }

        // Store pending target so togglePlayPause always does a fresh seek-then-play.
        // We do the actual seek here for visual feedback, but togglePlayPause will
        // re-seek to guarantee the position before calling play().
        pendingSeekTime = targetTime
        currentTime = targetTime  // Update UI immediately

        let cmTime = Self.playerTime(targetTime)
        player?.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // Handle preview mode playback - skip binned regions
    private func handlePreviewModePlayback(currentTime: Double) {
        // Only handle during actual playback (not when paused)
        guard isPlaying else { return }

        // If we just started playback from a known-good position (e.g. Home+Space),
        // the time observer may report a stale position for a few ticks. Wait until
        // the reported time is near our target before applying binned-region logic.
        if let safeTime = safePlaybackStartTime {
            if abs(currentTime - safeTime) > 0.5 {
                // Time observer hasn't caught up yet — skip this tick
                return
            }
            // We've arrived at (or past) the safe position — resume normal logic
            safePlaybackStartTime = nil
        }

        // Check if we're in a binned region
        let inBinnedRegion = regions.contains { region in
            region.isBinned && currentTime >= region.startTime - Self.timeTolerance && currentTime < region.endTime
        }

        if inBinnedRegion {
            // Find the next kept region after current time
            if let nextKept = keptRegions.first(where: { $0.startTime >= currentTime }) {
                // Jump to the start of the next kept region
                seek(to: nextKept.startTime)
            } else {
                // No more kept regions, stop playback
                player?.pause()
            }
            return
        }

        // Check if we've reached the end of the last kept region
        if let lastKept = keptRegions.last {
            if currentTime >= lastKept.endTime - Self.timeTolerance {
                player?.pause()
            }
        }
    }

    // MARK: - Timeline Zoom

    /// Maximum timeline zoom (5000%).
    static let maxTimelineZoom: Double = 50.0

    func zoomIn() {
        timelineZoom = min(timelineZoom * 1.5, Self.maxTimelineZoom)
    }

    func zoomOut() {
        // 100% is the floor: the timeline never renders below window width
        timelineZoom = max(timelineZoom / 1.5, 1.0)
    }

    // MARK: - File Operations

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            // Video types
            .movie, .video, .mpeg4Movie, .quickTimeMovie, .avi,
            // Audio types
            .mp3, .mpeg4Audio, .aiff, .wav
        ]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            openVideo(url: url)
        }
    }

    func exportVideo() {
        guard !isExporting, let sourceURL = videoURL, canExport else { return }

        let keptRegions = regions.filter { !$0.isBinned }
        guard !keptRegions.isEmpty else { return }

        let sourceExt = sourceURL.pathExtension.lowercased()

        // Default to the same container the exporter will write
        let outputExt: String
        switch VideoExporter.outputFileType(outputExtension: "", sourceExtension: sourceExt, isAudioOnly: isAudioOnly) {
        case .mov: outputExt = "mov"
        case .m4v: outputExt = "m4v"
        case .wav: outputExt = "wav"
        case .aiff: outputExt = "aiff"
        case .m4a: outputExt = "m4a"
        default: outputExt = "mp4"
        }

        if exportAllRegions {
            exportRegionsSeparately(sourceURL: sourceURL, outputExtension: outputExt)
            return
        }

        // Show save panel to get write permission
        let savePanel = NSSavePanel()

        // Only offer containers the export path can actually produce: WAV and
        // AIFF can be kept as-is or encoded to M4A, but compressed sources
        // (MP3, AAC…) can only become M4A — AVFoundation has no MP3 writer
        // and no preset that decodes to WAV/AIFF.
        if isAudioOnly {
            switch sourceExt {
            case "wav", "wave":
                savePanel.allowedContentTypes = [.wav, .mpeg4Audio]
            case "aif", "aiff":
                savePanel.allowedContentTypes = [.aiff, .mpeg4Audio]
            default:
                savePanel.allowedContentTypes = [.mpeg4Audio]
            }
            savePanel.title = "Export Trimmed Audio"
            savePanel.message = "Choose where to save the exported audio"
        } else {
            savePanel.allowedContentTypes = [.quickTimeMovie, .mpeg4Movie, UTType(filenameExtension: "m4v") ?? .mpeg4Movie]
            savePanel.title = "Export Trimmed Video"
            savePanel.message = "Choose where to save the exported video"
        }

        savePanel.canCreateDirectories = true
        savePanel.isExtensionHidden = false
        savePanel.nameFieldLabel = "Export As:"

        // Generate default filename
        let originalFilename = sourceURL.deletingPathExtension().lastPathComponent
        savePanel.nameFieldStringValue = "\(originalFilename)_export.\(outputExt)"

        // Set default directory to source file's directory
        savePanel.directoryURL = sourceURL.deletingLastPathComponent()

        guard savePanel.runModal() == .OK, let outputURL = savePanel.url else {
            return
        }

        isExporting = true
        isCancellingExport = false
        exportProgress = 0

        let options = currentExportOptions

        exportTask = Task.detached { [weak self] in
            guard let self = self else { return }
            do {
                let resultURL = try await VideoExporter.export(
                    sourceURL: sourceURL,
                    regions: keptRegions,
                    outputURL: outputURL,
                    options: options,
                    progressHandler: { progress in
                        DispatchQueue.main.async {
                            self.exportProgress = progress
                        }
                    }
                )

                await MainActor.run {
                    self.isExporting = false
                    self.isCancellingExport = false
                    self.exportTask = nil
                    self.exportProgress = 1.0

                    // Show success alert
                    let alert = NSAlert()
                    alert.messageText = "Export Complete"
                    alert.informativeText = "\(self.isAudioOnly ? "Audio" : "Video") exported to:\n\(resultURL.path)"
                    alert.alertStyle = .informational
                    alert.addButton(withTitle: "OK")
                    alert.addButton(withTitle: "Show in Finder")

                    if alert.runModal() == .alertSecondButtonReturn {
                        NSWorkspace.shared.selectFile(resultURL.path, inFileViewerRootedAtPath: "")
                    }
                }
            } catch {
                let wasCancelled = error is CancellationError || Task.isCancelled
                await MainActor.run {
                    self.isExporting = false
                    self.isCancellingExport = false
                    self.exportTask = nil
                    self.exportProgress = 0

                    // Cancelling is the user's choice, not a failure
                    if wasCancelled { return }

                    let alert = NSAlert()
                    alert.messageText = "Export Failed"
                    alert.informativeText = error.localizedDescription
                    alert.alertStyle = .critical
                    alert.runModal()
                }
            }
        }
    }

}

extension AppState {
    /// Stops the export in progress. The partial file is deleted and no
    /// alert is shown; `isExporting` turns false once it has wound down.
    func cancelExport() {
        guard isExporting, let exportTask, !isCancellingExport else { return }
        isCancellingExport = true
        exportTask.cancel()
    }

    var currentExportOptions: ExportOptions {
        ExportOptions(
            removeAudio: exportRemoveAudio,
            transcodeOutput: exportTranscode,
            cropLeft: cropLeft,
            cropTop: cropTop,
            cropRight: cropRight,
            cropBottom: cropBottom,
            videoSize: videoNativeSize
        )
    }

    /// The kept regions with the names shown in the Regions list
    /// ("Region N" when unnamed, counting binned regions too).
    var keptRegionsWithNames: [(region: Region, name: String)] {
        regions.enumerated()
            .filter { !$0.element.isBinned }
            .map { (region: $0.element, name: $0.element.name ?? "Region \($0.offset + 1)") }
    }

    /// Export All Regions: asks for a folder, then exports each kept region
    /// to its own file, named "<original> - <region name>.<ext>".
    fileprivate func exportRegionsSeparately(sourceURL: URL, outputExtension: String) {
        let kept = keptRegionsWithNames
        guard !kept.isEmpty else { return }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Export All Regions"
        panel.message = kept.count == 1
            ? "Choose a folder for the exported region"
            : "Choose a folder for the \(kept.count) exported regions"
        panel.prompt = "Export"
        panel.directoryURL = sourceURL.deletingLastPathComponent()

        guard panel.runModal() == .OK, let folder = panel.url else { return }

        let filenames = VideoExporter.regionFilenames(
            baseName: sourceURL.deletingPathExtension().lastPathComponent,
            regionNames: kept.map(\.name),
            fileExtension: outputExtension
        )
        let jobs = zip(kept, filenames).map { item, filename in
            (region: item.region, url: folder.appendingPathComponent(filename))
        }

        // Like a save panel, confirm before writing over existing files
        let existing = jobs.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        if !existing.isEmpty {
            let alert = NSAlert()
            let folderName = "\u{201C}\(folder.lastPathComponent)\u{201D}"
            if existing.count == 1 {
                alert.messageText = "\u{201C}\(existing[0].url.lastPathComponent)\u{201D} already exists. Do you want to replace it?"
                alert.informativeText = "A file with the same name already exists in \(folderName). Replacing it will overwrite its current contents."
            } else {
                alert.messageText = "\(existing.count) of these files already exist. Do you want to replace them?"
                alert.informativeText = "Files with the same names already exist in \(folderName). Replacing them will overwrite their current contents."
            }
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Cancel")
            let replace = alert.addButton(withTitle: "Replace")
            replace.hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }

        isExporting = true
        isCancellingExport = false
        exportProgress = 0

        let options = currentExportOptions
        let mediaWord = isAudioOnly ? "audio" : "video"
        let total = max(jobs.reduce(0) { $0 + ($1.region.endTime - $1.region.startTime) }, .ulpOfOne)

        exportTask = Task.detached { [weak self] in
            guard let self = self else { return }
            var finished: [URL] = []
            var failure: Error?
            var completedLength = 0.0

            for job in jobs {
                if Task.isCancelled { break }
                let length = job.region.endTime - job.region.startTime
                let before = completedLength
                do {
                    let url = try await VideoExporter.export(
                        sourceURL: sourceURL,
                        regions: [job.region],
                        outputURL: job.url,
                        options: options,
                        progressHandler: { progress in
                            DispatchQueue.main.async {
                                self.exportProgress = min((before + progress * length) / total, 1)
                            }
                        }
                    )
                    finished.append(url)
                    completedLength += length
                } catch {
                    if !(error is CancellationError || Task.isCancelled) { failure = error }
                    break
                }
            }

            let exported = finished
            let error = failure
            let wasCancelled = Task.isCancelled
            await MainActor.run {
                self.isExporting = false
                self.isCancellingExport = false
                self.exportTask = nil
                self.exportProgress = error == nil && !wasCancelled ? 1.0 : 0

                // Cancelling is the user's choice, not a failure; regions
                // already exported are kept
                if wasCancelled && error == nil { return }

                let alert = NSAlert()
                if let error {
                    alert.messageText = "Export Failed"
                    var text = error.localizedDescription
                    if !exported.isEmpty {
                        text += "\n\n\(exported.count) of \(jobs.count) regions were exported before the error."
                    }
                    alert.informativeText = text
                    alert.alertStyle = .critical
                } else {
                    alert.messageText = "Export Complete"
                    alert.informativeText = exported.count == 1
                        ? "1 \(mediaWord) region exported to:\n\(folder.path)"
                        : "\(exported.count) \(mediaWord) regions exported to:\n\(folder.path)"
                    alert.alertStyle = .informational
                }
                alert.addButton(withTitle: "OK")
                if !exported.isEmpty {
                    alert.addButton(withTitle: "Show in Finder")
                }
                if alert.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting(exported)
                }
            }
        }
    }
}

struct RegionState {
    let regions: [Region]
}
