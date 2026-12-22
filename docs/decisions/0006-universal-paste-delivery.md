# 0006. Universal Paste Delivery and Terminal Exclusion

- **Status**: Accepted
- **Date**: 2026-12-22

## Context

[ADR 0001](0001-standalone-app-and-tivano-draft-channel.md) established Tivano's `draftAppend` command over its owner-only `AF_UNIX` Local Control socket as Markode's native delivery channel, while relying on an automatic clipboard fallback whenever Tivano was unavailable.

Preparing Markode for public use alongside a wider set of desktop coding agents (Cursor, Claude, ChatGPT, Codex, Antigravity, Windsurf, Zed, VS Code, and other GUI chat apps) exposed three problems with that initial model:

1. **No local draft socket outside Tivano**: Third-party desktop coding apps do not implement Tivano's `draftAppend` socket, yet copying paths alone forces the user to switch windows, locate screenshots, and attach files manually.
2. **Silent clipboard replacement**: Automatically overwriting `NSPasteboard.general` whenever Tivano was closed clobbered the user's clipboard without warning and gave no guarantee that a draft landed anywhere.
3. **Terminal execution hazard**: Developers also run CLI agents inside terminal emulators. Synthesizing a multi-line paste into a terminal is fundamentally different from pasting into a GUI chat composer: where **bracketed paste** is missing, disabled, or not active (for example at a bare shell prompt, over certain SSH/tmux/REPL sessions, or while a command is reading stdin), pasted line breaks (`\n` / `\r`) are interpreted immediately as `Return` keystrokes and **execute pasted lines as commands**.

## Options Considered

1. **Manual clipboard and Finder handoff only outside Tivano**
   - *Pros*: Requires zero Accessibility permission and never synthesizes keystrokes.
   - *Cons*: Attaching both overview/close-up PNGs and structured prompt text into a GUI agent composer takes multiple manual steps on every batch.
   - *Verdict*: **Kept as explicit manual actions** (**Copy Draft** and **Show Images in Finder**), insufficient as the only workflow for GUI coding apps.

2. **Accessibility-assisted paste into both GUI apps and terminal emulators**
   - *Pros*: Covers CLI agents in terminals with one button.
   - *Cons*: Markode cannot reliably detect from outside a terminal emulator whether the foreground process inside the pty currently has bracketed paste enabled. Pasting multi-line draft text where bracketed paste is missing can execute lines immediately as shell commands, breaking Markode's core drafts-only safety rule.
   - *Verdict*: **Rejected**.

3. **Confirmed universal paste for non-terminal desktop apps, explicit manual copy, and terminal exclusion**
   - *Pros*: Brings one-step image + text draft staging to GUI coding apps while verifying target window and composer focus first; preserves the user's clipboard after confirmed pastes; completely eliminates terminal command-execution risk; leaves **Copy Draft** and **Show Images in Finder** available for terminals and no-permission setups.
   - *Verdict*: **Chosen**.

## Decision

1. **Exclude terminal emulators as delivery targets**:
   - Known and detected terminal applications are not offered as delivery targets and never receive synthetic paste events.
   - Reason: pasted line breaks can run immediately as commands where bracketed paste is missing. Users working with CLI agents in a terminal use **Copy Draft** or **Show Images in Finder** and paste manually.

2. **Gate non-Tivano paste behind a target confirmation sheet and pre-paste re-check**:
   - Clicking **Send** presents an in-window confirmation sheet displaying the target app, its frontmost window title, the active conversation title (when readable via Accessibility, skipping sidebars, lists, menus, and message bodies), any focused input hint, and the mark/image counts.
   - Immediately before delivering, Markode re-inspects the target app and aborts back to the confirmation sheet if the app closed or its active window or conversation changed.

3. **Paste at the cursor via Accessibility-verified `⌘V` and never press `Return`**:
   - Pasting into other desktop apps requires macOS Accessibility permission (when absent, the confirmation sheet offers **Copy & Open** or **Grant Access**).
   - Chromium-based targets build their accessibility tree only on request, so `AccessibilityTree` sets `AXManualAccessibility` and `AXEnhancedUserInterface` on the target app when the confirmation sheet opens, waits up to 4 seconds for the tree, and restores both after the delivery or cancellation.
   - `UniversalPaster` yields activation to the target app, waits until it is frontmost, and verifies via `AXUIElement` that a visible window and an editable composer control (`AXTextArea`, `AXTextField`, `AXComboBox`, `AXWebArea`, excluding `AXSearchField`) hold focus.
   - Immediately before writing to `NSPasteboard.general`, Markode snapshots the user's current pasteboard items in memory, writes up to 8 exported image file URLs and posts `⌘V`, re-verifies focus, writes `promptText` and posts `⌘V`, and **never posts `Return` or `Enter`**.
   - Shortly after pasting (or immediately on failure), Markode restores the snapshotted pasteboard contents if `NSPasteboard.general.changeCount` has not changed since Markode's write.

4. **Mark items as delivered only when delivery is confirmed, and retire automatic clipboard fallback**:
   - Marks move from `.staged` to `.delivered` only when Tivano confirms `state: "ended"` or when the Accessibility-verified paste completes without error.
   - Tivano connection/capability errors no longer overwrite the clipboard automatically.
   - Manual handoff actions (**Copy Draft**, **Copy & Open**, **Show Images in Finder**, and fallback copy when an active chat input cannot be confirmed) leave marks `.staged`.

5. **Document third-party desktop agents truthfully**:
   - Tivano uses its verified native `draftAppend` channel; third-party desktop targets (Cursor, Claude, ChatGPT, Codex, Antigravity, Windsurf, Zed, and VS Code) are documented in `0.2.0` as designed to work via confirmed paste, not yet verified across every build.

## Consequences

- **Positive**: Extends Markode's drafts-only workflow beyond Tivano without risking accidental command execution in terminals or unexpected clipboard loss; ensures `.delivered` status reflects confirmed delivery rather than unverified clipboard writes; keeps Accessibility strictly optional for Tivano and manual-copy users.
- **Negative / Trade-offs**: Users delivering to third-party desktop apps must grant Accessibility permission once (or use **Copy Draft** / **Show Images in Finder**); Electron and web-backed chat views with non-standard Accessibility trees may fail focus confirmation and fall back to manual `⌘V` paste while leaving marks staged.
