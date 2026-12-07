# Roadmap

## Phase 1 — Standalone Skeleton & Tivano Draft Client (Current)

- Done in this repository:
  - Freeze-frame single-display capture (`ScreenCaptureKit`), front-to-back window metadata (`CGWindowList`), and on-device OCR (`Vision`).
  - Full-screen annotation overlay (`⌃⌥M` global shortcut, menu-bar item, optional floating button).
  - Persistent `FragmentStore` (`pool.json`, session frames, clean close-up crops).
  - Staging tray (tick/untick, edit notes, delete, filter staged vs. delivered).
  - `DeliveryPlan`, `PromptComposer` (`zh-Hans` & `en`), and `BundleExporter` (`overview-<k>.png`, `crop-<n>.png`, `prompt.md`, `manifest.json`).
  - `TivanoClient` over `AF_UNIX` Local Control v1 with capability detection and clipboard fallback.
- Done in Tivano (local `dev`, Tivano Dev 3.1.4, 2026-11-30):
  - `draftAppend` per [docs/tivano-integration.md](tivano-integration.md), answered without the Local control switch (decided 2026-11-30). Not yet in a Release or Preview build.
- Pending to complete Phase 1 end-to-end:
  - End-to-end run against a Tivano build with `draftAppend` (Dev, or Preview once it carries it), pinned in Markode Settings, on the machine the owner chooses.
  - First interactive run and Screen Recording TCC grant verification on the owner's machine when requested.

## Phase 1.5 — Capture Polish & Everyday Ergonomics

- Done in this repository (2026-11-30; unit-tested and built, the new Settings rows not yet seen on screen):
  - Composite contact sheets (`sheet-<s>.png`, up to 6 close-ups each) when close-ups exceed Tivano's attachment budget.
  - Standalone main window (Dock icon, staged/delivered sidebar, thumbnail grid, toolbar actions) alongside the menu-bar item, and a dedicated app icon.
  - Short composer drafts: details move to `annotations.md` in the bundle; saving a mark no longer waits for OCR.
  - Retention for delivered items and exported bundles (1 day, 1 week, 30 days by default, or forever), **Delete Exported Bundles…**, and removal of the unused bundle left by an `attachment_room` re-plan or a clipboard fallback.
- Pending:
  - Select, move, resize, or delete already-drawn boxes inside the overlay before closing capture.
  - Multi-display support (capture across monitors or switch display while marking).
  - First-run onboarding sheet for Screen Recording permission and entry-point choice.
  - (Notarized multi-channel DMG distribution has landed in Phase 3 below; local packaging to `/Applications/Markode.app` remains available via `scripts/package_local.sh`.)

## Phase 2 — Deep UI Context & Multi-Agent Delivery

- **Accessibility probe** (opt-in permission): capture `AXRole`, `AXTitle`, `AXIdentifier`, and view hierarchy path under each box.
- **Browser companion extension**: capture DOM selector, computed CSS box/typography properties, and dev-build component source file/line for web apps.
- **Local MCP server** (`list`, `get`, `resolve`): allow Claude Code, Codex CLI, Cursor, and other MCP-capable agents to pull staged fragments directly and mark fixed items resolved in the tray.

## Phase 3 — Distribution & Ecosystem Polish

- Done in this repository (2026-12-07):
  - Native zero-dependency in-app update channels (`Stable`, `Preview`, `Beta`) layered across `MarkodeCore/Updates` and `Markode/Updates` on the shared `dev.tivano.Markode` bundle ID, with `MarkodeReleaseVersion` tracking, redundant static `updates.json` mirrors + GitHub Releases API resolution, bilingual release-note digests, and fail-closed `SHA-256` + `SecStaticCode` + `spctl` + atomic replacement ([ADR 0004](decisions/0004-native-update-channels-and-multi-channel-distribution.md)).
  - Multi-channel notarized DMG build, GitHub Release publishing, Stable feed publishing, and versioning/release guard pipeline (`scripts/bump_version.py`, `scripts/build_changelog.py`, `scripts/release.sh`, `scripts/publish_release.sh`, `scripts/make_update_feed.py`, `scripts/publish_update_feed.py`, `scripts/test_versioning.py`) alongside the bilingual `CHANGELOG.md` ([ADR 0005](decisions/0005-versioning-and-release-guards.md)).
- Pending:
  - First live notarized DMG release, `gh-pages` / `elijah.ac.cn` feed publication, and end-to-end in-app self-update verification on a Developer ID Release install.
  - Companion status/install card for Markode in **Tivano Settings → Connections**.
