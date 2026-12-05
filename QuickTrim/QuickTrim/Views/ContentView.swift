//
//  ContentView.swift
//  QuickTrim
//

import SwiftUI
import AVKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var appState: AppState

    private let regionsPaneWidth: CGFloat = 280

    /// Video files with audio get a taller timeline to fit the waveform
    /// strip beneath the frame thumbnails.
    private var timelineHeight: CGFloat {
        if !appState.isAudioOnly && appState.hasAudioTrack {
            return 156 + VideoWaveformLayout.stripHeight
        }
        return 156
    }

    var body: some View {
        ZStack {
            if appState.videoURL != nil {
                mainLayout
            } else {
                DropZoneView()
            }

            if appState.isExporting {
                ExportProgressOverlay(
                    progress: appState.exportProgress,
                    isCancelling: appState.isCancellingExport,
                    onCancel: appState.cancelExport
                )
            }

        }
        .background(KeyEventHandler())
        .sheet(isPresented: $appState.isShowingVTTSheet) {
            VTTImportSheet()
                .environmentObject(appState)
        }
    }

    var mainLayout: some View {
        VStack(spacing: 0) {
            // Top section: Video + Regions
            HStack(spacing: 0) {
                // Video player pane
                VideoPlayerView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                // Regions pane
                RegionsPaneView()
                    .frame(width: regionsPaneWidth)
            }

            Divider()

            // Timeline at bottom
            TimelineView()
                .frame(height: timelineHeight)
        }
    }
}

struct DropZoneView: View {
    @EnvironmentObject var appState: AppState
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "play.rectangle.on.rectangle")
                .font(.system(size: 60))
                .foregroundColor(.secondary)

            Text("Drop a video or audio file here")
                .font(.title2)
                .foregroundColor(.secondary)

            Text("or")
                .foregroundColor(.secondary)

            Button("Open Media...") {
                appState.showOpenPanel()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    style: StrokeStyle(lineWidth: 2, dash: [10])
                )
                .foregroundColor(isTargeted ? .accentColor : .secondary.opacity(0.5))
                .padding(40)
        )
        // Accept any file URL (Finder's drag providers don't reliably
        // advertise the media type); openVideo rejects non-media files
        // with an alert.
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            guard let provider = providers.first else { return false }

            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url = url {
                    DispatchQueue.main.async {
                        appState.openVideo(url: url)
                    }
                }
            }
            return true
        }
    }
}

struct ExportProgressOverlay: View {
    let progress: Double
    var isCancelling: Bool = false
    var onCancel: () -> Void = {}

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Text(isCancelling ? "Cancelling\u{2026}" : "Exporting\u{2026}")
                    .font(.headline)

                ProgressView(value: min(max(progress, 0), 1))
                    .frame(width: 200)

                Text("\(Int(min(max(progress, 0), 1) * 100))%")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()

                // Esc also cancels
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isCancelling)
            }
            .padding(30)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(.ultraThickMaterial)
            )
        }
    }
}

struct KeyEventHandler: NSViewRepresentable {
    @EnvironmentObject var appState: AppState

    func makeNSView(context: Context) -> KeyEventView {
        let view = KeyEventView()
        view.appState = appState
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    func updateNSView(_ nsView: KeyEventView, context: Context) {
        nsView.appState = appState
        // Re-establish first responder if we lost it, but not when a text field is being edited
        if nsView.window?.firstResponder !== nsView {
            if nsView.window?.firstResponder is NSTextView {
                return
            }
            DispatchQueue.main.async {
                nsView.window?.makeFirstResponder(nsView)
            }
        }
    }
}

class KeyEventView: NSView {
    weak var appState: AppState?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        // Re-establish first responder when clicking anywhere in the window
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard let appState = appState else {
            super.keyDown(with: event)
            return
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        switch event.keyCode {
        case 49: // Space bar
            if modifiers.isEmpty {
                appState.togglePlayPause()
            } else {
                super.keyDown(with: event)
            }
        case 123: // Left arrow
            if modifiers.contains([.command, .shift]) {
                // Cmd+Shift+Left: 1 second back
                appState.stepSeconds(-1)
            } else if modifiers.contains(.shift) && !modifiers.contains(.command) {
                // Shift+Left: 10 frames back
                appState.stepFrames(-10)
            } else if modifiers.isEmpty {
                // Left: 1 frame back
                appState.stepFrame(forward: false)
            } else {
                super.keyDown(with: event)
            }
        case 124: // Right arrow
            if modifiers.contains([.command, .shift]) {
                // Cmd+Shift+Right: 1 second forward
                appState.stepSeconds(1)
            } else if modifiers.contains(.shift) && !modifiers.contains(.command) {
                // Shift+Right: 10 frames forward
                appState.stepFrames(10)
            } else if modifiers.isEmpty {
                // Right: 1 frame forward
                appState.stepFrame(forward: true)
            } else {
                super.keyDown(with: event)
            }
        case 46: // M key
            if modifiers.isEmpty {
                appState.markTrim()
            } else {
                super.keyDown(with: event)
            }
        case 11: // B key
            if modifiers.isEmpty {
                appState.toggleBinForCurrentRegion()
            } else if modifiers == .option {
                appState.removeStartMarkerForCurrentRegion()
            } else {
                super.keyDown(with: event)
            }
        case 115: // Home key
            if modifiers.isEmpty {
                appState.seekToStart()
            } else {
                super.keyDown(with: event)
            }
        default:
            super.keyDown(with: event)
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(AppState())
}
