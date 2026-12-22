# Roadmap

## Shipped in 0.2.0 (First Public Release)

### Capture & Annotation
- Single-instance macOS app with main window, Dock icon, menu-bar status item, global shortcut (`⌃⌥M`), and optional floating button, signed with `Developer ID Application` (`dev.tivano.Markode`, bicolor ink-porcelain swallow icon per [ADR 0003](decisions/0003-bicolor-ink-swallow-app-icon.md)).
- Freeze-frame single-display capture (`ScreenCaptureKit`), matched window context (`CGWindowList`, without storing titles of other windows on screen), and non-blocking on-device Vision OCR (`zh-Hans` & `en-US`) scoped strictly to the marked area.
- Full-screen annotation overlay with numbered blue boxes, drag-to-move/resize on the active draft selection, vector annotations (arrow, dashed rectangle, highlighter), pre-commit opaque solid covers for sensitive regions, and right-click deletion of saved marks from the top HUD.

### Local Workspace & Storage
- Persistent `FragmentStore` (`pool.json`, session frames, close-up crops, and exported `markode.bundle/1` bundles).
- Main window with **Staged** / **Delivered** segmented views, day-grouped grid and list layouts, inline note editing, and permission banner + drag-to-System-Settings permission companion.
- Configurable **Auto-discard** retention (**1 Day**, **3 Days**, **7 Days** by default, or **Never**) covering staged marks, delivered marks, and exported copies, **Delete Exported Copies**, and cascade deletion of exported copies whenever a mark is deleted.

### Delivery
- Concise composer drafts (`prompt.md` pointing to full details in `annotations.md`) and automatic contact sheets (`sheet-<s>.png`, up to 6 close-ups each) when items exceed the 8-image attachment budget.
- Verified native `draftAppend` delivery to Tivano over its `AF_UNIX` Local Control v1 socket ([ADR 0001](decisions/0001-standalone-app-and-tivano-draft-channel.md), [docs/tivano-integration.md](tivano-integration.md)), answered without Tivano's Local control switch.
- Confirmed universal paste delivery for non-terminal desktop coding apps (target-window and conversation confirmation sheet, Accessibility editable-input check, temporary pasteboard snapshot/restore, never pressing `Return`, delivered status only when paste is confirmed) with terminal emulators excluded for safety ([ADR 0006](decisions/0006-universal-paste-delivery.md)).
- Explicit manual handoff via **Copy Draft**, **Show Images in Finder**, and per-card **Copy Text** (replacing silent automatic clipboard fallback).

### Distribution & Updates
- Multi-channel notarized DMG pipeline (`Stable`, `Preview`, `Beta`) and strict SemVer / monotonic build release guards ([ADR 0004](decisions/0004-native-update-channels-and-multi-channel-distribution.md), [ADR 0005](decisions/0005-versioning-and-release-guards.md)).
- Built-in updater powered by `Packages/AppUpdateKit` and `Markode/Updates` (concurrent checks across three static `updates.json` mirrors and GitHub Releases, bilingual `CHANGELOG.md` digests, fail-closed `SHA-256` + `SecStaticCode` + `spctl` verification, and in-place installation that needs no developer tools).

## Next

- **Third-party desktop agent verification**: End-to-end verification and per-app Accessibility tuning across Cursor, Claude, ChatGPT, Codex, Antigravity, Windsurf, Zed, and VS Code.
- **Overlay editing & multi-display**: Re-select, move, or resize already-saved marks in place before exiting capture, and mark across multiple displays in one capture session.
- **Tivano companion card**: Status and quick-install card for Markode in **Tivano Settings → Connections**.

## Phase 2 — Deep UI Context & Pull-Based Agent Integration

- **Per-element Accessibility probe** (opt-in): Capture `AXRole`, `AXTitle`, `AXIdentifier`, and view hierarchy path under each marked box.
- **Browser companion extension**: Capture DOM selector, computed CSS box/typography properties, and dev-build component source file/line for web apps.
- **Local MCP server** (`list`, `get`, `resolve`): Allow CLI and IDE coding agents (including terminal-based agents) to pull staged marks directly from `FragmentStore` and mark fixed items resolved without synthetic terminal paste.
