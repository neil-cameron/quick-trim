//
//  HelpContent.swift
//  QuickTrim
//
//  The text of QuickTrim's help, and help search. Shown natively by
//  HelpCenter.swift. Inline text is Markdown: **bold**, `⌘O` for keys, and
//  [links](help:export#formats) to other topics (and their headings).
//
//  Keep the shortcuts and formats here in sync with README.md and the menus.
//

import Foundation

struct HelpTopic: Hashable, Sendable, Identifiable {
    /// Stable identifier, used by links and the Help menu.
    let id: String
    /// Name in the sidebar.
    let title: String
    let symbol: String
    /// Page heading.
    let heading: String
    /// One-line summary under the heading (and on the Welcome page).
    let summary: String
    let blocks: [HelpBlock]
}

enum HelpBlock: Hashable, Sendable {
    /// A section heading; `anchor` lets links jump to it.
    case heading(String, anchor: String? = nil)
    /// A smaller heading, e.g. a troubleshooting question.
    case question(String)
    case paragraph(String)
    case bullets([String])
    case steps([String])
    /// Two columns; the first row is a header if `header` is true.
    case table([[String]], header: Bool = false)
    case note(String)
    case warning(String)
    /// Links to every other topic (the Welcome page).
    case topicList
}

enum HelpContent {

    /// In the order the sidebar lists them.
    static let topics: [HelpTopic] = [welcome, gettingStarted, trimming, markers, timeline, crop, export, shortcuts, troubleshooting]

    static func topic(_ id: String) -> HelpTopic? {
        topics.first { $0.id == id }
    }

    // MARK: Pages

    static let welcome = HelpTopic(
        id: "index", title: "Welcome", symbol: "house",
        heading: "QuickTrim Help",
        summary: "Cut the parts you don\u{2019}t want from video and audio, and export the rest without re-encoding.",
        blocks: [.topicList]
    )

    static let gettingStarted = HelpTopic(
        id: "getting-started", title: "Getting Started", symbol: "play.circle",
        heading: "Get Started with QuickTrim",
        summary: "Open a file and make your first trim.",
        blocks: [
            .paragraph("QuickTrim splits a file into regions. You bin the regions you don\u{2019}t want, then export the rest as a new file. Your original is never changed."),
            .heading("Open a file"),
            .bullets([
                "Drag a video or audio file onto the QuickTrim window.",
                "Or choose File > Open (`⌘O`).",
                "Or Control-click a file in the Finder and choose Open With > QuickTrim.",
            ]),
            .paragraph("If the current window is empty, the file opens in it. Otherwise it opens in a new window, so you can work on several files at once. Choose File > New Window (`⌘N`) for another empty window."),
            .heading("Make your first trim"),
            .steps([
                "Play with `Space`, or click anywhere on the timeline to move the playhead.",
                "At the start of a section you want to remove, press `M` to mark a cut. Do the same at its end.",
                "Move the playhead into that section and press `B` to bin it. It turns red.",
                "Click Export, choose a name and location, and click Save.",
            ]),
            .note("Turn on [Preview](help:trimming#preview) before exporting to watch or hear exactly what the exported file will contain."),
            .heading("Pick up where you left off"),
            .paragraph("QuickTrim saves your work as you go. Close the window or quit whenever you like: open the file again and your markers, binned regions, crop, playhead and zoom are just as you left them. See [Your work is saved automatically](help:trimming#saved)."),
            .heading("Supported files"),
            .paragraph("QuickTrim opens files that macOS can play: video such as MOV, MP4 and M4V, and audio such as MP3, M4A, AIFF and WAV. Some formats, such as many AVI files, can\u{2019}t be played by macOS and won\u{2019}t open."),
        ]
    )

