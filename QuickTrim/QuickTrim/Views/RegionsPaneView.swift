//
//  RegionsPaneView.swift
//  QuickTrim
//

import SwiftUI
import AVFoundation
import AppKit

struct RegionsPaneView: View {
    @EnvironmentObject var appState: AppState
    @State private var isOptionPressed = false
    @State private var showExportSettings = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Regions")
                    .font(.headline)

                Spacer()

                Text("\(appState.regions.count)")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color.secondary.opacity(0.2))
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Region list
            if appState.regions.isEmpty {
                VStack {
                    Spacer()
                    Text("No regions")
                        .foregroundColor(.secondary)
                    Text("Press M to mark a trim point")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(appState.regions.enumerated()), id: \.element.id) { index, region in
                            RegionRowView(
                                region: region,
                                index: index,
                                isRemoveModeEnabled: isOptionPressed
                            )
                        }
                    }
                    .padding(8)
                }
            }

            Divider()

            // Export button
            VStack(spacing: 8) {
                // Summary
                HStack {
                    let keptCount = appState.regions.filter { !$0.isBinned }.count
                    let binnedCount = appState.regions.filter { $0.isBinned }.count

                    Text("\(keptCount) kept")
                        .foregroundColor(.green)

                    Text("•")
                        .foregroundColor(.secondary)

                    Text("\(binnedCount) binned")
                        .foregroundColor(.red)

                    Spacer()
                }
                .font(.caption)

                HStack(spacing: 8) {
                    Button(action: { appState.exportVideo() }) {
                        HStack {
                            Image(systemName: "square.and.arrow.up")
                            Text(appState.exportAllRegions ? "Export All" : "Export")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!appState.canExport)

                    Button(action: { showExportSettings.toggle() }) {
                        Image(systemName: "gearshape")
                    }
                    .controlSize(.large)
                    .popover(isPresented: $showExportSettings) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Export Options")
                                .font(.headline)

                            Toggle("No sound", isOn: $appState.exportRemoveAudio)
                                .disabled(appState.isAudioOnly)

                            Toggle("Transcode output", isOn: $appState.exportTranscode)
                                .disabled(appState.isAudioOnly)

                            Toggle("Export all regions", isOn: $appState.exportAllRegions)
                                .help("Export each kept region as its own file into a folder you choose")
                        }
                        .padding()
                        .frame(width: 200)
                    }
                }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .background(ModifierKeyMonitor(isOptionPressed: $isOptionPressed))
    }
}

struct RegionRowView: View {
    @EnvironmentObject var appState: AppState
    let region: Region
    let index: Int
    let isRemoveModeEnabled: Bool

    @State private var thumbnail: NSImage?
    @State private var isEditingName = false

    private var isCurrentRegion: Bool {
        appState.currentRegionID == region.id
    }

    var body: some View {
        HStack(spacing: 10) {
            // Thumbnail or waveform preview
            ZStack {
                if appState.isAudioOnly {
                    // Show mini waveform for audio files
                    RegionWaveformPreview(region: region)
                        .frame(width: 60, height: 40)
                        .cornerRadius(4)
                } else if let thumbnail = thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 60, height: 40)
                        .clipped()
                        .cornerRadius(4)
                } else {
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .frame(width: 60, height: 40)
                        .cornerRadius(4)
                        .overlay(
                            ProgressView()
                                .scaleEffect(0.5)
                        )
                }

                if region.isBinned {
                    Rectangle()
                        .fill(Color.red.opacity(0.5))
                        .frame(width: 60, height: 40)
                        .cornerRadius(4)

                    Image(systemName: "xmark")
                        .foregroundColor(.white)
                        .font(.title3)
                }
            }
            // Reload when the region's span changes (e.g. a dragged marker).
            // task(id:) cancels the previous run, so the short sleep debounces
            // a drag into one thumbnail load once it settles.
            .task(id: region.middleTime) {
                guard !appState.isAudioOnly else { return }
                if thumbnail != nil {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if Task.isCancelled { return }
                }
                loadThumbnail()
            }

            // Region info
            VStack(alignment: .leading, spacing: 4) {
                nameView

                Text(formatTimeRange())
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)

                Text(formatDuration())
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .strikethrough(region.isBinned, color: .red)
            // Takes the room up to the trash button, so a long name is cut
            // off with "…" there instead of wrapping
            .frame(maxWidth: .infinity, alignment: .leading)

