# 0001. Standalone macOS App and Tivano `draftAppend` Channel

- **Status**: Accepted
- **Date**: 2026-11-30

## Context

Developers iterating on UI with Tivano repeatedly capture a region, draw a box, switch windows, paste, explain which part of the window broke, and switch back. Markode replaces that loop with a freeze-frame screen marker, a persistent staging tray, and batched delivery—targeting Tivano first, then other coding agents later, while offering both keyboard shortcut and desktop/menu-bar entry points.

Two architectural questions had to be settled before writing code:

1. Should Markode run inside Tivano (for example as an installable plugin) or as a standalone macOS app?
2. What is the cleanest integration mechanism into Tivano so a batch of annotated screenshots and text lands ready to review in Tivano's composer?

## Options Considered

1. **Clipboard or drag-and-drop only**
   - *Pros*: Zero changes in Tivano.
   - *Cons*: Tivano's paste handler accepts either file URLs or plain text in a single paste, never both at once, and drag-and-drop accepts only files. Delivering both images and structured notes would require two separate user gestures, while pasting text with file paths works only for agents that have local file-read tools.
   - *Verdict*: **Insufficient as the primary Tivano path**; initially used as a bootstrap fallback and later replaced by explicit manual copy (**Copy Draft** / **Show Images in Finder**) and confirmed universal paste for other desktop apps (see [ADR 0006](0006-universal-paste-delivery.md)).

2. **MCP server hosted by Markode**
   - *Pros*: Standard pull interface for Claude Code, Codex CLI, and Cursor; can also let an agent mark items resolved.
   - *Cons*: Pull-based—the user cannot see or edit the exact images and prompt inside Tivano's composer before sending; multimodal tool-result handling varies across providers; every agent/provider configuration must register the MCP server.
   - *Verdict*: **Deferred to Phase 2** for non-Tivano agents and resolution callbacks.

3. **In-app Tivano plugin system**
   - *Pros*: Single binary from the user's perspective.
   - *Cons*: Tivano has no plugin runtime and is in maintenance mode where structural host refactors are out of bounds. Worse, running screen capture in-process would make Tivano itself request and hold the macOS Screen Recording TCC permission, broadening Tivano's privilege surface for a feature not every Tivano user needs.
   - *Verdict*: **Rejected**.

4. **Custom URL scheme (`tivano://…`)**
   - *Pros*: Easy to invoke via `NSWorkspace`.
   - *Cons*: One-way fire-and-forget with no acknowledgement or error reporting, no caller authentication (any web page or process can trigger URLs), and awkward/fragile passing of local file paths in query strings.
   - *Verdict*: **Rejected**.

5. **Watched inbox directory**
   - *Pros*: File-based decoupling.
   - *Cons*: Requires FSEvents/polling inside Tivano, has no synchronous acknowledgement or error channel back to Markode, and complicates lifecycle cleanup on partial writes or crashes.
   - *Verdict*: **Rejected**.

6. **`draftAppend` method on Tivano Local Control v1**
   - *Pros*: Reuses Tivano's existing owner-only `AF_UNIX` socket (`0700`/`0600` directories + `getpeereid` UID check), 4-byte length framing, and replay-protected `ControlTicket`; feature-detectable via `welcome.methods`; narrow blast radius (appends text and up to 8 image attachments to an open composer draft, never submits).
   - *Verdict*: **Chosen**.

## Decision

1. **Ship Markode as a standalone macOS app (`dev.tivano.Markode`)** signed with `Developer ID Application` (`5WF7HRPLRX`). Markode alone owns the Screen Recording TCC grant, global shortcut, menu-bar item, and optional floating button.
2. **Integrate with Tivano via a single narrow `draftAppend` command on Tivano Local Control v1**, specified in [docs/tivano-integration.md](../tivano-integration.md).
3. **Deliver the "plug-and-play" UX through auto-discovery rather than a plugin runtime**: Markode automatically probes running Tivano editions (`release` → `preview` → `dev`) over the standard socket path and uses `draftAppend` when advertised. Automatic clipboard fallback on Tivano unavailability was retired in [ADR 0006](0006-universal-paste-delivery.md) in favor of explicit manual copy (**Copy Draft** / **Show Images in Finder**) so errors never silently overwrite the user's clipboard. Later (Phase 3), Tivano's **Settings → Connections** page can display a companion card for Markode.

## Consequences

- **Positive**: Tivano's core stays small and avoids Screen Recording permissions; users always review text and attached images in Tivano's composer before sending; Tivano ships `draftAppend` on its local socket with zero setup required.
- **Negative / Trade-offs**: Shipping two apps means maintaining stable Developer ID signing on Markode so macOS preserves Screen Recording consent across updates.
- **Follow-up decision (2026-11-30)**: `draftAppend` is answered without Tivano's **Local control** switch, like the agent commands, and only on the local socket, never through Remote MCP (see [Decision: Local Control Switch Gate](../tivano-integration.md#decision-local-control-switch-gate)).
