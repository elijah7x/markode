# AGENTS.md

Markode is a standalone single-instance macOS app (main window, Dock icon, and menu-bar item) that freezes a display, lets the user mark UI defects with numbered blue boxes, annotations, solid covers, and notes into a persistent local tray, and delivers selected items as a reviewable draft (annotated overviews, close-up crops, and structured prompt text) to Tivano's composer, to other non-terminal desktop apps via confirmed paste at the cursor, or manually via the clipboard and Finder.

## Layout and Dependency Direction

- `Packages/MarkodeCore`: Zero-dependency Swift package (`MarkodeCore` + `MarkodeCoreTests`). `MarkodeCore` imports **only** `Foundation`, `CoreGraphics`, `ImageIO`, `CoreText`, `UniformTypeIdentifiers`, and `Darwin`. Never import `AppKit`, `SwiftUI`, `ScreenCaptureKit`, or `Vision` in `MarkodeCore`. `MarkodeCoreTests` also imports `AppUpdateKit` for update-feed and release-notes test coverage.
- `Packages/AppUpdateKit`: Locally synced Swift package (`AppUpdateKit`) and release CLI (`CLI/update_kit.py`) providing shared update checking, installation, versioning, changelog, and feed tooling; do not patch in place (see [Packages/AppUpdateKit/README.md](Packages/AppUpdateKit/README.md)).
- `Markode/`: macOS app target generated from `project.yml`. Imports `MarkodeCore`, `AppUpdateKit`, plus macOS UI/capture/OCR frameworks.
- Dependency direction is strictly `Markode (App) → MarkodeCore` and `Markode (App) → AppUpdateKit` (`MarkodeCore` stays zero-dependency). Place new logic in the lowest layer whose dependencies it requires.

## Commands

- Full offline verification (never launches the app): `zsh scripts/verify.sh`
- Core unit tests only: `swift test --package-path Packages/MarkodeCore`
- Regenerate Xcode project: `xcodegen generate`
- Package locally (Release, Developer ID, installed to `/Applications/Markode.app`, never launched or notarized): `zsh scripts/package_local.sh`
- Bump version and build (`patch` / `minor` / `major` / `build` / `<X.Y.Z>`): `python3 scripts/bump_version.py`
- Run versioning and release guard tests: `python3 scripts/test_versioning.py`
- Validate bilingual changelog (`CHANGELOG.md`): `python3 scripts/build_changelog.py --check <version>`
- Run release preflight guards (no build or notarization): `scripts/release.sh --check-only`
- Build signed, notarized multi-channel DMG (`Stable` / `Preview` / `Beta`): `scripts/release.sh`
- Publish GitHub Release (with `scripts/make_update_feed.py` for Stable feeds): `scripts/publish_release.sh`
- Publish Stable `updates.json` feed to `gh-pages`: `python3 scripts/publish_update_feed.py`
- Never commit `Markode.xcodeproj`; `project.yml` is the single source of truth.

## Conventions