    static let trimming = HelpTopic(
        id: "trimming", title: "Trimming with Regions", symbol: "scissors",
        heading: "Trim with Regions",
        summary: "Split, bin and preview what you keep.",
        blocks: [
            .paragraph("Each cut you mark splits the file into regions. Every region is either **kept** or **binned**. Only kept regions are exported, in order."),
            .heading("Mark a cut"),
            .paragraph("Move the playhead to the frame where you want to cut, then press `M` or click Mark Trim. A yellow marker appears on the timeline and the region is split in two."),
            .heading("Bin or keep a region"),
            .bullets([
                "Press `B` to toggle the region under the playhead between kept and binned.",
                "Or click the trash button next to a region in the Regions list.",
            ]),
            .paragraph("Binned regions show in red on the timeline and are struck through in the Regions list. Click a region in the list to jump to its start."),
            .heading("Name a region", anchor: "name"),
            .paragraph("Click a region\u{2019}s name in the Regions list to rename it. The whole name is selected, so just type to replace it. Press `Return` or click anywhere else to save, or press `Esc` to leave it as it was."),
            .bullets([
                "A long name is cut short with \u{2026} in the list; hover over it to see it all, or click it and scroll through it.",
                "Clear the name to go back to a numbered name like \u{201C}Region 2\u{201D}.",
                "Marking a cut inside a named region gives both halves its name. Removing a marker keeps the earlier region\u{2019}s name.",
                "Names are saved with the file, and renaming can be undone with `\u{2318}Z`.",
            ]),
                        .heading("Define regions from a VTT transcript", anchor: "vtt"),
            .paragraph("If a transcript tells you which parts to keep, choose File > Define Regions from VTT\u{2026}, paste its timestamp lines and click Define Regions (or press `\u{2318}Return`). Each line becomes a kept region and everything between them is binned. Text after the times becomes the region\u{2019}s name; lines without any keep the numbered name."),
            .bullets([
                "Lines look like `00:01:15.200 --> 00:01:42.800 Opening remarks`. Hours can be left out, and other lines (such as `WEBVTT` or caption text) are skipped.",
                "Times beyond the end of the file are ignored, and a region running past the end stops there.",
                "If the file already has more than one region, QuickTrim asks before replacing them. `\u{2318}Z` brings them back.",
            ]),
                        .heading("Preview what you\u{2019}ll export", anchor: "preview"),
            .paragraph("Click Preview or press `⌥⌘P`. The timeline collapses to show only kept regions, and playback skips everything you\u{2019}ve binned. The scissors timecode above the timeline always shows the trimmed length."),
            .heading("Undo and redo"),
            .paragraph("Choose Edit > Undo (`⌘Z`) or Redo (`⇧⌘Z`). Marking, binning, moving and removing markers can all be undone. Your undo history is kept after you export, so you can adjust and export again."),
            .heading("Your work is saved automatically", anchor: "saved"),
            .paragraph("QuickTrim remembers every file you open: its markers, which regions are binned, their names, the crop, the playhead position and the zoom. There\u{2019}s nothing to save, so closing a window or quitting never loses work. Open the file again, even after moving or renaming it, and it\u{2019}s just as you left it."),
            .note("To start a file over, choose Edit > Undo (`⌘Z`) straight after opening it. That returns it to a single kept region."),
            .paragraph("If the file itself has changed length since then (for example, you replaced it with a different edit), the saved markers no longer fit, so it opens fresh."),
        ]
    )

    static let markers = HelpTopic(
        id: "markers", title: "Moving and Removing Markers", symbol: "arrow.left.and.right",
        heading: "Move and Remove Markers",
        summary: "Drag a cut point, or delete it.",
        blocks: [
            .paragraph("Markers are the yellow lines on the timeline. Each one is a cut between two regions."),
            .heading("Move a marker", anchor: "drag"),
            .paragraph("Point at a marker until it turns orange and the pointer changes, then drag it. The picture follows so you can see the exact frame you\u{2019}re cutting at. Markers snap to whole frames and can\u{2019}t pass their neighbours. The whole drag is one undo step."),
            .heading("Remove a marker", anchor: "remove"),
            .bullets([
                "**On the timeline:** hold `⌥` and move the pointer near a marker. It turns red and shows a delete button. Click it.",
                "**In the Regions list:** hold `⌥` so the trash buttons become remove buttons, then click one to remove that region\u{2019}s starting marker.",
                "**From the keyboard:** press `⌥B` to remove the starting marker of the region under the playhead.",
            ]),
            .paragraph("Removing a marker merges the region after it into the region before it, and the merged region keeps the earlier region\u{2019}s kept or binned state."),
            .note("While `⌥` is held, skimming pauses so the playhead stays put while you aim."),
        ]
    )

