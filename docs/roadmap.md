# Roadmap

## Phase 1 — Standalone Skeleton & Tivano Draft Client (Current)

- Done in this repository:
  - Freeze-frame single-display capture (`ScreenCaptureKit`), front-to-back window metadata (`CGWindowList`), and on-device OCR (`Vision`).
  - Full-screen annotation overlay (`⌃⌥M` global shortcut, menu-bar item, optional floating button).
  - Persistent `FragmentStore` (`pool.json`, session frames, clean close-up crops).
  - Staging tray (tick/untick, edit notes, delete, filter staged vs. delivered).
  - `DeliveryPlan`, `PromptComposer` (`zh-Hans` & `en`), and `BundleExporter` (`overview-<k>.png`, `crop-<n>.png`, `prompt.md`, `manifest.json`).
  - `TivanoClient` over `AF_UNIX` Local Control v1 with capability detection and clipboard fallback.
- Pending to complete Phase 1 end-to-end:
  - Implement `draftAppend` in the Tivano repository per [docs/tivano-integration.md](tivano-integration.md). It is answered without the Local control switch (decided 2026-11-30).
  - First interactive run and Screen Recording TCC grant verification on the owner's machine when requested.

## Phase 1.5 — Capture Polish & Everyday Ergonomics

- Select, move, resize, or delete already-drawn boxes inside the overlay before closing capture.
- Multi-display support (capture across monitors or switch display while marking).
- Composite contact-sheet rendering for close-ups when a delivery exceeds Tivano's 8-attachment cap.
- Retention policy and one-click cleanup for delivered fragments and exported bundles (including the unused bundle left when a Tivano send falls back to the clipboard after exporting).
- First-run onboarding sheet for Screen Recording permission and entry-point choice.
- Dedicated app icon and notarized `/Applications/Markode.app` packaging.

## Phase 2 — Deep UI Context & Multi-Agent Delivery

- **Accessibility probe** (opt-in permission): capture `AXRole`, `AXTitle`, `AXIdentifier`, and view hierarchy path under each box.
- **Browser companion extension**: capture DOM selector, computed CSS box/typography properties, and dev-build component source file/line for web apps.
- **Local MCP server** (`list`, `get`, `resolve`): allow Claude Code, Codex CLI, Cursor, and other MCP-capable agents to pull staged fragments directly and mark fixed items resolved in the tray.

## Phase 3 — Distribution & Ecosystem Polish

- Signed/notarized DMG distribution and Sparkle/in-app update channel for external users.
- Companion status/install card for Markode in **Tivano Settings → Connections**.
