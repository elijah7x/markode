# Architecture

## Pipeline Overview

```text
  [Hotkey ⌃⌥M]   [Menu Bar Item]   [Floating Button]   [New Capture]
         \              |                  |                /
          v             v                  v               v
        +-----------------------------------------------------+
        |           ScreenCapturer + WindowSnapshot           |  (ScreenCaptureKit + CGWindowList)
        +-----------------------------------------------------+
                                  |
                                  v
        +-----------------------------------------------------+
        |             Full-screen Overlay Window              |  (frozen frame; blue boxes, annotations,
        |                                                     |   solid covers, notes, marked-area OCR)
        +-----------------------------------------------------+
                                  |
                                  v
        +-----------------------------------------------------+
        |                FragmentStore (actor)                |  (pool.json + frame.png + crop.png)
        +-----------------------------------------------------+
                                  |
                                  v
        +-----------------------------------------------------+
        |        Main Window (Staged / Delivered views)       |  (day-grouped grid/list, edit notes, delete)
        +-----------------------------------------------------+
                                  |
                                  v
        +-----------------------------------------------------+
        |             DeliveryPlan + BundleExporter           |  (overview-k.png, crop-n.png, sheet-s.png,
        |                                                     |   prompt.md, annotations.md, manifest.json)
        +-----------------------------------------------------+
               /                      |                      \
              v                       v                       v
  +----------------------+  +--------------------+  +-----------------------+
  |     TivanoClient     |  |  TargetInspector   |  |   Copy Draft / Copy   |
  |   (AF_UNIX socket    |  | + Confirm Sheet +  |  |  Text / Show Images   |
  |     draftAppend)     |  |  UniversalPaster   |  |       in Finder       |
  +----------------------+  +--------------------+  +-----------------------+
```

## Module Breakdown