    static let timeline = HelpTopic(
        id: "timeline", title: "Using the Timeline", symbol: "waveform",
        heading: "Use the Timeline",
        summary: "Zoom, skim, follow the playhead, read the waveform.",
        blocks: [
            .heading("Zoom", anchor: "zoom"),
            .paragraph("Zoom from 100% to 5000% with `⌘+` and `⌘−`, the magnifying-glass buttons, or the slider. Double-click the percentage to return to 100%. When you zoom, the view stays centred on the playhead. At high zoom the time ruler shows tenths of a second."),
            .paragraph("Video frames along the timeline load nearest the playhead first. While new frames load after zooming, the nearest frame already loaded stands in."),
            .heading("Skimming", anchor: "skimming"),
            .paragraph("With Skimming on (`⌥⌘S`), moving the pointer across the timeline scrubs the picture and plays short snippets of sound, so you can find a spot without pressing Play. Skimming doesn\u{2019}t interrupt normal playback."),
            .heading("Follow the playhead", anchor: "follow"),
            .paragraph("Turn on the location-arrow button (`⌃⌥⌘S`) to scroll the timeline automatically and keep the playhead in view while it plays."),
            .heading("The waveform", anchor: "waveform"),
            .paragraph("For audio files, and for video files that have sound, QuickTrim draws the audio as a continuous waveform. The pale outer shape shows peaks, and the brighter core shows average loudness, so silence and quiet speech are easy to tell apart. Video files show the waveform underneath the frame thumbnails. Each file\u{2019}s waveform is scaled so its loudest moment fills the available height."),
            .heading("Playback controls"),
            .paragraph("Below the picture: Play/Pause, the current time and duration, frame-step buttons, Crop (video only) and playback Speed from 0.25\u{00D7} to 2\u{00D7}."),
        ]
    )

    static let crop = HelpTopic(
        id: "crop", title: "Cropping Video", symbol: "crop",
        heading: "Crop Video",
        summary: "Remove edges from the picture.",
        blocks: [
            .paragraph("Cropping removes pixels from the edges of the picture. It applies to the whole exported video."),
            .heading("Crop the picture"),
            .steps([
                "Click the Crop button below the picture, or press `⌥⌘C`.",
                "Drag the corner or edge handles, or use the Left, Top, Right and Bottom sliders and fields.",
                "Click Done. The picture shows the cropped result.",
            ]),
            .paragraph("In a crop field, press `↑` or `↓` to change the value by 1, or hold `⇧` to change it by 10. Press `Return` to apply or `Esc` to cancel. Click Reset to remove the crop. The output size is shown beside the controls."),
            .note("A cropped export has to be re-encoded, so it takes longer than a normal export. Width and height are rounded down to even numbers, which video encoders require."),
        ]
    )

