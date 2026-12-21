# Markode

Capture and stage fleeting ideas, then pass them to your ADE.

Markode is a macOS menu-bar utility for developers reviewing UI changes alongside a coding agent. Instead of repeatedly taking screenshots, drawing boxes, switching apps, and pasting one issue at a time, you freeze the active display, drag boxes around every UI defect, type a short note per box, and stage them as numbered fragments. When ready, you pick staged fragments in the tray and deliver them together as a structured draft (overview screenshots with numbered red boxes, clean close-up crops, window/OCR context, and notes) into Tivano's composer or onto the clipboard. Markode never sends a chat message on your behalf; you review the draft and press send.

## Status

Phase-1 skeleton. Capture, overlay annotation, persistent staging tray, bundle export, clipboard fallback, and the `MarkodeCore` Tivano socket client are implemented. The Tivano-side `draftAppend` command is still a proposal (see [docs/tivano-integration.md](docs/tivano-integration.md)), so **Send to Tivano** currently feature-detects its absence on `LocalControl` and falls back to copying the prompt text with image paths to the clipboard.

## Requirements

- macOS 15.0 or newer
- Xcode 27 (Swift 6.4 toolchain)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49+

## Build and Verify

Run the full offline check (unit tests, Xcode project generation, and Debug app build; never launches the app):

```sh
zsh scripts/verify.sh
```

Extra `xcodebuild` flags pass straight through, for example:

```sh
zsh scripts/verify.sh CODE_SIGNING_ALLOWED=NO
```

To open and work in Xcode:

```sh
xcodegen generate && open Markode.xcodeproj
```

## First Run

On first capture, macOS prompts for **Screen Recording** permission (**System Settings → Privacy & Security → Screen & System Audio Recording**). Markode is signed with `Developer ID Application` (`5WF7HRPLRX`) and hardened runtime so macOS preserves that grant across rebuilds; ad-hoc or unsigned builds re-trigger the TCC prompt on every build.

## Usage

1. Trigger capture via `⌃⌥M` (configurable in Settings), **Mark Screen** in the menu-bar icon, or the optional floating button.
2. Drag a box over a UI issue on the frozen screen, type a one-line note, and press `Return` to stage it. Repeat for more issues; press `Esc` when done.
3. Open the staging tray from the menu bar, tick the fragments to include, edit notes if needed, and click **Send to Tivano** or **Copy as Text**.

## Repository Layout

| Path | Contents |
| --- | --- |
| `Packages/MarkodeCore/` | Pure Swift 6 library and Swift Testing suite: geometry, models, `FragmentStore`, CoreGraphics/CoreText rendering, delivery planning, prompt templates, bundle export, Tivano wire/socket client, update channels, multi-source feed parsing, and bilingual release-note digestion |
| `Markode/` | macOS app target (AppKit + SwiftUI): ScreenCaptureKit capture, `CGWindowList` window metadata, Vision OCR, Carbon hotkey, overlay, tray, settings, delivery coordinator, and native fail-closed in-app updater |
| `project.yml` | XcodeGen specification (`Markode.xcodeproj` is generated and gitignored) |
| `scripts/` | Offline verification (`verify.sh`), local Developer ID packaging (`package_local.sh`), and multi-channel notarized release/feed scripts (`bump_version.py`, `build_changelog.py`, `release.sh`, `publish_release.sh`, `make_update_feed.py`, `publish_update_feed.py`, `test_versioning.py`) |
| `docs/` | Architecture, Tivano Local Control contract, ADRs, and roadmap |

## Documentation

- [AGENTS.md](AGENTS.md) — repository rules, boundaries, and conventions
- [CHANGELOG.md](CHANGELOG.md) — bilingual (`English` / `简体中文`) release history
- [docs/architecture.md](docs/architecture.md) — module boundaries, data flow, storage layout, coordinates, concurrency
- [docs/tivano-integration.md](docs/tivano-integration.md) — `draftAppend` protocol specification and Tivano-side change list
- [docs/decisions/0001-standalone-app-and-tivano-draft-channel.md](docs/decisions/0001-standalone-app-and-tivano-draft-channel.md) — ADR on shipping a standalone app + Local Control draft channel
- [docs/decisions/0002-ceramic-swallow-app-icon.md](docs/decisions/0002-ceramic-swallow-app-icon.md) — ADR on the sculpted ceramic swallow app icon and export pipeline (superseded by ADR 0003)
- [docs/decisions/0003-bicolor-ink-swallow-app-icon.md](docs/decisions/0003-bicolor-ink-swallow-app-icon.md) — ADR on the bicolor ink-porcelain swallow app icon with layered letter slips and vermilion seal
- [docs/decisions/0004-native-update-channels-and-multi-channel-distribution.md](docs/decisions/0004-native-update-channels-and-multi-channel-distribution.md) — ADR on zero-dependency native update channels (`Stable`/`Preview`/`Beta`) and multi-channel notarized DMG distribution
- [docs/decisions/0005-versioning-and-release-guards.md](docs/decisions/0005-versioning-and-release-guards.md) — ADR on strict SemVer policy, monotonic build numbers, release preflight guards, and symmetric prerelease checks
- [docs/roadmap.md](docs/roadmap.md) — Phase 1 through Phase 3 plan

## License

Markode is licensed under **MITNC-1.0**. See [LICENSE](LICENSE) and [https://github.com/the-shop/mitnc](https://github.com/the-shop/mitnc).
