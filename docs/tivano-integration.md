# Tivano Integration (`draftAppend`)

**Status**: Shipped in Tivano on Local Control v1.

## Why a Draft Channel (Not Auto-Submit)

Markode stages visual UI feedback, and the user often wants to check the selected thread, review attached screenshots, or add framing instructions before spending an agent turn. Markode therefore targets Tivano's **composer draft** rather than `submit`: Tivano populates text and image attachments in the open chat, brings the composer into focus, and waits for the user to press send.

## Local Control v1 Transport Recap

Markode speaks Tivano's Local Control v1 protocol over a local Unix domain socket:

- **Socket path**: `/private/tmp/tivano-control-<uid>/<edition>/control.sock`, where `<edition>` is `release`, `preview`, or `dev`.
- **Filesystem & peer checks**: Both `/private/tmp/tivano-control-<uid>` and `<edition>` must `lstat` as directories owned by `getuid()` with mode `0700` (`st_mode & 0o077 == 0`); `control.sock` must `lstat` as `S_IFSOCK` owned by `getuid()` with mode `0600`. Both peers verify `getpeereid` UID equality after `connect`/`accept`.
- **Framing**: 4-byte big-endian unsigned byte length followed by UTF-8 JSON payload. Zero-length frames and frames exceeding `1,048,576` bytes (1 MiB) are rejected.
- **Handshake**: Client sends a hello frame; Tivano replies with `welcome` containing `version`, `edition`, `instance` (`UUID`), `methods` (`[String]`), and size limits. Unknown fields must be ignored.
- **Request/Response**: One in-flight request per connection. Commands use Swift's synthesized enum encoding (`{"info":{}}`, `{"draftAppend":{"_0":{…}}}`). JSON keys are sorted lexicographically and dates use ISO 8601.
- **Write tickets**: Every mutating command carries `ControlTicket { id: UUID, instance: UUID, issuedAtMilliseconds: Int64 }`. Tivano rejects tickets whose `instance` does not match the running server or whose `id` is reused with a different payload; a ticket more than 30 s off Tivano's clock returns an operation with `state: "unknown"` without touching state; replaying the same ticket and payload returns the original receipt.

## Protocol Contract

### Wire Payload Shape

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

- Supported servers advertise `"draftAppend"` in `welcome.methods`.
- `welcome.maxDraftAttachments` (`Int?`) defaults to `8`; Markode falls back to `8` when omitted.
- Maximum size per image attachment is `26,214,400` bytes (25 MiB).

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
        "text": "Please make this UI change. The number matches the blue box in the screenshots:\n#1 …",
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

## Server Behavior Contract

1. **Target resolution**: Uses `threadID` when provided, otherwise the chat currently selected in Tivano's front window (`notFound` when none is selected). The target must be an active regular chat; non-matching targets fail with `notFound`, `archived`, `unsupported` (helper, subagent, or voice session), or `missingProject`. A draft does not require a ready workspace. While the user edits an already-sent message in the target chat, Tivano answers `busy` with detail `editing_message`.
2. **Text validation**: `text` after trimming must be non-empty, at most `maxText` UTF-8 bytes, and must **not** start with `"/"` (so external callers cannot stage slash commands). Violations return `bounds` or `invalidRequest`.
3. **Attachment validation**: Symlinks are resolved first; every path must be an absolute path to an existing regular file whose UTType conforms to `public.image` and whose size is at most `26,214,400` bytes (25 MiB; `invalidRequest` / `bounds`). Images are accepted all or nothing: when `attachments.count` exceeds the draft's free slots (`maxDraftAttachments` minus attachments already in the composer), Tivano rejects with `bounds` and detail `attachment_room=<free slots>` without touching the draft. Free-slot room is verified before reading files and again after copying. Markode then re-plans once with that budget, moving remaining images to path references in `annotations.md`.
4. **Draft mutation**: Tivano copies every attached image into its own storage before mutating the draft. If any copy fails (`invalidRequest` / `attachment_unreadable`), or if the target chat, its message-edit state, or its free attachment slots changed meanwhile, Tivano removes the copied files and fails without touching the draft. Otherwise it updates the composer text (appending `"\n\n" + text` when existing draft text is non-empty, or `text` when empty) and attachments atomically.
5. **Activation**: When `activate ?? true` is `true`, Tivano brings its main window forward, selects the target chat, and focuses the composer.
6. **Completion and outcomes**: Returns an `operation` result with `state: "ended"` and the resolved `threadID`. Failures after accepting the ticket return an operation with `state: "failed"` plus `error`. Gate and ticket failures return a top-level `error`. A stale ticket returns `state: "unknown"` without modifying the draft. Replaying the same ticket and payload returns the original receipt without appending twice. `draftAppend` never submits a turn, never creates threads, and never exposes thread history.