| Layer | Target | Responsibilities | Allowed Frameworks |
| --- | --- | --- | --- |
| Core | `MarkodeCore` (`Packages/MarkodeCore`) | Pixel geometry & 3×3 region hints (`Geometry`), session, fragment & annotation models (`CaptureSession`, `Fragment`), non-terminal delivery targets & window-context normalization (`DeliveryTarget`), atomic persistence, cascade bundle cleanup & retention pruning (`FragmentStore`), PNG I/O, solid-cover redaction, clean/annotated cropping, numbered blue-box overview & contact-sheet rendering (`ImageRendering`), attachment budgeting & contact-sheet packing (`DeliveryPlan`), `zh-Hans`/`en` prompt formatting (`PromptComposer`), bundle export (`BundleExporter`), Tivano Local Control wire framing, `AF_UNIX` socket validation, and client (`TivanoWire`, `TivanoSocket`, `TivanoClient`) | `Foundation`, `CoreGraphics`, `ImageIO`, `CoreText`, `UniformTypeIdentifiers`, `Darwin` |
| Updates | `AppUpdateKit` (`Packages/AppUpdateKit`) | Shared update channels & SemVer pre-release comparison, concurrent `updates.json` & GitHub Releases parsing (`UpdateFeed`), bilingual release-note digestion (`ReleaseNotesDigest`), periodic/manual checker (`UpdateChecker`), fail-closed DMG download, verification & atomic bundle installer (`UpdateDownloader`, `AppBundleInstaller`, `AppUpdater`), plus release CLI (`CLI/update_kit.py`); see [Packages/AppUpdateKit/README.md](../Packages/AppUpdateKit/README.md) | `Foundation`, `AppKit`, `CoreGraphics`, `CryptoKit`, `Observation`, `Security`, `Synchronization` |
| App | `Markode` (`Markode/`) | Single-instance app lifecycle & preferences (`App/`), main window with **Staged**/**Delivered** segmented header, day-grouped grid/list workspace, and confirmation sheet (`Main/`, hosted by `Tray/TrayController`), display freeze frame, window bounds snapshot, marked-area Vision OCR & full-screen annotation overlay (`Capture/`), Carbon global shortcut, menu-bar status item & optional floating trigger (`Entry/`), target discovery, Accessibility window/input inspection, Tivano socket delivery, universal paste into desktop apps, and manual copy/Finder handoff (`Delivery/`), permission companion (`Support/`), Markode update configuration, developer-tools installer probe, localized state/error copy & channel display (`Updates/`), settings UI (`Settings/`) | `MarkodeCore`, `AppUpdateKit`, `AppKit`, `SwiftUI`, `ScreenCaptureKit`, `Vision`, `Carbon`, `ApplicationServices`, `Security` |

`Markode` depends on `MarkodeCore` and `AppUpdateKit`; `MarkodeCore` remains zero-dependency with no knowledge of the UI layer.

## Data Flows

### 1. Capture and Staging

1. Only a single instance of `Markode` runs at a time. An enabled entry point (`⌃⌥M`, **New Capture**, menu-bar item, or floating button) triggers capture for the display currently under the pointer.
2. `WindowSnapshot` reads on-screen layer-0 window geometry via `CGWindowListCopyWindowInfo` (front-to-back) and converts bounds into display frame pixels so each mark can be matched to the window underneath it; **titles of other windows on screen are not stored**. `ScreenCapturer` grabs a still `CGImage` of that display via `ScreenCaptureKit` (excluding Markode's own process).
3. `OverlayController` covers the display with a borderless window showing the frozen frame so hover states and transient popovers remain visible while marking. Solid covers drawn before saving the first mark permanently overwrite covered pixels in the frozen frame so covered content never reaches stored `frame.png`, crops, OCR, or exported bundles.
4. When the user drags a box, optionally adds vector annotations (`arrow`, `rect`, `highlight`), types a note, and presses `Return`:
   - `ImageRendering.annotatedCrop` extracts a padded close-up from the frozen frame with any fragment annotations drawn on top (delegating to clean `ImageRendering.crop` when unannotated); `CaptureSession.window(containing:)` and `RegionHint.locate(_:in:)` resolve the matched window and 3×3 region metadata.
   - `FragmentStore.addFragment(in:framePNG:...)` stores the session (including any pre-commit solid covers burned into `frame.png`) together with its first fragment in a single actor turn, assigns a monotonically increasing `#number`, writes `crop.png`, and atomically updates `pool.json`; saving does not wait for OCR.
   - Afterwards a background task runs on-device Vision OCR **only on the marked area** (up to 8 lines, `zh-Hans` and `en-US`) and fills `nearbyText` via `FragmentStore.updateNearbyText(_:lines:)`. `TextRecognizer.warmUp()` preloads the Vision models at launch.
5. Pressing `Esc` closes the overlay; committed fragments persist across restarts.

### 2. Delivery

1. In the main window (**Staged** / **Delivered** segmented views), the user selects marks and either:
   - chooses a target (**Tivano** or a running non-terminal desktop app; terminal emulators are excluded, see [ADR 0006](decisions/0006-universal-paste-delivery.md)) and clicks **Send** to open the target confirmation sheet, or
   - copies/reveals artifacts manually with **Copy Draft**, **Show Images in Finder**, or per-card **Copy Text**.
2. `DeliveryPlan.make(fragments:sessions:attachmentBudget:)` orders items by `(session.createdAt, fragment.createdAt, fragment.number)`, assigns delivery-local numbers `1…n`, builds one overview per used session (`overview-<k>.png`) plus one close-up per item (`crop-<n>.png`), and assigns attachment slots to overviews first and crops second (`attachmentBudget = 8` for Tivano and desktop app paste targets, `0` for plain-text draft copy). When overviews and close-ups exceed the budget but at least one slot remains after the overviews, the plan keeps as many individual close-ups as possible and packs the rest, in order, onto contact sheets (`sheet-<s>.png`, at most `DeliveryPlan.maxCropsPerSheet = 6` close-ups each). Close-ups not attached on their own stay in the bundle and are listed by path in `annotations.md`.
3. `BundleExporter.export(_:store:language:now:)` creates a unique bundle folder, renders downscaled annotated overviews (`maxLongSide = 2560`) with fragment annotations underneath numbered **blue** boxes and pill badges, copies close-up crops (and for annotated items also writes an unannotated `crop-<n>.raw.png` beside `crop-<n>.png` without consuming an attachment slot), renders contact sheets (`maxLongSide = 2560`), writes full per-item context (`PromptComposer.compose`: window, region, marked-area OCR text, attached image order, and all image paths) to `annotations.md`, writes the concise composer draft (`PromptComposer.composeDraft`: header, one `#n note` block per item, and the path of `annotations.md`) to `prompt.md`, and writes `manifest.json` (`markode.bundle/1`). On any error after directory creation, the incomplete bundle folder is deleted.
4. Before sending to a target app, the confirmation sheet displays `TargetInspector`'s live snapshot of the target app's frontmost window (plus active conversation title and focused input hint when Accessibility is granted). On confirmation, Markode re-checks that the target window and conversation have not changed:
   - **Tivano**: `DeliveryCoordinator` connects via `TivanoClient` over `AF_UNIX` ([docs/tivano-integration.md](tivano-integration.md)), yields activation, sends `draftAppend` with `promptText` and `attachmentURLs`, and marks the items `.delivered` **only** when Tivano replies `state: "ended"`. A `bounds` / `attachment_room=<n>` rejection re-plans once with budget `n` and deletes the rejected bundle. If Tivano is not running or does not advertise `draftAppend`, Markode deletes any exported bundle, leaves items `.staged`, and shows an error notice (never silently overwriting the clipboard).
   - **Other desktop apps**: Requires Accessibility permission (when absent, the confirmation sheet offers **Copy & Open** or **Grant Access**). `AccessibilityTree` temporarily asks Chromium-based targets to expose their accessibility tree; `UniversalPaster` activates the target app, verifies that an editable composer control (not a search field) has focus, snapshots `NSPasteboard.general` in memory, pastes image URLs and `promptText` via `⌘V` **without ever pressing `Return`**, and restores the previous clipboard snapshot if unchanged. Items count as `.delivered` **only when the paste could be confirmed**; manual copy actions (**Copy Draft**, **Copy & Open**, **Show Images in Finder**) and unconfirmed-input fallbacks leave items `.staged`.
5. At launch, hourly while running, after capture or delivery finishes, and when the setting changes, `AppModel.applyRetention()` runs **Auto-discard**, pruning staged marks, delivered marks, and exported bundles older than the configured period (1 day, 3 days, 7 days by default on fresh installs, or never; deferred while marking or sending).

### 3. In-App Updates

The native zero-dependency updater uses the locally synced `AppUpdateKit` package while keeping Markode-specific configuration and localized UI copy in `Markode/Updates/` (see [Packages/AppUpdateKit/README.md](../Packages/AppUpdateKit/README.md) and [ADR 0004](decisions/0004-native-update-channels-and-multi-channel-distribution.md)):

- **`Packages/AppUpdateKit/`**: Cumulative update channels (`Stable`, `Preview`, `Beta`), SemVer + pre-release ordering, concurrent fetching across static `updates.json` mirrors and the GitHub Releases API (`UpdateChecker`, `UpdateFeed`), bilingual release-note extraction (`ReleaseNotesDigest`), and fail-closed `AppUpdater` / `UpdateDownloader` / `AppBundleInstaller` (HTTPS allowlisted download, SHA-256 verification, read-only mount, `SecStaticCode` designated-requirement signature validation, `spctl` Gatekeeper assessment, and atomic bundle replacement).
- **`Markode/Updates/`**: `MarkodeUpdates` wires `UpdateConfiguration` (`dev.tivano.Markode`, team `5WF7HRPLRX`, `MarkodeReleaseVersion`, the three static `updates.json` mirrors + GitHub Releases API, `markode.*` defaults keys, and `FragmentStore.defaultRoot()/Updates` staging root), and maps states and `UpdateError` cases to localized strings. Installation uses only programs that ship with macOS, so it works on Macs without Apple's developer tools.
- All three channels share `dev.tivano.Markode` so updates and channel switches preserve macOS Screen Recording and Accessibility TCC consent and local tray data. Update checks run only in Developer ID-signed Release builds.

## Store Layout

Root directory: `~/Library/Application Support/Markode/`

```text
~/Library/Application Support/Markode/
  pool.json                                   # schema 1: sessions, fragments, nextNumber (atomic write)
  pool.corrupt-<unix-seconds>.json            # preserved automatically if pool.json fails to decode
  sessions/<SESSION-UUID>/frame.png           # frozen display frame (with any pre-commit solid covers burned in)
  fragments/<FRAGMENT-UUID>/crop.png          # padded close-up for one fragment (annotated when marked)
  bundles/<yyyyMMdd-HHmmss-xxxxxx>/           # exported copy created per delivery or draft copy
    manifest.json                             # schema "markode.bundle/1"
    prompt.md                                 # short draft text that was sent or copied
    annotations.md                            # full details the draft points to
    overview-1.png …                          # downscaled frames with annotations and numbered blue boxes
    crop-1.png …                              # close-ups matching delivery numbers 1…n (annotated when marked)
    crop-1.raw.png …                          # optional unannotated close-ups for annotated items (not attached)
    sheet-1.png …                             # contact sheets, only when close-ups exceed the attachment budget
  Updates/                                    # temporary download and verification staging for AppUpdateKit
```

Deleting marks removes `fragments/<id>/`, garbage-collects any `CaptureSession` (and its `sessions/<id>/` directory) that no longer has remaining marks, **and deletes any exported bundle folders under `bundles/` that contain a deleted mark**.

**Retention (Auto-discard)**: `FragmentStore.prune(before:)` deletes staged fragments whose `createdAt`, delivered fragments whose `deliveredAt` (falling back to `createdAt`), and exported bundle folders whose creation date (falling back to content modification date) are older than the period chosen in **Settings → Storage** (**1 Day**, **3 Days**, **7 Days** by default on fresh installs, or **Never**; existing pre-retention installations migrate to `never` until explicitly changed), along with any sessions left empty. **Delete Exported Copies** removes every bundle folder at once (`FragmentStore.deleteAllBundles()`); agents can then no longer open screenshots that earlier drafts referenced by path.

**Pool schema note**: `PoolSnapshot.currentSchema` remains `1` with the addition of optional `Fragment.annotations`; the field is strictly additive, though downgrading to an older version that rewrites `pool.json` will drop `annotations`.

**Bundle schema note**: `markode.bundle/1` gained additive fields without a version bump: image `kind` `"sheet"` and optional item key `sheet`, plus optional item keys `rawCrop` (`crop-<n>.raw.png`) and `annotations` for annotated fragments. Readers must ignore unknown kinds and keys.

## Coordinate Spaces

- **Core storage (`PixelRect`, `PixelSize`)**: Integer frame pixels with origin `(0, 0)` at the **top-left** of the captured display frame; `x` grows right, `y` grows downward.
- **AppKit overlay view points → frame pixels**: Convert view points (after normalizing to top-left) with `pixel = point × session.scale`.
- **`CGWindowList` global screen points → frame pixels**: `(windowBounds.origin − CGDisplayBounds(display).origin) × session.scale`. Windows extending past the display edge keep negative/overflowing coordinates in `WindowContext.frame`.
- **CoreGraphics bitmap context (`ImageRendering.annotatedOverview`, `ImageRendering.contactSheet`)**: CoreGraphics uses a bottom-left origin (`y` upward), so `ImageRendering` flips each scaled box vertically via `cgY = canvasHeight − (scaledY + scaledHeight)` when stroking blue boxes and placing number badges.

## Concurrency Model

- **`Markode` app target**: Default actor isolation is `@MainActor`. Window controllers, SwiftUI views, pasteboard writes, and Carbon/AppKit callbacks stay on the main thread; Accessibility inspection (`TargetInspector`) runs off the main actor with short per-element messaging timeouts.
- **`FragmentStore`**: `actor` serializing all mutations to `pool.json`, session/fragment directories, and `bundles/`; pure path helpers (`root`, `frameURL`, `cropURL`, `bundlesDirectory`) are `nonisolated`.
- **`BundleExporter.export`**: Marked `@concurrent` so PNG decoding, CoreGraphics/CoreText overview rendering, and file copies run on the cooperative background pool off the caller's actor.
- **`TivanoClient` / `TivanoSocket`**: Blocking `AF_UNIX` `connect`/`send`/`recv` calls execute on `DispatchQueue.global(qos: .userInitiated)` wrapped in `withCheckedThrowingContinuation` with socket-level `SO_RCVTIMEO` and `SO_SNDTIMEO`.

## Privacy

- Zero telemetry and no analytics: Markode never transmits device identifiers, capture data, or the selected update channel preference.
- Solid covers permanently overwrite pixels before saving; on-device Vision OCR runs strictly on the marked area; titles of other windows on screen are not stored; deleting a mark deletes exported bundles containing it; and automatic paste into desktop apps restores the user's previous clipboard after `⌘V`.
- The sole outbound network access is concurrent read-only update checks against the four public update endpoints and notarized DMG downloads in Developer ID-signed Release builds. Full details live in [PRIVACY.md](../PRIVACY.md).

## Extension Seams (Phase 2)

- **Richer element context**: `Fragment` carries structured context fields (`window`, `region`, `nearbyText`). Opt-in per-element Accessibility inspection (`AXRole`, `AXTitle`, `AXIdentifier`) or a browser companion extension (DOM selector, computed styles, component source) can attach optional metadata to `Fragment` and `manifest.json` without changing the capture or delivery pipeline.
- **Pull-based agent integration**: `DeliveryPlan`, `PromptComposer`, and `BundleExporter` produce self-contained local bundles independent of any single agent. A future local MCP server (`list`, `get`, `resolve`) can let CLI and IDE agents pull staged marks directly and resolve fixed items.
