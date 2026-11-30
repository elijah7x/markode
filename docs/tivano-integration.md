# Tivano Integration (`draftAppend` Proposal)

## Why a Draft Channel (Not Auto-Submit)

Markode stages visual UI feedback, but the user often wants to pick the right thread, check which screenshots were attached, or add a framing sentence ("keep the mobile breakpoint untouched") before spending an agent turn. Markode therefore targets Tivano's **composer draft** rather than `submit`: Tivano populates text and image attachments in the open chat, brings the composer into focus, and waits for the user to press send.

## Local Control v1 Transport Recap

Markode speaks Tivano's existing Local Control v1 protocol (`LocalControl.swift`):

- **Socket path**: `/private/tmp/tivano-control-<uid>/<edition>/control.sock`, where `<edition>` is `release`, `preview`, or `dev`.
- **Filesystem & peer checks**: Both `/private/tmp/tivano-control-<uid>` and `<edition>` must `lstat` as directories owned by `getuid()` with mode `0700` (`st_mode & 0o077 == 0`); `control.sock` must `lstat` as `S_IFSOCK` owned by `getuid()` with mode `0600`. Both peers verify `getpeereid` UID equality after `connect`/`accept`.
- **Framing**: 4-byte big-endian unsigned byte length followed by UTF-8 JSON payload. Zero-length frames and frames exceeding `1,048,576` bytes (1 MiB) are rejected.
- **Handshake**: Client sends a hello frame; Tivano replies with `welcome` containing `version`, `edition`, `instance` (`UUID`), `methods` (`[String]`), and size limits. Unknown fields must be ignored.
- **Request/Response**: One in-flight request per connection. Commands use Swift's synthesized enum encoding (`{"info":{}}`, `{"draftAppend":{"_0":{…}}}`). JSON keys are sorted lexicographically and dates use ISO 8601.
- **Write tickets**: Every mutating command carries `ControlTicket { id: UUID, instance: UUID, issuedAtMilliseconds: Int64 }`. Tivano rejects tickets whose `instance` does not match the running server, whose timestamp is more than 30 s off Tivano's clock, or whose `id` was already processed.

## Proposed Protocol Addition

### Swift Wire Types (Tivano Side)

```swift
public struct ControlDraftAppend: Codable, Equatable, Sendable {
    public var ticket: ControlTicket
    public var threadID: UUID?
    public var text: String
    public var attachments: [String]
    public var source: String
    public var activate: Bool?
}
```

- Add `case draftAppend(ControlDraftAppend)` to `ControlCommand`.
- Append `"draftAppend"` to `LocalControl.methods`.
- Add optional additive field `maxDraftAttachments: Int?` (value `8`) to `ControlWelcome`. Older clients ignore unknown keys; Markode falls back to `8` when absent.

### Wire JSON Examples

**1. Client → Tivano hello**

```json
{"edition":"release","version":1}
```

**2. Tivano → Client welcome (excerpt)**

```json
{
  "result": {
    "welcome": {
      "_0": {
        "edition": "release",
        "instance": "22222222-2222-2222-2222-222222222222",
        "maxDraftAttachments": 8,
        "maxFrame": 1048576,
        "maxText": 65536,
        "methods": ["info", "providers", "projects", "threads", "thread", "history", "create", "branch", "submit", "interrupt", "operation", "settingsGet", "settingsSet", "agentModels", "agentRun", "draftAppend"],
        "version": 1
      }
    }
  }
}
```

**3. Client → Tivano `draftAppend` request** (`threadID` omitted when targeting the active chat)

```json
{
  "command": {
    "draftAppend": {
      "_0": {
        "activate": true,
        "attachments": [
          "/Users/alice/Library/Application Support/Markode/bundles/20261130-172000-a1b2c3/overview-1.png",
          "/Users/alice/Library/Application Support/Markode/bundles/20261130-172000-a1b2c3/crop-1.png"
        ],
        "source": "Markode",
        "text": "Please make this UI change. The number matches the numbered red box in the screenshots.\n\n…",
        "ticket": {
          "id": "33333333-3333-3333-3333-333333333333",
          "instance": "22222222-2222-2222-2222-222222222222",
          "issuedAtMilliseconds": 1764494400000
        }
      }
    }
  },
  "id": "11111111-1111-1111-1111-111111111111",
  "instance": "22222222-2222-2222-2222-222222222222"
}
```

**4. Tivano → Client success response**

```json
{
  "id": "11111111-1111-1111-1111-111111111111",
  "result": {
    "operation": {
      "_0": {
        "state": "ended",
        "threadID": "44444444-4444-4444-4444-444444444444",
        "ticket": {
          "id": "33333333-3333-3333-3333-333333333333",
          "instance": "22222222-2222-2222-2222-222222222222",
          "issuedAtMilliseconds": 1764494400000
        },
        "updatedAt": "2026-11-30T09:20:00Z"
      }
    }
  }
}
```

**5. Tivano → Client error response**

```json
{
  "error": {
    "code": "notFound",
    "detail": "no_selected_thread"
  },
  "id": "11111111-1111-1111-1111-111111111111"
}
```

## Tivano-Side Behavior

