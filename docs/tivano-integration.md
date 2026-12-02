# Tivano Integration (`draftAppend`)

**Status**: Implemented in Tivano Dev 3.1.4 (local `dev` branch), not yet in a Release or Preview build; Tivano's own reference is `docs/local-control.md` in the Tivano repository.

## Why a Draft Channel (Not Auto-Submit)

Markode stages visual UI feedback, but the user often wants to pick the right thread, check which screenshots were attached, or add a framing sentence ("keep the mobile breakpoint untouched") before spending an agent turn. Markode therefore targets Tivano's **composer draft** rather than `submit`: Tivano populates text and image attachments in the open chat, brings the composer into focus, and waits for the user to press send.

## Local Control v1 Transport Recap

Markode speaks Tivano's existing Local Control v1 protocol (`LocalControl.swift`):

- **Socket path**: `/private/tmp/tivano-control-<uid>/<edition>/control.sock`, where `<edition>` is `release`, `preview`, or `dev`.
- **Filesystem & peer checks**: Both `/private/tmp/tivano-control-<uid>` and `<edition>` must `lstat` as directories owned by `getuid()` with mode `0700` (`st_mode & 0o077 == 0`); `control.sock` must `lstat` as `S_IFSOCK` owned by `getuid()` with mode `0600`. Both peers verify `getpeereid` UID equality after `connect`/`accept`.
- **Framing**: 4-byte big-endian unsigned byte length followed by UTF-8 JSON payload. Zero-length frames and frames exceeding `1,048,576` bytes (1 MiB) are rejected.
- **Handshake**: Client sends a hello frame; Tivano replies with `welcome` containing `version`, `edition`, `instance` (`UUID`), `methods` (`[String]`), and size limits. Unknown fields must be ignored.
- **Request/Response**: One in-flight request per connection. Commands use Swift's synthesized enum encoding (`{"info":{}}`, `{"draftAppend":{"_0":{…}}}`). JSON keys are sorted lexicographically and dates use ISO 8601.
- **Write tickets**: Every mutating command carries `ControlTicket { id: UUID, instance: UUID, issuedAtMilliseconds: Int64 }`. Tivano rejects tickets whose `instance` does not match the running server or whose `id` is reused with a different payload; a ticket more than 30 s off Tivano's clock returns an operation with `state: "unknown"` without touching state; replaying the same ticket and payload returns the original receipt.

## Protocol Addition

### Swift Wire Types (Tivano Side)

```swift
struct ControlDraftAppend: Codable, Equatable, Sendable {
    var ticket: ControlTicket
    var threadID: UUID? = nil
    var text: String
    var attachments: [String]
    var source: String
    var activate: Bool? = nil
}
```

- `ControlCommand` adds `case draftAppend(ControlDraftAppend)` and `LocalControl.methods` includes `"draftAppend"`.
- `LocalControl.maxDraftAttachments = 8`; `ControlWelcome.maxDraftAttachments` (`Int?`) defaults to `LocalControl.maxDraftAttachments` (`8`). Older clients ignore unknown keys; Markode falls back to `8` when absent.
- `LocalControl.maxDraftAttachmentBytes = 26_214_400` (25 MiB per image).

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

**5a. Tivano → Client gate or ticket failure (top-level error)**

```json
{
  "error": {
    "code": "busy"
  },
  "id": "11111111-1111-1111-1111-111111111111"
}
```

**5b. Tivano → Client validation failure (operation outcome)**