## Decision: Local Control Switch Gate

Tivano answers `draftAppend` on the local socket whether or not the **Local control** switch in **Tivano Settings → Connections** is turned on:

- **Why**: The socket is restricted to the same macOS user via `0700`/`0600` filesystem permissions and `getpeereid`; `draftAppend` cannot read history, create chats, or send messages; every draft stays visible in the composer for review; and Markode works without manual socket setup.
- **Still enforced**: Directory/socket permissions and peer-UID verification, write-ticket freshness and replay deduplication, every validation rule in [Server Behavior Contract](#server-behavior-contract), and the draft-only boundary.
- **Local socket only**: `draftAppend` is never exposed over Remote MCP; remote requests are refused with `permission`.

Markode retains its `disabled` error message solely as a defensive fallback for older builds.

## Markode-Side Discovery, Confirmation, and Error Mapping

- **Discovery order**: `release` → `preview` → `dev` (unless overridden by a saved `tivanoTarget` preference).
- **Target confirmation**: Sending from the main window presents the target confirmation sheet showing Tivano's active window/conversation and re-verifies before sending that the frontmost context has not changed.
- **Connection lifecycle**: One short-lived `AF_UNIX` connection per delivery with a 10-second socket timeout.
- **Activation handoff**: Immediately before calling `appendDraft`, when activation is enabled, Markode calls `NSApp.yieldActivation(toApplicationWithBundleIdentifier:)` for the target edition (`dev.tivano.Tivano`, `dev.tivano.Tivano.preview`, or `dev.tivano.Tivano.dev`) so macOS permits Tivano to come forward.
- **Capability check & no silent clipboard fallback**: After handshake, Markode checks `welcome.supportsDraftAppend` (`methods.contains("draftAppend")`). On `TivanoClientError.notRunning` or `.unsupported`, Markode deletes any bundle exported for that attempt, leaves the marks `.staged`, and displays an error notice instead of overwriting the clipboard automatically (users can copy manually with **Copy Draft** or **Show Images in Finder**; see [ADR 0006](decisions/0006-universal-paste-delivery.md)).
- **Outcome confirmation**: Markode checks `outcome.error` first, then `outcome.state == "failed"`, and requires `outcome.state == "ended"` before marking items `.delivered`; any other state (such as `"unknown"` on a stale ticket) throws `.rejected(TivanoFailure(code: "unconfirmed", detail: outcome.state))` and leaves items `.staged`.
- **Bundle cleanup**: When Tivano replies with `attachment_room=<n>` and Markode re-plans, or when `appendDraft` fails with `.notRunning` or `.unsupported`, Markode deletes the unused `bundle.directory`. On `.rejected` or `.transport`, Markode keeps the exported bundle so the user can reveal it in Finder.
- **Rejected error mapping**:

| Error `code` | User-facing message in Markode |
| --- | --- |
| `notFound` | Open the chat you want in Tivano first. |
| `archived` | This chat is archived. Open an active chat in Tivano. |
| `unsupported` | Tivano can't add a draft to this chat. Open a regular chat. |
| `bounds` with detail `attachment_room=<n>` | *(No message: Markode re-plans once with `n` attachments and retries)* |
| `disabled` | Turn on Local control in Tivano Settings → Connections. *(fallback only)* |
| `bounds` (any other detail) | That is too much for one message. Send fewer items. |
| `invalidRequest` | Tivano couldn't read the images. |
| `busy` with detail `editing_message` | Finish editing the sent message in Tivano first. |
| `busy` (any other detail) | Tivano is busy. Try again in a moment. |
| `missingProject` | This chat's project is missing in Tivano. Open another chat. |
| `unconfirmed` (`state != "ended"`) | Tivano didn't confirm the draft. Check the chat before sending again. |
| *(any other code)* | Tivano refused the draft (`<code>`). |
