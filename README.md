# Markode

[简体中文](README.zh-CN.md)

Freeze your screen, mark UI issues with numbered blue boxes and notes, and hand them to your coding agent as a draft you review before sending.

Markode is a standalone macOS app (main window, Dock icon, and menu-bar item) built for reviewing interface work alongside an agent. Instead of taking one screenshot at a time and explaining where to look, you pause the display under your pointer, mark every issue into a local staging tray, and deliver selected marks together—overview screenshots, close-up crops, and structured context—without Markode ever pressing `Return` on your behalf.

<!-- Screenshot placeholder: frozen-screen marking overlay and main staging window -->

## Download and Install

- Download the latest signed and notarized `.dmg` from [GitHub Releases](https://github.com/elijah7x/markode/releases).
- Open the disk image and drag **Markode.app** into `/Applications`.
- **Requirements**: macOS 15.0 or later, **Apple silicon (`arm64`) only**.

Markode checks for updates across **Stable**, **Preview**, and **Beta** channels in **Settings → About**. Verified updates install in place and Markode reopens by itself.

## First Use

1. Launch **Markode** (only one instance runs at a time) and grant **Screen Recording** permission when prompted.
2. Start a capture with `⌃⌥M` (configurable in Settings), **New Capture** in the main window or menu-bar menu, or the optional floating button.
3. On the frozen screen, drag a box around a UI issue. Optionally add arrows (`⌘1`), rectangles (`⌘2`), or highlights (`⌘3`), or draw an opaque solid cover (`⌘4`, before saving the first mark) over private content. Type a short note and press `Return` to stage it, or `Esc` to exit capture.
4. In the main window's **Staged** view, select the marks to include, choose a target app, and click **Send**. Review the target window and conversation in the confirmation sheet, then confirm.
5. To hand off marks manually to any app or terminal, use **Copy Draft** or **Show Images in Finder**.

## Agents

- **Tivano**: Supported through Tivano's native local draft channel. Markode appends the draft text and up to 8 image attachments directly to the selected chat in Tivano without using the clipboard or requiring Accessibility access.
- **Other desktop apps (designed to work, not yet verified)**: **Cursor**, **Claude**, **ChatGPT**, **Codex**, **Antigravity**, **Windsurf**, **Zed**, and **VS Code**. After you confirm the target window in the confirmation sheet, Markode pastes the images and draft text at the cursor via `⌘V` and never presses `Return`. Marks count as delivered only when the paste could be confirmed.
- **Terminals**: Terminal emulators are **not supported** as automatic delivery targets, because pasted line breaks can run immediately as commands where bracketed paste is missing. For CLI agents in a terminal, use **Copy Draft** or **Show Images in Finder** and paste manually.

## Permissions

- **Screen Recording** *(required)*: Used only when you start a capture, to grab a still image of the display under the pointer and match a mark to the window underneath it. Markode never records video or audio.
- **Accessibility** *(optional)*: Not required for Tivano or for manual copy actions. Required only to read the target app's active window, conversation title, and focused input field for the confirmation sheet, and to send `⌘V` when pasting a draft into another desktop app.

## Privacy in Short

- **No telemetry**: No analytics, crash reporting, usage tracking, or device identifiers.
- **Strictly local captures**: Screenshots, crops, on-device text recognition (run only on the marked area), and exported copies stay on your Mac until you deliver or copy them.
- **Minimized context**: Solid covers permanently overwrite covered pixels before saving, and titles of other windows on screen are not stored.
- **Clean deletion**: Deleting a mark also deletes any exported copies that contain it.
- **Update checks only**: Outbound network traffic is limited to anonymous read-only update checks and notarized DMG downloads in signed Release builds (configurable in **Settings → About**).

See [PRIVACY.md](PRIVACY.md) for the full privacy statement.

## Data Location and Uninstalling

- **Local data** (staging pool, session frames, crops, exported copies, and staged updates): `~/Library/Application Support/Markode/`
- **Preferences**: `~/Library/Preferences/dev.tivano.Markode.plist`

To uninstall Markode:

1. Quit Markode.
2. Move `/Applications/Markode.app` to the Trash.
3. Delete `~/Library/Application Support/Markode/` and `~/Library/Preferences/dev.tivano.Markode.plist`.
4. Optionally remove Markode from **System Settings → Privacy & Security → Screen & System Audio Recording** and **Accessibility**.

## Building from Source

Requirements: macOS 15.0 or later on Apple silicon, Xcode with the Swift 6 toolchain, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

Run unit tests, generate the Xcode project, and build Debug offline (without launching the app):

```sh
zsh scripts/verify.sh CODE_SIGNING_ALLOWED=NO
```

Generate and open the project in Xcode:

```sh
xcodegen generate && open Markode.xcodeproj
```

Unsigned or ad-hoc local builds disable in-app updates and may re-prompt for Screen Recording permission across rebuilds. For architecture and protocol details, see [docs/architecture.md](docs/architecture.md), [docs/tivano-integration.md](docs/tivano-integration.md), and [CHANGELOG.md](CHANGELOG.md).

## Feedback

- Bug reports and feature requests: [GitHub Issues](https://github.com/elijah7x/markode/issues) or [desk@hushwood.io](mailto:desk@hushwood.io)
- Private security reports: [desk@hushwood.io](mailto:desk@hushwood.io) (see [SECURITY.md](SECURITY.md))

## License

Markode is licensed under [MITNC-1.0](LICENSE).