1. **Target resolution**: Use `threadID` when provided, otherwise the chat currently selected in Tivano's front window (`notFound` when none is selected). Check it with the existing `requireOrdinaryThread(_:app:requireReady: false)`, which answers `notFound`, `archived`, `unsupported` (helper, Hydra head or voice session) or `missingProject`. A draft does not need a ready workspace.
2. **Text validation**: `text` after trimming must be non-empty, at most `maxText` UTF-8 bytes, and must **not** start with `"/"` (so external callers cannot stage slash commands). Violations return `bounds` or `invalidRequest`.
3. **Attachment validation**: Resolve symlinks first; every path must be an absolute path to an existing regular file whose UTType conforms to `public.image` and whose size is `≤ 25 MB` (`invalidRequest` / `bounds`). Images are taken all or nothing: when `attachments.count` exceeds the draft's free slots (8 minus the attachments already in the composer), reject with `bounds` and detail `attachment_room=<free slots>` without touching the draft. Markode then plans the delivery once more with that budget, moving the other images to path references in the text. Trimming the tail silently would break the text's "attached images, in order" list.
4. **Draft mutation**:
   - If the target composer draft text is non-empty, append `"\n\n" + text`; otherwise set `text`.
   - Import the images through the composer's existing `Storage.attach` path so Tivano copies them into its own managed storage (after the room check above, its 8-slot trim only matters if the user attaches files in the same instant).
5. **Activation**: When `activate ?? true` is `true`, select the target chat, bring its Tivano window to the front, and focus the composer input.
6. **Completion**: Return `.operation(ControlOutcome)` with `state: "ended"` and the resolved `threadID`. Never submit a turn, never create threads, and never expose thread history.

## Decision: Local Control Switch Gate

Decided by Elijah on 2026-11-30: Tivano answers `draftAppend` whether or not the **Local control** switch in **Tivano Settings → Connections** is on, as it already does for its agent commands.

- **Why**: The socket is restricted to the same macOS user only via `0700`/`0600` permissions and `getpeereid`; `draftAppend` cannot read history, create chats, or send; every draft stays visible in the composer until the user presses send; and Markode users need no setup step.
- **Rejected**: Requiring the switch, which adds a setup step users would first meet as an error.
- **Still enforced**: Socket permissions and the peer-UID check, write-ticket freshness and dedup, every rule in [Tivano-Side Behavior](#tivano-side-behavior), and the draft-only effect.
- **Local socket only**: Tivano does not expose `draftAppend` as a Remote MCP tool, and a request from the `.remote` source is refused with `permission`, like agent commands.
- **Implementation**: The socket listens whenever the library is loaded, independent of the switch. In `AppControlService.handle(_:source:)`, the `.local` guard (`guard listening, request.command.isAgent || app.settings.isExternalControlEnabled else { throw ControlFailure(code: .disabled) }`) must also admit `.draftAppend`. Add a separate `ControlCommand` property for the commands answered without the switch (`true` for `.agentModels`, `.agentRun`, and `.draftAppend`) instead of widening `isAgent`, because the `.remote` branch relies on `isAgent` for its `permission` rule. `draftAppend` appears in `welcome.methods` either way, because `LocalControl.methods` is static.

Markode keeps its `disabled` message only as a fallback for Tivano builds that do not follow this decision.

## Tivano Files to Touch (in the Tivano Repository)

- `Tivano/Core/Models/LocalControl.swift` — add `ControlDraftAppend`, `ControlCommand.draftAppend`, the `ControlCommand` property for commands answered without the Local control switch (`true` for `.agentModels`, `.agentRun`, and `.draftAppend`), `"draftAppend"` in `LocalControl.methods`, and `maxDraftAttachments` on `ControlWelcome`.
- `Tivano/App/Control/AppControlService+Draft.swift` *(new file)* — target lookup, symlink/image/size/slash validation, draft text concatenation, `Storage.attach` import, and window/composer activation (kept in a separate extension so hotspot files do not grow).
- `Tivano/App/Control/AppControlService.swift` — wire `case .draftAppend` in `AppControlService.handle(_:source:)`, admit it in the `.local` switch guard, refuse it from `.remote` with `permission`, and update the type comment that says only agent bridge commands work by default.
- `Tivano/App/Control/LocalControlSettings.swift` — update the off-state status line (`"Off. Only the agent command is available."`) to also say that local apps can still add drafts (a new English key with a `zh-Hans` entry).
- `docs/local-control.md` — document `draftAppend` request/response and limits.
- `CHANGELOG.md` — add `[Unreleased]` entry.
- Localization catalog — `zh-Hans` translations for any new user-visible toast or label.
- `scripts/local_control_checks.py`, `scripts/local_control_domain_checks.py`, and `scripts/fixtures/local_control/` (registered in `scripts/verify.py`) — add offline checks and fixtures covering `draftAppend` request encoding, validation, `attachment_room`, and the switch-off and `.remote`-source gate.

## Markode-Side Discovery, Fallback, and Error Mapping

- **Discovery order**: `release` → `preview` → `dev` (unless the user pins a specific edition in Markode Settings).
- **Connection lifecycle**: One short-lived `AF_UNIX` connection per delivery with a 10-second socket timeout.
- **Feature detection & fallback**: After handshake, Markode checks `welcome.supportsDraftAppend` (`methods.contains("draftAppend")`). On `TivanoClientError.notRunning` or `.unsupported`, Markode copies the prompt (with absolute image paths) to `NSPasteboard.general` so the user can paste immediately.
- **Rejected error mapping**:

| Error `code` | User-facing message in Markode |
| --- | --- |
| `notFound` | Open the chat you want in Tivano first |
| `archived` | This chat is archived. Open an active chat in Tivano |
| `unsupported` | Tivano can't add a draft to this chat. Open a regular chat |
| `bounds` with detail `attachment_room=<n>` | No message: Markode re-plans once with `n` attachments and sends again |
| `disabled` | Turn on Local control in Tivano Settings → Connections (fallback only; see Decision: Local Control Switch Gate) |
| `bounds` (any other detail) | Too much for one message, send fewer items |
| `invalidRequest` | Tivano could not read the images |
| *(any other code)* | Tivano rejected the draft (`<code>`) |
