# QuickTrim

QuickTrim is a lightweight macOS app for fast, region-based trimming of video and audio files. It lets you split media into regions, “bin” (exclude) sections you don’t want, preview the kept sequence, and export a trimmed file without round‑tripping through a full editor.

## What it does
- Drop a media file or open one from Finder.
- Mark trim points to split the timeline into regions.
- Bin regions you want removed; kept regions export in order.
- Click a region's name in the Regions list to rename it (Return or click away saves, Esc cancels).
- File › Define Regions from VTT… keeps just the stretches listed in pasted VTT timestamp lines (`00:01:15.200 --> 00:01:42.800 Optional name`) and bins the rest.
- Preview the export timeline.
- Export video or audio with a simple save dialog and progress overlay (cancel any time with `Esc`).
- Export all regions: save each kept region as its own file in a chosen folder, named `Original - Region name.ext` (gear button › Export all regions).
- Remembers every file you open: markers, binned regions, region names, crop, playhead and zoom come back when you reopen it, so there's nothing to save.

## How to use
1. Launch the app and drop a video/audio file.
2. Scrub to a point and press `M` to split (create regions).
3. Bin the current region with `B`, or use the trash icon in the Regions list.
4. To remove a trim marker, hold `Option` and move the pointer near a yellow marker on the timeline, then click the red ✕ that appears. Or hold `Option` in the Regions list to turn trash icons into remove-marker icons, and click one to merge that region into the previous one.
5. Toggle Preview mode to hear/see only kept regions.
6. Click Export and choose a destination.

## Useful shortcuts
- Play/Pause: `Space`
- Mark trim point: `M`
- Step 1 frame: `←` / `→`
- Step 10 frames: `Shift` + `←` / `→`
- Step 1 second: `⌘` + `Shift` + `←` / `→`
- Go to start: `Home`
- Toggle bin on current region: `B`
- Remove current region start marker: `⌥B`
- Move a marker: drag it on the timeline (snaps to frames; one undo step)
- Remove a marker on the timeline: hold `Option`, hover near it, click the ✕
- Remove region start marker from list: hold `Option` and click the remove-marker icon
- Toggle Preview: `⌘⌥P`
- Toggle Skimming: `⌘⌥S`
- Zoom (100%–5000%): `⌘+` / `⌘-`
- Export: `⌘⇧E`
- Cancel an export: `Esc`
- Start a reopened file over: `⌘Z` straight after opening
- Help: `⌘?`

## Supported formats
- Open: common video (`.mov`, `.mp4`, `.m4v`, `.avi`) and audio (`.mp3`, `.m4a`, `.aiff`, `.wav`).
- Export: video exports as `.mov`, `.mp4`, or `.m4v` (the extension you choose sets the container; the default matches the source). WAV and AIFF sources can export to the same format or `.m4a`; compressed audio (MP3, AAC…) exports to `.m4a`.

## Development
- Build and install: `./QuickTrim/build_release_app.sh --install` (runs the unit tests first and stops if any fail).
- Tests only: `xcodebuild -project QuickTrim/QuickTrim.xcodeproj -scheme QuickTrim CODE_SIGNING_ALLOWED=NO test`.
- Saved per-file state lives in `~/Library/Application Support/QuickTrim/Sessions` (one JSON file per media file).