            // Bin toggle button, or start-marker removal while Option is held.
            Button(action: {
                if isRemoveModeEnabled || NSEvent.modifierFlags.contains(.option) {
                    appState.removeStartMarker(for: region)
                } else {
                    appState.toggleBin(for: region)
                }
            }) {
                Image(systemName: actionIconName)
                    .foregroundColor(actionIconColor)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .disabled(isRemoveModeEnabled && !canRemoveStartMarker)
            .help(actionHelpText)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(rowBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(rowBorderColor, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            // Seek to start of region when clicked
            appState.seek(to: region.startTime)
        }
        // A click on a region works even when the window wasn't active,
        // instead of only bringing the window forward
        .activatesOnFirstClick()
    }

    private var defaultName: String {
        "Region \(index + 1)"
    }

    /// The region's name; click it to rename it in place.
    @ViewBuilder
    private var nameView: some View {
        if isEditingName {
            RegionNameField(text: region.name ?? defaultName) { text in
                isEditingName = false
                guard let text else { return }  // Esc
                // Confirming the untouched default doesn't pin it as a name
                if region.name == nil, Region.cleanedName(text) == defaultName { return }
                appState.renameRegion(region, to: text)
            }
            .frame(maxWidth: .infinity)
        } else {
            Text(region.name ?? defaultName)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(region.isBinned ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
                // Only the name itself starts a rename; the rest of the row
                // still jumps to the region
                .contentShape(Rectangle())
                .onTapGesture { isEditingName = true }
                .help(region.name ?? "Click to rename")
        }
    }

    private var canRemoveStartMarker: Bool {
        appState.canRemoveStartMarker(for: region)
    }

    private var actionIconName: String {
        if isRemoveModeEnabled {
            return canRemoveStartMarker ? "minus.circle.fill" : "minus.circle"
        }

        return region.isBinned ? "trash.fill" : "trash"
    }

    private var actionIconColor: Color {
        if isRemoveModeEnabled {
            return canRemoveStartMarker ? .orange : .secondary.opacity(0.45)
        }

        return region.isBinned ? .red : .secondary
    }

    private var actionHelpText: String {
        if isRemoveModeEnabled {
            return canRemoveStartMarker
                ? "Remove start marker and merge with previous region"
                : "First region has no start marker to remove"
        }

        return region.isBinned ? "Restore region" : "Bin region"
    }

    private var rowBackgroundColor: Color {
        if isCurrentRegion {
            return Color.accentColor.opacity(region.isBinned ? 0.18 : 0.14)
        }

        return region.isBinned ? Color.red.opacity(0.1) : Color(nsColor: .controlBackgroundColor)
    }

    private var rowBorderColor: Color {
        if isCurrentRegion {
            return Color.accentColor
        }

        return region.isBinned ? Color.red.opacity(0.3) : Color.clear
    }

    private func formatTimeRange() -> String {
        "\(formatTime(region.startTime)) → \(formatTime(region.endTime))"
    }

    private func formatTime(_ time: Double) -> String {
        let hours = Int(time) / 3600
        let minutes = (Int(time) % 3600) / 60
        let seconds = Int(time) % 60
        let frames = Int((time - floor(time)) * appState.frameRate)

        if hours > 0 {
            return String(format: "%d:%02d:%02d:%02d", hours, minutes, seconds, frames)
        }
        return String(format: "%02d:%02d:%02d", minutes, seconds, frames)
    }

    private func formatDuration() -> String {
        let duration = region.duration
        if duration >= 3600 {
            let hours = Int(duration) / 3600
            let minutes = (Int(duration) % 3600) / 60
            return "\(hours)h \(minutes)m"
        } else if duration >= 60 {
            let minutes = Int(duration) / 60
            let seconds = Int(duration) % 60
            return "\(minutes)m \(seconds)s"
        } else {
            return String(format: "%.1fs", duration)
        }
    }

    /// LazyVStack recycles rows on scroll, so cache generated thumbnails —
    /// keyed by file + snapshot time — instead of re-running the image
    /// generator on every reappearance.
    private static let thumbnailCache = NSCache<NSString, NSImage>()

    private func loadThumbnail() {
        guard let url = appState.videoURL else { return }

        let cacheKey = "\(url.path)#\(Int(region.middleTime * 10))" as NSString
        if let cached = Self.thumbnailCache.object(forKey: cacheKey) {
            thumbnail = cached
            return
        }

        let asset = AVAsset(url: url)
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.maximumSize = CGSize(width: 120, height: 80)

        let time = CMTime(seconds: region.middleTime, preferredTimescale: 600)

        Task {
            do {
                let (cgImage, _) = try await imageGenerator.image(at: time)
                let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: 60, height: 40))

                await MainActor.run {
                    Self.thumbnailCache.setObject(nsImage, forKey: cacheKey)
                    self.thumbnail = nsImage
                }
            } catch {
                print("Failed to generate thumbnail: \(error)")
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func activatesOnFirstClick() -> some View {
        if #available(macOS 15.0, *) {
            allowsWindowActivationEvents(true)
        } else {
            self
        }
    }
}

// MARK: - Region Name Field

/// A one-line text field for renaming a region in place. It takes focus with
/// all its text selected, so typing replaces the name. Enter or clicking
/// anywhere else saves; Esc cancels. A long name scrolls inside the field.
/// `onEnd` gets the typed text, or nil if cancelled, exactly once.
struct RegionNameField: NSViewRepresentable {
    let text: String
    let onEnd: (String?) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.delegate = context.coordinator
        field.font = NSFont.systemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize,
            weight: .medium
        )
        // Finder-style rename field: plain background and a focus ring
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.focusRingType = .exterior
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byClipping
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        context.coordinator.onEnd = onEnd
        context.coordinator.beginEditing(field)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.onEnd = onEnd
    }