    static let export = HelpTopic(
        id: "export", title: "Exporting", symbol: "square.and.arrow.up",
        heading: "Export",
        summary: "Formats, options and what \u{201C}lossless\u{201D} means.",
        blocks: [
            .paragraph("Click Export or press `⇧⌘E`. QuickTrim joins the kept regions in order and saves them as a new file. Your original file isn\u{2019}t changed."),
            .heading("Lossless by default", anchor: "lossless"),
            .paragraph("Normally QuickTrim copies the original audio and video data without re-encoding it. That\u{2019}s fast and keeps the original quality. It re-encodes only when it has to: when you crop, when you turn on Transcode output, or when the original format can\u{2019}t be copied into the file type you chose."),
            .heading("Cancel an export", anchor: "cancel"),
            .paragraph("Click Cancel under the progress bar, or press `Esc`. The unfinished file is deleted. Closing the window or quitting during an export asks first, because it stops the export."),
            .heading("Export options", anchor: "options"),
            .paragraph("Click the gear button beside Export:"),
            .table([
                ["**No sound**", "Exports the video without its audio. Video files only."],
                ["**Transcode output**", "Re-encodes instead of copying. Slower, but useful if another app has trouble with a losslessly exported file."],
                ["**Export all regions**", "Exports each kept region as its own file instead of joining them. Off for each file you open."],
            ]),
            .heading("Export each region separately", anchor: "all-regions"),
            .paragraph("Turn on Export all regions, click Export All, and choose a folder. Each kept region is saved there as its own file, named after the original file and the region, like `Interview - Opening remarks.mp4`. Unnamed regions use their number, like `Interview - Region 3.mp4`."),
            .bullets([
                "Binned regions aren\u{2019}t exported.",
                "Region names longer than 60 characters are shortened in the file name.",
                "If any of the files already exist, QuickTrim asks before replacing them.",
                "If you cancel, the regions already exported are kept.",
            ]),
            .heading("File formats", anchor: "formats"),
            .table([
                ["Original", "You can export as"],
                ["Video (MOV, MP4, M4V\u{2026})", "MOV, MP4 or M4V. The extension you type chooses the format; the suggested name matches your original."],
                ["WAV", "WAV, or M4A (AAC)"],
                ["AIFF", "AIFF, or M4A (AAC)"],
                ["MP3, M4A and other compressed audio", "M4A. macOS can\u{2019}t create MP3 files."],
            ], header: true),
            .paragraph("Audio from every track is kept. Recordings with separate microphone and system-audio tracks export with both."),
            .warning("You can\u{2019}t export over the file you\u{2019}re trimming. Choose a different name or location."),
        ]
    )

    static let shortcuts = HelpTopic(
        id: "shortcuts", title: "Keyboard Shortcuts", symbol: "keyboard",
        heading: "Keyboard Shortcuts",
        summary: "Every shortcut on one page.",
        blocks: [
            .paragraph("Shortcuts work when a QuickTrim window is active. While you\u{2019}re typing in a text field, such as a crop value or the Help search, keys type normally instead."),
            .heading("Playback"),
            .table([
                ["Play or pause", "`Space`"],
                ["Go to start", "`Home`"],
                ["Back or forward 1 frame", "`←` or `→`"],
                ["Back or forward 10 frames", "`⇧←` or `⇧→`"],
                ["Back or forward 1 second", "`⇧⌘←` or `⇧⌘→`"],
            ]),
            .heading("Trimming"),
            .table([
                ["Mark a cut", "`M`"],
                ["Bin or keep the region under the playhead", "`B`"],
                ["Remove the current region\u{2019}s starting marker", "`⌥B`"],
                ["Remove a marker on the timeline", "Hold `⌥`, point at it, click \u{2715}"],
                ["Move a marker", "Drag it"],
                ["Undo / Redo", "`⌘Z` or `⇧⌘Z`"],
            ]),
            .heading("Timeline"),
            .table([
                ["Zoom in / out", "`⌘+` or `⌘−`"],
                ["Preview kept regions", "`⌥⌘P`"],
                ["Skimming on or off", "`⌥⌘S`"],
                ["Follow the playhead", "`⌃⌥⌘S`"],
                ["Crop", "`⌥⌘C`"],
            ]),
            .heading("Files and windows"),
            .table([
                ["Open", "`⌘O`"],
                ["New window", "`⌘N`"],
                ["Export", "`⇧⌘E`"],
                ["Cancel an export", "`Esc`"],
                ["Close window", "`⌘W`"],
                ["QuickTrim Help", "`⌘?`"],
            ]),
        ]
    )