- **Swift 6**: Swift 6 language mode everywhere. The `Markode` app target uses `MainActor` default actor isolation; move image I/O, rendering, bundle export, and blocking socket work into `MarkodeCore` or `nonisolated` / `@concurrent` functions.
- **Localization**: English UI text is the localization key. Every user-facing string in the app must have a `zh-Hans` entry in `Markode/Resources/Localizable.xcstrings`. Code comments and repository docs are in English.
- **Schemas**: `PoolSnapshot.currentSchema` (`1`) and the exported bundle schema (`markode.bundle/1`) change only alongside an explicit migration note.
- **Tivano wire contract**: Types in `Packages/MarkodeCore/Sources/MarkodeCore/Tivano/` mirror Tivano's `LocalControl.swift` framing and JSON encoding, and change only together with [docs/tivano-integration.md](docs/tivano-integration.md).
- **Tests**: Every behavior change in `MarkodeCore` ships with a Swift Testing test in `Packages/MarkodeCore/Tests/MarkodeCoreTests/`.
- **Versioning**: Generic versioning, update-channel, and feed rules are defined in [Packages/AppUpdateKit/README.md](Packages/AppUpdateKit/README.md) and configured via `update-kit.json`. Use strict 3-part SemVer (`X.Y.Z`) for `MARKETING_VERSION` while keeping `MARKODE_RELEASE_VERSION` as `$(MARKETING_VERSION)` in `project.yml` (overridden for `-preview.N` / `-beta.N` prereleases); perform all version and monotonic build bumps via `scripts/bump_version.py` and run `scripts/release.sh --check-only` before releasing (see [ADR 0005](docs/decisions/0005-versioning-and-release-guards.md) for the release guards).
- **Version stepping (shared by all Hushwood products)**:
  - Last number (`patch`): the default. Step it once each time code changes land on `main` (`python3 scripts/bump_version.py patch`), including fixes, small features and polish. Docs, CI and script-only changes do not step it.
  - Middle number (`minor`): enough changes have accumulated, or there is a clearly visible feature or large change. First number (`major`): the framework or look is substantially reworked, or a flagship feature lands. The maintainer decides both; agents may suggest them but never step them on their own.
  - A release ships the version already on `main`, and a released version is never reused. **Never release with only a higher build**: the build rises with each version step, and a build-only bump is reserved for repackaging the same unreleased version with unchanged code after packaging or notarization failed, or for the next prerelease of the same target version.

## Signing

- Bundle ID `dev.tivano.Markode`, team `5WF7HRPLRX`, identity `Developer ID Application`, hardened runtime enabled, not sandboxed.
- Never produce ad-hoc or unsigned builds for anything that will be launched: macOS binds the Screen Recording TCC grant to the code signature.

## Boundaries

- **No unsolicited foreground or TCC actions**: Do not launch `Markode.app`, trigger screen captures, steal window focus, or trigger Screen Recording / Accessibility prompts unless the owner explicitly asks in the current turn.
- **Drafts only**: Markode never submits or sends a chat message and never presses Return. Tivano integration only appends to an open composer draft, other desktop apps receive pasted images and text at the cursor only after a confirmation sheet, and terminal emulators are excluded as paste targets.
- **Local-only data**: Zero telemetry and no analytics. Captured frames, crops, and bundles may contain sensitive screen contents; they remain strictly local under `~/Library/Application Support/Markode/` and leave it only via an explicit user delivery action. The only outbound network access is read-only update manifest checks and notarized DMG downloads for the signed update channels (enabled only in Developer ID-signed Release builds; no channel preference, device identifier, or user data is sent).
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
- Shared updater & versioning specification: [Packages/AppUpdateKit/README.md](Packages/AppUpdateKit/README.md)
- Tivano `draftAppend` protocol: [docs/tivano-integration.md](docs/tivano-integration.md)
- ADR 0001: [docs/decisions/0001-standalone-app-and-tivano-draft-channel.md](docs/decisions/0001-standalone-app-and-tivano-draft-channel.md)
- ADR 0002 (superseded): [docs/decisions/0002-ceramic-swallow-app-icon.md](docs/decisions/0002-ceramic-swallow-app-icon.md)
- ADR 0003: [docs/decisions/0003-bicolor-ink-swallow-app-icon.md](docs/decisions/0003-bicolor-ink-swallow-app-icon.md)
- ADR 0004: [docs/decisions/0004-native-update-channels-and-multi-channel-distribution.md](docs/decisions/0004-native-update-channels-and-multi-channel-distribution.md)
- ADR 0005: [docs/decisions/0005-versioning-and-release-guards.md](docs/decisions/0005-versioning-and-release-guards.md)
- ADR 0006: [docs/decisions/0006-universal-paste-delivery.md](docs/decisions/0006-universal-paste-delivery.md)
- Privacy & security: [PRIVACY.md](PRIVACY.md), [SECURITY.md](SECURITY.md)
- Roadmap: [docs/roadmap.md](docs/roadmap.md)
