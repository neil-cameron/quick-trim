//
//  VTTImportView.swift
//  QuickTrim
//
//  File › Define Regions from VTT: paste timestamp lines from a VTT
//  transcript to keep just those stretches and bin the rest.
//

import SwiftUI
import AppKit

struct VTTImportSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var isConfirmingReplace = false
    @StateObject private var editor = PlainTextEditorController()

    private var parsed: VTTRegions.ParseResult { VTTRegions.parse(text) }
    private var plan: VTTRegions.Plan? { appState.vttPlan(for: parsed.ranges) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Title and explanation, as in a standard alert sheet
            Text("Define Regions from VTT")
                .font(.headline)
            Text("Paste the timestamp lines from a VTT transcript. Each line becomes a region to keep, named by any text after its times. Everything else is binned.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            PlainTextEditor(text: $text, controller: editor)
                .frame(minHeight: 180)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("00:01:15.200 --> 00:01:42.800 Opening remarks\n00:04:12.000 --> 00:05:03.500")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 9)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.top, 12)

            Text(statusText)
                .font(.caption)
                .foregroundStyle(isProblem ? Color.red : Color.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            // Mac dialog footer: help and auxiliary actions on the left,
            // Cancel then the default button on the right
            HStack(spacing: 12) {
                HelpLink {
                    HelpCenter.show("trimming", anchor: "vtt")
                }

                Button("Paste") {
                    editor.replaceAll(with: NSPasteboard.general.string(forType: .string) ?? "")
                }
                .help("Replace the text with what\u{2019}s on the clipboard")

                Spacer()

                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                // Return makes a new line in the text, so ⌘Return defines
                Button("Define Regions") {
                    if appState.regions.count > 1 {
                        isConfirmingReplace = true
                    } else {
                        define()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(plan == nil)
                .help("Keep the listed stretches and bin the rest (\u{2318}Return)")
            }
            .padding(.top, 20)
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 580, maxWidth: 900, minHeight: 360, idealHeight: 420, maxHeight: 900)
        .alert("Replace the Existing Regions?", isPresented: $isConfirmingReplace) {
            Button("Replace", role: .destructive) { define() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This file already has \(appState.regions.count) regions. They\u{2019}ll all be replaced, along with their names and which ones are binned. You can undo this with \u{2318}Z.")
        }
    }

    private func define() {
        guard let plan else { return }
        appState.defineRegions(plan)
        dismiss()
    }

    private var isProblem: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && plan == nil
    }

    private var statusText: String {
        let parsed = parsed
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "This file is \(Self.format(appState.duration)) long."
        }
        guard let plan else {
            if parsed.ranges.isEmpty {
                return "No timestamp lines found. Each line should look like 00:01:15.200 --> 00:01:42.800."
            }
            return "None of the timestamps fall within this file, which is \(Self.format(appState.duration)) long."
        }

        let kept = plan.keptCount
        let binned = plan.regions.count - kept
        var parts = ["\(kept) \(kept == 1 ? "region" : "regions") to keep, \(binned) binned"]
        if plan.ignoredRanges > 0 {
            parts.append("\(plan.ignoredRanges) outside the file, ignored")
        }
        if parsed.unrecognisedLines > 0 {
            let lines = parsed.unrecognisedLines
            parts.append("\(lines) \(lines == 1 ? "line" : "lines") not recognised, skipped")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    private static func format(_ time: Double) -> String {
        let total = Int(time.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - Plain Text Editor

/// Lets the sheet's Paste button edit the text view, so the paste can be
/// undone like typing.
final class PlainTextEditorController: ObservableObject {
    weak var textView: NSTextView?

    func replaceAll(with string: String) {
        guard let textView else { return }
        let all = NSRange(location: 0, length: (textView.string as NSString).length)
        if textView.shouldChangeText(in: all, replacementString: string) {
            textView.replaceCharacters(in: all, with: string)
            textView.didChangeText()
        }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
}

/// A scrolling, monospaced, plain-text editor. Smart quotes, dashes and
/// other substitutions are off, so "-->" stays as typed or pasted.
struct PlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    let controller: PlainTextEditorController

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .bezelBorder
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }

        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.string = text
        textView.delegate = context.coordinator
        controller.textView = textView

        DispatchQueue.main.async { [weak textView] in
            guard let textView else { return }
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            textView.string = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}