```json
{
  "id": "11111111-1111-1111-1111-111111111111",
  "result": {
    "operation": {
      "_0": {
        "error": {
          "code": "notFound",
          "detail": "no_selected_thread"
        },
        "state": "failed",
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

**5c. Tivano → Client ticket more than 30 s off Tivano's clock (draft untouched)**

```json
{
  "id": "11111111-1111-1111-1111-111111111111",
  "result": {
    "operation": {
      "_0": {
        "state": "unknown",
        "ticket": {
          "id": "33333333-3333-3333-3333-333333333333",
          "instance": "22222222-2222-2222-2222-222222222222",
          "issuedAtMilliseconds": 1764494300000
        },
        "updatedAt": "2026-11-30T09:20:00Z"
      }
    }
  }
}
```

## Tivano-Side Behavior

1. **Target resolution**: Use `threadID` when provided, otherwise the chat currently selected in Tivano's front window (`notFound` when none is selected). Check it with `requireOrdinaryThread(_:app:requireReady: false)`, which answers `notFound`, `archived`, `unsupported` (helper, Hydra head or voice session), or `missingProject`. A draft does not need a ready workspace. While the user edits an already-sent message in the target chat, Tivano answers `busy` with detail `editing_message`.
2. **Text validation**: `text` after trimming must be non-empty, at most `maxText` UTF-8 bytes, and must **not** start with `"/"` (so external callers cannot stage slash commands). Violations return `bounds` or `invalidRequest`.
3. **Attachment validation**: Resolve symlinks first; every path must be an absolute path to an existing regular file whose UTType conforms to `public.image` and whose size is `≤ LocalControl.maxDraftAttachmentBytes` (`26,214,400` bytes / 25 MiB; `invalidRequest` / `bounds`). Images are taken all or nothing: when `attachments.count` exceeds the draft's free slots (`8` minus the attachments already in the composer), Tivano rejects with `bounds` and detail `attachment_room=<free slots>` without touching the draft. The free-slot room is checked before filesystem access and again after the copies land. Markode then plans the delivery once more with that budget, moving the other images to path references in the text. Trimming the tail silently would break the text's "attached images, in order" list.
4. **Draft mutation**: Tivano copies every image into its storage with `Storage.importSource`, off the main actor. If a copy fails (`invalidRequest` / `attachment_unreadable`), or the chat, its message-edit state, or its free slots changed meanwhile, Tivano removes the copies and fails without touching the draft. Otherwise it sets text (appending `"\n\n" + text` when the composer draft text is non-empty, or `text` when empty) and attachments in one assignment.
5. **Activation**: When `activate ?? true` is `true`, activation closes Settings, brings the main window forward, selects the chat, leaves the tokens page and the voice stage, and focuses the composer.
6. **Completion and outcomes**: Return `.operation(ControlOutcome)` with `state: "ended"` and the resolved `threadID`. Failures after the ticket is accepted are an operation with `state: "failed"` plus `error`. Gate and ticket failures are a top-level `error`. A stale ticket gives `state: "unknown"`. Replaying the same ticket and payload returns the original receipt without appending twice. Never submit a turn, never create threads, and never expose thread history.

## Decision: Local Control Switch Gate

Decided by Elijah on 2026-11-30: Tivano answers `draftAppend` whether or not the **Local control** switch in **Tivano Settings → Connections** is on, as it already does for its agent commands.

- **Why**: The socket is restricted to the same macOS user only via `0700`/`0600` permissions and `getpeereid`; `draftAppend` cannot read history, create chats, or send; every draft stays visible in the composer until the user presses send; and Markode users need no setup step.
- **Rejected**: Requiring the switch, which adds a setup step users would first meet as an error.
- **Still enforced**: Socket permissions and the peer-UID check, write-ticket freshness and dedup, every rule in [Tivano-Side Behavior](#tivano-side-behavior), and the draft-only effect.
- **Local socket only**: Tivano does not expose `draftAppend` as a Remote MCP tool, and a request from the `.remote` source is refused with `permission`, like agent commands.
- **Implementation**: The socket listens whenever the library is loaded, independent of the switch. In `AppControlService.handle(_:source:)`, the `.local` guard checks `request.command.worksWithoutLocalControlSwitch || app.settings.isExternalControlEnabled`. `ControlCommand.worksWithoutLocalControlSwitch` is `true` for `.agentModels`, `.agentRun`, and `.draftAppend`, kept separate from `isAgent` because the `.remote` branch relies on `isAgent` for its `permission` rule. `draftAppend` appears in `welcome.methods` either way, because `LocalControl.methods` is static.

Markode keeps its `disabled` message only as a fallback for Tivano builds that do not follow this decision.

## Tivano Implementation

Implemented in the Tivano repository across:

- `Tivano/Core/Models/LocalControl.swift` — added `ControlDraftAppend`, `ControlCommand.draftAppend`, `ControlCommand.worksWithoutLocalControlSwitch`, `"draftAppend"` in `LocalControl.methods`, `LocalControl.maxDraftAttachments`, `LocalControl.maxDraftAttachmentBytes`, and `maxDraftAttachments` on `ControlWelcome`.
- `Tivano/App/Control/AppControlService+Draft.swift` *(new)* — implemented target resolution, message-edit busy check, free-slot room checks, off-main-actor image copies via `Storage.importSource` with rollback on failure or concurrent draft changes, atomic text+attachment assignment, and window/composer activation.
- `Tivano/App/Control/AppControlService.swift` — wired `case .draftAppend`, admitted `worksWithoutLocalControlSwitch` in the `.local` gate, refused `.draftAppend` from `.remote` with `permission`, and updated service comments.
- `Tivano/App/Views/Composer/ComposerView.swift` — wired composer focus request handling when `draftAppend` activates the target chat.
- `Tivano/App/Control/LocalControlSettings.swift` plus its localization catalog entries — updated the off-state status copy (and its `zh-Hans` translation) to note that local apps can still add drafts.
- `docs/local-control.md` — documented `draftAppend` request/response shapes, limits, and error codes.
- `CHANGELOG.md` — recorded the `draftAppend` addition.
- Offline checks in `scripts/local_control_domain_checks.py`, `scripts/fixtures/local_control/Checks.swift`, and `scripts/fixtures/local_control/DomainHarness.swift`, registered in `scripts/verify.py`.

## Markode-Side Discovery, Fallback, and Error Mapping

- **Discovery order**: `release` → `preview` → `dev` (unless the user pins a specific edition in Markode Settings).
- **Connection lifecycle**: One short-lived `AF_UNIX` connection per delivery with a 10-second socket timeout.
- **Activation handoff**: Immediately before calling `appendDraft`, when `activateTivanoAfterSend` is enabled, Markode calls `NSApp.yieldActivation(toApplicationWithBundleIdentifier:)` for the target edition (`dev.tivano.Tivano`, `dev.tivano.Tivano.preview`, or `dev.tivano.Tivano.dev`), because macOS lets Tivano come to the front only when the currently active app yields activation to it.
- **Feature detection & fallback**: After handshake, Markode checks `welcome.supportsDraftAppend` (`methods.contains("draftAppend")`). On `TivanoClientError.notRunning` or `.unsupported`, Markode copies the prompt (with absolute image paths) to `NSPasteboard.general` so the user can paste immediately.
- **Outcome confirmation**: Markode checks `outcome.error` first, then `outcome.state == "failed"`, and finally requires `outcome.state == "ended"`; any other state (such as `"unknown"` on a ticket more than 30 s off Tivano's clock) throws `.rejected(TivanoFailure(code: "unconfirmed", detail: outcome.state))`. Items remain `.staged` on any failure.
- **Unused bundle cleanup**: When Tivano replies with `attachment_room=<n>` and Markode re-plans, or when `appendDraft` falls back to `exportAndCopyToClipboard` on `.notRunning` or `.unsupported` (each of which exports a fresh bundle), Markode deletes the unused `bundle.directory`. On `.rejected` or `.transport`, Markode keeps and returns the exported bundle so the tray can reveal it in Finder.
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
| `busy` with detail `editing_message` | Finish editing the sent message in Tivano first. |
| `busy` (any other detail) | Tivano is busy. Try again in a moment. |
| `missingProject` | This chat's project is missing in Tivano. Open another chat. |
| `unconfirmed` (Markode client check when `state != "ended"`) | Tivano didn't confirm the draft. Check the chat before sending again. |
| *(any other code)* | Tivano rejected the draft (`<code>`) |
