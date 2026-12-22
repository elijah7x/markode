# Privacy Policy

Markode is a local-first macOS tool. It has **no telemetry**, no analytics, no crash reporting, no accounts, and no device identifiers.

## What Is Stored and Where

Markode stores all working data locally on your Mac in two standard locations:

1. **Application Support (`~/Library/Application Support/Markode/`)**
   - `pool.json`: Metadata for saved marks and their capture sessions, including mark numbers, timestamps, pixel coordinates, your notes, optional vector annotations (arrows, rectangles, highlights), on-device Vision text recognition results (**run only on the marked area**, never the rest of the screen), and the app name, bundle identifier, bounds, and title of the window under the mark. **Titles of other windows on screen are not stored.**
   - `sessions/<UUID>/frame.png`: The frozen display screenshot for a capture session. Any solid covers you draw before saving permanently overwrite those pixels before the image is written to disk; covered content never reaches stored files or text recognition.
   - `fragments/<UUID>/crop.png`: The close-up crop for an individual mark.
   - `bundles/<timestamp-id>/`: Exported copies created when you deliver or copy a draft (`overview-*.png`, `crop-*.png`, optional `crop-*.raw.png` and `sheet-*.png`, `prompt.md`, `annotations.md`, and `manifest.json`).
   - `Updates/`: Temporary download and verification staging folder for in-app updates.

2. **Preferences (`~/Library/Preferences/dev.tivano.Markode.plist`)**
   - Global shortcut and floating-button settings, selected delivery target, draft language, workspace layout, auto-discard period, update channel (`Stable`, `Preview`, or `Beta`), automatic update toggle, and the timestamp of the last update check.

### Deletion and Retention

- **Deleting a mark**: Removes its `crop.png`, deletes the session's `frame.png` once no marks remain in that session, and **also deletes any exported copies (`bundles/…`) that contain that mark**.
- **Auto-discard**: Configurable in **Settings → Storage** to **1 Day**, **3 Days**, **7 Days** (the default on fresh installs), or **Never**. Pruning deletes older staged marks, delivered marks, and exported copies.
- **Delete Exported Copies**: Immediately deletes every folder under `bundles/`.

## What Goes to the Target App

Captured images and notes never leave `~/Library/Application Support/Markode/` unless you explicitly deliver or copy selected marks:

- **Tivano**: Markode connects to Tivano's owner-only local Unix socket (`/private/tmp/tivano-control-<uid>/<edition>/control.sock`, restricted to your macOS user ID) and passes the short draft text (which includes the local path to `annotations.md`) together with file paths for up to 8 exported screenshots. Tivano imports those screenshots into the open chat's composer draft. Markode never sends the message.
- **Other desktop apps**: After you inspect and confirm the target window in the confirmation sheet, Markode pastes up to 8 exported image file URLs and the draft text (including the local path to `annotations.md`) at the cursor using `⌘V`. Markode never presses `Return`, and terminal emulators are excluded as targets.
- **Manual copy (`Copy Draft`, `Copy Text`, `Show Images in Finder`)**: Copies only the draft or mark text you requested, or reveals the exported image files in Finder for you to drag by hand.

Once you press send inside a coding agent, that agent (and any AI provider it connects to) handles the text and images under its own privacy policy.

## Temporary Clipboard Use

- **Tivano native delivery** does not read or modify the macOS clipboard (`NSPasteboard.general`).
- **Confirmed paste into another desktop app** temporarily uses `NSPasteboard.general` to paste image file URLs and draft text via `⌘V`. Immediately before writing to the pasteboard, Markode snapshots your current clipboard items in memory and restores them shortly after the paste finishes (or immediately if focus verification fails), provided nothing else modified the clipboard in the meantime. The snapshot lives only in memory for under a second and is never written to disk.
- **Manual copy actions** (`Copy Draft`, `Copy & Open`, `Copy Text`, or fallback copy when an editable chat input cannot be confirmed) intentionally leave the copied draft text on the clipboard so you can paste it yourself.

## What Accessibility Reads

Accessibility permission is optional and is never used for screen capture, Tivano native drafts, or manual copy actions.

When Accessibility is granted and you open the confirmation sheet or confirm a paste into another desktop app, Markode queries macOS Accessibility (`AXUIElement`) **only against the selected target app**:

- The focused or main window's existence, position, size, and title, so you can confirm which window will receive the paste.
- Top-of-window header headings or selected tab labels to show the active conversation title (explicitly skipping sidebars, lists, tables, menus, and scrollable message history).
- The focused UI element's role, subrole, and placeholder/description/title to verify that an editable composer input (and not a search field) has focus before sending `⌘V`.
- The text in that focused composer input, immediately before and after the paste, only to confirm that the draft arrived. It is compared in memory and never stored.

Browser-based apps expose this information only on request, so Markode turns on their accessibility tree while the confirmation sheet or paste is active and turns it off again afterwards.

Markode never reads chat message bodies or documents via Accessibility, never installs a keystroke listener, and never writes Accessibility data from target apps to disk.

## Update Checks

In Developer ID-signed Release builds, Markode checks for updates shortly after launch and periodically while running (unless turned off in **Settings → About**), or when you click **Check for updates**.

Each check sends anonymous, read-only HTTPS `GET` requests (using an ephemeral session with no cookies or credentials) to **four addresses at the same time**:

1. `https://elijah.ac.cn/markode/updates.json`
2. `https://elijah7x.github.io/markode/updates.json`
3. `https://raw.githubusercontent.com/elijah7x/markode/gh-pages/updates.json`
4. `https://api.github.com/repos/elijah7x/markode/releases?per_page=50`

**What these servers see**: your **IP address**, standard HTTPS request headers, and your **installed app version** in the `User-Agent` header (`Markode/<version>`). Markode does not send a device identifier, capture data, or your selected update channel (`Stable`, `Preview`, or `Beta`)—all four sources are queried identically and filtered locally on your Mac.

When downloading an update DMG, the release host (`elijah.ac.cn` or GitHub) likewise sees your IP address and standard HTTPS download headers.

## Contact

Questions about privacy can be sent to [desk@hushwood.io](mailto:desk@hushwood.io).
