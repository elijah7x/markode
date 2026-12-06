# AGENTS.md

Markode is a standalone macOS app (main window, Dock icon, and menu-bar item) that freezes a display, lets the user mark UI defects with numbered boxes and notes into a persistent local tray, and delivers selected items as a reviewable draft (annotated overviews, close-up crops, and structured prompt text) to Tivano's composer or the clipboard.

## Layout and Dependency Direction

- `Packages/MarkodeCore`: Swift package (`MarkodeCore` + `MarkodeCoreTests`). Imports **only** `Foundation`, `CoreGraphics`, `ImageIO`, `CoreText`, `UniformTypeIdentifiers`, and `Darwin`. Never import `AppKit`, `SwiftUI`, `ScreenCaptureKit`, or `Vision` in `MarkodeCore`.
- `Markode/`: macOS app target generated from `project.yml`. Imports `MarkodeCore` plus macOS UI/capture/OCR frameworks.
- Dependency direction is strictly `Markode (App) → MarkodeCore`. Place new logic in the lowest layer whose dependencies it requires.

## Commands

- Full offline verification (never launches the app): `zsh scripts/verify.sh`
- Core unit tests only: `swift test --package-path Packages/MarkodeCore`
- Regenerate Xcode project: `xcodegen generate`
- Package locally (Release, Developer ID, installed to `/Applications/Markode.app`, never launched or notarized): `zsh scripts/package_local.sh`
- Regenerate the app icon PNGs: `../design-archive/icon-v3/export-appicon.sh c2r1-layered-seal Markode/Resources/Assets.xcassets/AppIcon.appiconset` (`scripts/generate_icon.swift` is legacy)
- Never commit `Markode.xcodeproj`; `project.yml` is the single source of truth.

## Conventions

- **Swift 6**: Swift 6 language mode everywhere. The `Markode` app target uses `MainActor` default actor isolation; move image I/O, rendering, bundle export, and blocking socket work into `MarkodeCore` or `nonisolated` / `@concurrent` functions.
- **Localization**: English UI text is the localization key. Every user-facing string in the app must have a `zh-Hans` entry in `Markode/Resources/Localizable.xcstrings`. Code comments and repository docs are in English.
- **Schemas**: `PoolSnapshot.currentSchema` (`1`) and the exported bundle schema (`markode.bundle/1`) change only alongside an explicit migration note.
- **Tivano wire contract**: Types in `Packages/MarkodeCore/Sources/MarkodeCore/Tivano/` mirror Tivano's `LocalControl.swift` framing and JSON encoding, and change only together with [docs/tivano-integration.md](docs/tivano-integration.md).
- **Tests**: Every behavior change in `MarkodeCore` ships with a Swift Testing test in `Packages/MarkodeCore/Tests/MarkodeCoreTests/`.

## Signing

- Bundle ID `dev.tivano.Markode`, team `5WF7HRPLRX`, identity `Developer ID Application`, hardened runtime enabled, not sandboxed.
- Never produce ad-hoc or unsigned builds for anything that will be launched: macOS binds the Screen Recording TCC grant to the code signature.

## Boundaries

- **No unsolicited foreground or TCC actions**: Do not launch `Markode.app`, trigger screen captures, steal window focus, or trigger Screen Recording / Accessibility prompts unless the owner explicitly asks in the current turn.
- **Drafts only**: Markode never submits or sends a chat message. Tivano integration only appends to an open composer draft for human review.
- **Local-only data**: Zero network access and zero telemetry. Captured frames and crops may contain sensitive screen contents; they remain under `~/Library/Application Support/Markode/` and leave it only via an explicit user delivery action.
- **Cross-repo boundary**: Tivano-side changes are made in a task worktree of the Tivano repository under Tivano's own `AGENTS.md` (read it before the first edit), never in its long-lived checkout.

## Git

- Do not run `git commit` or `git push` without an explicit owner request.
- `origin` is the GitHub repository `elijah7x/markode`; `main` is the only long-lived branch.
- Pulls are fast-forward only (`pull.ff only`); when a pull cannot fast-forward, stop and report instead of merging.

## Hydra Heads (the Chat Team)

- A head never builds or otherwise verifies: no `xcodegen`, `xcodebuild`, `swift test` or `scripts/verify.sh`. It edits the files the lead briefed it on and reports, nothing more.
- The lead runs `zsh scripts/verify.sh` after the heads report, and commits or pushes only on an explicit owner request.

## References

- Architecture & data flow: [docs/architecture.md](docs/architecture.md)
- Tivano `draftAppend` protocol: [docs/tivano-integration.md](docs/tivano-integration.md)
- ADR 0001: [docs/decisions/0001-standalone-app-and-tivano-draft-channel.md](docs/decisions/0001-standalone-app-and-tivano-draft-channel.md)
- ADR 0002 (superseded): [docs/decisions/0002-ceramic-swallow-app-icon.md](docs/decisions/0002-ceramic-swallow-app-icon.md)
- ADR 0003: [docs/decisions/0003-bicolor-ink-swallow-app-icon.md](docs/decisions/0003-bicolor-ink-swallow-app-icon.md)
- Roadmap: [docs/roadmap.md](docs/roadmap.md)