    static func dismantleNSView(_ nsView: NSTextField, coordinator: Coordinator) {
        // Removed while still editing (e.g. scrolled away or the window
        // closed): keep what was typed. Deferred, as this runs mid-update.
        coordinator.finish(with: nsView.stringValue, deferred: true)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onEnd: ((String?) -> Void)?
        private var isFinished = false
        private var mouseMonitor: Any?

        deinit {
            removeMonitor()
        }

        func beginEditing(_ field: NSTextField) {
            // Wait until the field is in the window
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, !self.isFinished, let window = field.window else { return }
                window.makeFirstResponder(field)
                field.currentEditor()?.selectAll(nil)
                self.watchForClicksOutside(field)
            }
        }

        /// Clicking elsewhere in the window doesn't always take focus from a
        /// text field in SwiftUI, so watch for it and save.
        private func watchForClicksOutside(_ field: NSTextField) {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self, weak field] event in
                guard let self, let field else { return event }
                let point = field.convert(event.locationInWindow, from: nil)
                if event.window !== field.window || !field.bounds.contains(point) {
                    self.finish(with: field.stringValue)
                    field.window?.makeFirstResponder(nil)
                }
                return event  // the click still does whatever it was for
            }
        }

        private func removeMonitor() {
            if let mouseMonitor {
                NSEvent.removeMonitor(mouseMonitor)
                self.mouseMonitor = nil
            }
        }

        func finish(with text: String?, deferred: Bool = false) {
            guard !isFinished else { return }
            isFinished = true
            removeMonitor()
            guard let onEnd else { return }
            if deferred {
                DispatchQueue.main.async { onEnd(text) }
            } else {
                onEnd(text)
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            finish(with: field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                finish(with: field.stringValue)
                field.window?.makeFirstResponder(nil)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                finish(with: nil)
                field.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}

struct ModifierKeyMonitor: NSViewRepresentable {
    @Binding var isOptionPressed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isOptionPressed: $isOptionPressed)
    }

    func makeNSView(context: Context) -> ModifierKeyMonitorView {
        let view = ModifierKeyMonitorView()
        view.onOptionChanged = context.coordinator.setOptionPressed
        return view
    }

    func updateNSView(_ nsView: ModifierKeyMonitorView, context: Context) {
        context.coordinator.isOptionPressed = $isOptionPressed
        nsView.onOptionChanged = context.coordinator.setOptionPressed
        nsView.updateFromCurrentModifiers()
    }

    static func dismantleNSView(_ nsView: ModifierKeyMonitorView, coordinator: Coordinator) {
        nsView.stopMonitoring()
    }

    final class Coordinator {
        var isOptionPressed: Binding<Bool>

        init(isOptionPressed: Binding<Bool>) {
            self.isOptionPressed = isOptionPressed
        }

        func setOptionPressed(_ pressed: Bool) {
            guard isOptionPressed.wrappedValue != pressed else { return }
            isOptionPressed.wrappedValue = pressed
        }
    }
}

final class ModifierKeyMonitorView: NSView {
    var onOptionChanged: ((Bool) -> Void)?

    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        if window == nil {
            stopMonitoring()
            onOptionChanged?(false)
        } else {
            startMonitoring()
            updateFromCurrentModifiers()
        }
    }

    deinit {
        stopMonitoring()
    }

    func updateFromCurrentModifiers() {
        publishOptionState(from: NSEvent.modifierFlags)
    }

    func stopMonitoring() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func startMonitoring() {
        guard monitor == nil else { return }

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .leftMouseDown, .leftMouseUp]) { [weak self] event in
            self?.publishOptionState(from: event.modifierFlags)
            return event
        }
    }

    private func publishOptionState(from modifierFlags: NSEvent.ModifierFlags) {
        let pressed = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .contains(.option)

        DispatchQueue.main.async { [weak self] in
            self?.onOptionChanged?(pressed)
        }
    }
}

// MARK: - Region Waveform Preview (for audio files)

/// Mini snapshot of the region's actual audio, rendered from the shared
/// peak cache (already decoded for the timeline, so this is just a redraw).
struct RegionWaveformPreview: View {
    @EnvironmentObject var appState: AppState
    let region: Region

    @State private var waveformData: WaveformData?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.3)

                if let data = waveformData {
                    WaveformCanvasView(
                        data: data,
                        segments: [
                            WaveformSegment(
                                timeStart: region.startTime,
                                timeEnd: region.endTime,
                                xStart: 0,
                                xEnd: geometry.size.width,
                                isBinned: region.isBinned
                            )
                        ]
                    )
                }
            }
        }
        .task(id: appState.videoURL) {
            guard let url = appState.videoURL else { return }
            waveformData = try? await WaveformCache.shared.waveform(for: url)
        }
    }
}

#Preview {
    RegionsPaneView()
        .environmentObject(AppState())
        .frame(width: 280, height: 400)
}
