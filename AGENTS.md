# Repository Guidelines

## Project Structure & Module Organization
- `QuickTrim/QuickTrim.xcodeproj`: Xcode project for the macOS app.
- `QuickTrim/QuickTrim`: App source root.
  - `Models/`: App state and data structures (e.g., `AppState`, `Region`, `TrimSession`: the per-file state saved to `~/Library/Application Support/QuickTrim/Sessions` and restored on reopen).
  - `Services/`: Media processing utilities (e.g., waveform generation, export).
  - `Views/`: SwiftUI screens and components.
  - `Assets.xcassets/`: App icons and asset catalogs.
  - `Info.plist`, `QuickTrim.entitlements`, `QuickTrimApp.swift`: app configuration and entry point.
- `QuickTrim/QuickTrimTests`: XCTest unit tests (target `QuickTrimTests`).
- `QuickTrim/generate_icons.sh`: Regenerates the AppIcon PNGs from `Icon/QuickTrim-icon-transparent-1024.png` (placed on Apple's 824/1024 icon grid with a soft shadow). Needs `ffmpeg`; `--svg` uses the SVG instead (needs `rsvg-convert`).
- `QuickTrim/QuickTrim/Views/HelpContent.swift`: the in-app help text (Markdown inline: `**bold**`, `` `⌘O` `` for keys, `[links](help:topic#anchor)`) and help search. `Views/HelpCenter.swift` draws it natively in the Help window and registers the Help menu's search. To add a page, add a `HelpTopic` and list it in `HelpContent.topics`.
- `Icon/`: Source artwork and exported icon assets. Do not edit generated app icon PNGs directly unless regenerating the catalog.
- `README.md`: User-facing app overview, shortcuts, and supported formats.

## Build, Test, and Development Commands
- Open in Xcode: `open QuickTrim/QuickTrim.xcodeproj` and press Run for local builds.
- CLI build: `xcodebuild -project QuickTrim/QuickTrim.xcodeproj -scheme QuickTrim -configuration Debug build`.
- Tests: `xcodebuild -project QuickTrim/QuickTrim.xcodeproj -scheme QuickTrim CODE_SIGNING_ALLOWED=NO test`.
- Build and install: `./QuickTrim/build_release_app.sh --install` runs the tests first and installs nothing if one fails (`--skip-tests` to bypass).
- Regenerate icons: `./QuickTrim/generate_icons.sh` (requires `ffmpeg`).
- The project is an old-style Xcode project: new source files must be added to `project.pbxproj` by hand (file reference, group, and the target's Sources phase).

## Coding Style & Naming Conventions
- SwiftUI code uses 4-space indentation and standard Swift brace style.
- Types and files use UpperCamelCase (e.g., `TimelineView.swift`).
- Views are colocated in `Views/`, services in `Services/`, and models in `Models/`.
- Keep UI strings short and user-facing; prefer `AppState` for shared state.
- Keep README and `HelpContent.swift`'s shortcuts and supported formats in sync with `AppState` and the SwiftUI command/menu handlers.

## Testing Guidelines
- Tests live in `QuickTrim/QuickTrimTests` (XCTest). The test bundle is not hosted in the app: it compiles the app's model, service and help sources directly (`Region`, `TrimSession`, `AppState`, `VideoExporter`, `WaveformGenerator`, `HelpContent`, `FilmstripLoader`). A new file those depend on must be added to the `QuickTrimTests` target's Sources phase too.
- Tests generate their own media (`writeWAV` in `TestSupport.swift`) in temporary folders, and swap `SessionStore.shared` for a temporary store; never touch real user files or Application Support.
- Name test files `*Tests.swift` and keep test methods descriptive (e.g., `testExportCompletes`).
- Add a test with every bug fix that can be expressed as one.

## Commit & Pull Request Guidelines
- Commit messages follow Conventional Commits (`feat:`, `fix:`, etc.).
- PRs should include a short summary, testing notes (e.g., “Ran app in Xcode”), and screenshots for UI changes.
- Link issues when applicable and call out any manual QA steps.

## Security & Configuration Tips
- Keep entitlements in `QuickTrim/QuickTrim/QuickTrim.entitlements` minimal and documented. QuickTrim makes no network connections and has no network entitlement.
- Avoid hard-coding file system paths; use user-selected URLs and sandbox-safe APIs.