    static let troubleshooting = HelpTopic(
        id: "troubleshooting", title: "Troubleshooting", symbol: "wrench.and.screwdriver",
        heading: "Troubleshooting",
        summary: "Files that won\u{2019}t open, exports that fail.",
        blocks: [
            .question("\u{201C}Could Not Open\u{201D} when opening a file"),
            .paragraph("The file has no video or audio that macOS can play, or it\u{2019}s in a format macOS doesn\u{2019}t support (such as many AVI files). Try converting it to MP4 or MOV with another app first."),
            .question("I can\u{2019}t choose WAV when exporting an MP3"),
            .paragraph("Compressed audio such as MP3 can only be exported as M4A. WAV and AIFF are available when the original is WAV or AIFF. See [File formats](help:export#formats)."),
            .question("An exported file misbehaves in another app"),
            .paragraph("Lossless exports copy the original data exactly. A few apps handle such files poorly at the cut points. Turn on Transcode output in the export options and export again."),
            .question("Export failed"),
            .paragraph("Check there\u{2019}s enough free space at the destination and that you\u{2019}re not exporting over the original file. If it still fails, try Transcode output."),
            .question("The Export button is dimmed"),
            .paragraph("Every region is binned, so there\u{2019}s nothing to export. Keep at least one region with `B` or its trash button."),
            .question("A file opened without my markers"),
            .paragraph("QuickTrim restores a file\u{2019}s markers only if they still fit it. If the file has changed length, or was moved and another file of the same size took its place, it opens fresh. Saved states are kept in ~/Library/Application Support/QuickTrim/Sessions; deleting that folder makes every file open fresh."),
            .question("The waveform is very small or flat"),
            .paragraph("The recording is extremely quiet or silent. The waveform is scaled to each file\u{2019}s loudest moment, up to a limit, so near-silent files stay flat rather than magnifying noise."),
        ]
    )

    // MARK: Search

    /// Each topic's words, lowercased, for searching.
    static let searchText: [String: String] = {
        var result: [String: String] = [:]
        for topic in topics {
            var parts = [topic.title, topic.heading, topic.summary]
            for block in topic.blocks {
                switch block {
                case .heading(let text, _), .question(let text), .paragraph(let text), .note(let text), .warning(let text):
                    parts.append(text)
                case .bullets(let items), .steps(let items):
                    parts.append(contentsOf: items)
                case .table(let rows, _):
                    parts.append(contentsOf: rows.flatMap { $0 })
                case .topicList:
                    parts.append(contentsOf: topics.filter { $0.id != topic.id }.flatMap { [$0.title, $0.summary] })
                }
            }
            result[topic.id] = plainText(parts.joined(separator: " ")).lowercased()
        }
        return result
    }()

    /// Markdown reduced to its words: link targets and formatting removed.
    static func plainText(_ markdown: String) -> String {
        markdown
            .replacingOccurrences(of: #"\]\([^)]*\)"#, with: "]", options: .regularExpression)
            .replacingOccurrences(of: #"[\[\]`*]"#, with: "", options: .regularExpression)
    }

    /// Reduces a word to a rough stem so "move" finds "moving", "markers"
    /// finds "marker" and "trimming" finds "trim".
    static func stem(_ word: String) -> String {
        var w = word
        if w.count > 5, w.hasSuffix("ing") {
            w.removeLast(3)
            if w.count > 2, let last = w.last, w.dropLast().last == last { w.removeLast() }  // trimm → trim
        } else if w.count > 4, w.hasSuffix("ed") {
            w.removeLast(2)
        } else if w.count > 3, w.hasSuffix("s") {
            w.removeLast()
        }
        if w.count > 3, w.hasSuffix("e") { w.removeLast() }  // move → mov, so it matches "moving"
        return w
    }

    /// The stems of a search query's words.
    static func searchStems(_ query: String) -> [String] {
        query.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { stem(String($0)) }
    }

    /// Topics containing every word of `query` (by stem), best matches first:
    /// title matches, then how often the words appear. The Welcome page
    /// mentions every topic, so it ranks below the specific ones.
    static func search(_ query: String) -> [HelpTopic] {
        let words = searchStems(query)
        guard !words.isEmpty else { return topics }

        func score(_ topic: HelpTopic) -> Int? {
            let text = searchText[topic.id] ?? topic.title.lowercased()
            guard words.allSatisfy({ text.contains($0) }) else { return nil }
            let title = topic.title.lowercased()
            let titleHits = words.filter { title.contains($0) }.count
            let occurrences = words.reduce(0) { $0 + text.components(separatedBy: $1).count - 1 }
            var total = titleHits * 100 + min(occurrences, 50)
            if titleHits == words.count { total += 1000 }
            if topic.id == welcome.id { total -= 500 }
            return total
        }

        return topics
            .compactMap { topic in score(topic).map { (topic, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }
}
