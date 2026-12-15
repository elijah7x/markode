# Architecture

## Pipeline Overview

```text
  [Hotkey ⌃⌥M]   [Menu Bar Item]   [Floating Button]
         \              |                 /
          v             v                v
        +----------------------------------+
        | ScreenCapturer + WindowSnapshot  |  (ScreenCaptureKit + CGWindowList)
        +----------------------------------+
                         |
                         v
        +----------------------------------+
        |    Full-screen Overlay Window    |  (frozen frame; drag boxes + notes + Vision OCR)
        +----------------------------------+
                         |
                         v
        +----------------------------------+
        |      FragmentStore (actor)       |  (pool.json + frame.png + crop.png)
        +----------------------------------+
                         |
                         v
        +----------------------------------+
        |           Staging Tray           |  (select staged items, edit notes, delete)
        +----------------------------------+
                         |
                         v
        +----------------------------------+
        |  DeliveryPlan + BundleExporter   |  (overview-k.png, crop-n.png, sheet-s.png, prompt.md, manifest.json)
        +----------------------------------+
                    /          \
                   v            v
     +------------------+  +------------------+
     |   TivanoClient   |  | NSPasteboard     |
     | (AF_UNIX socket) |  | (clipboard text) |
     +------------------+  +------------------+
```

## Module Breakdown

| Layer | Target | Responsibilities | Allowed Frameworks |
| --- | --- | --- | --- |
| Core | `MarkodeCore` (`Packages/MarkodeCore`) | Pixel geometry & 3×3 region hints (`Geometry`), session, fragment & annotation models (`CaptureSession`, `Fragment`), atomic persistence & retention pruning (`FragmentStore`), PNG I/O, mosaic pixelation, clean/annotated cropping, numbered overview & contact-sheet rendering (`ImageRendering`), attachment budgeting & contact-sheet packing (`DeliveryPlan`), `zh-Hans`/`en` prompt formatting (`PromptComposer`), bundle export (`BundleExporter`), Tivano Local Control wire framing, `AF_UNIX` socket validation, and client (`TivanoWire`, `TivanoSocket`, `TivanoClient`) | `Foundation`, `CoreGraphics`, `ImageIO`, `CoreText`, `UniformTypeIdentifiers`, `Darwin` |
| Updates | `AppUpdateKit` (`Packages/AppUpdateKit`) | Shared update channels & SemVer pre-release comparison, multi-source `updates.json` & GitHub Releases parsing (`UpdateFeed`), bilingual release-note digestion (`ReleaseNotesDigest`), periodic/manual checker (`UpdateChecker`), fail-closed DMG download, verification & atomic bundle installer (`UpdateDownloader`, `AppBundleInstaller`, `AppUpdater`), plus release CLI (`CLI/update_kit.py`); see [Packages/AppUpdateKit/README.md](../Packages/AppUpdateKit/README.md) | `Foundation`, `AppKit`, `CoreGraphics`, `CryptoKit`, `Observation`, `Security`, `Synchronization` |
| App | `Markode` (`Markode/`) | App lifecycle & preferences (`App/`), main window with staged/delivered sidebar and fragment grid (`Main/`, hosted by `Tray/TrayController`), display freeze frame, window list snapshot, Vision OCR & full-screen annotation overlay (`Capture/`), Carbon global shortcut, menu-bar status item & optional floating trigger (`Entry/`), staging tray UI (`Tray/`), delivery orchestration & clipboard fallback (`Delivery/`), Markode update configuration, localized state/error copy & channel display (`Updates/`), settings UI (`Settings/`) | `MarkodeCore`, `AppUpdateKit`, `AppKit`, `SwiftUI`, `ScreenCaptureKit`, `Vision`, `Carbon`, `Security` |

`Markode` depends on `MarkodeCore` and `AppUpdateKit`; `MarkodeCore` remains zero-dependency with no knowledge of the UI layer.

## Data Flows

### 1. Capture and Staging

1. An enabled entry point triggers capture for the display currently under the mouse cursor.
2. `WindowSnapshot` reads on-screen window bounds and titles via `CGWindowListCopyWindowInfo` (front-to-back) and converts bounds into display frame pixels; `ScreenCapturer` grabs a still `CGImage` of that display via `ScreenCaptureKit`.
3. `OverlayController` covers the display with a borderless window showing the frozen frame so hover states and transient popovers remain visible while marking. Mosaic redactions are burned directly into the frozen frame before commit (`ImageRendering.pixelated`) so redacted pixels never reach stored `frame.png` or crops.
4. When the user drags a box, optionally adds vector annotations (`arrow`, `rect`, `highlight`), types a note, and presses `Return`:
   - On the first committed box of the capture, the app writes the full frozen PNG (including any pre-commit mosaic burn-in) via `FragmentStore.addSession(_:framePNG:)`.
   - `ImageRendering.annotatedCrop` extracts a padded close-up from the frozen frame with any fragment annotations drawn on top (delegating to clean `ImageRendering.crop` when unannotated); `CaptureSession.window(containing:)` and `RegionHint.locate(_:in:)` resolve window and 3×3 region metadata.
   - `FragmentStore.addFragment(in:framePNG:...)` stores the session with its first fragment (including optional `Fragment.annotations`), assigns a monotonically increasing `#number`, writes `crop.png`, and atomically updates `pool.json`; the overlay does not wait for OCR.
   - Afterwards a background task runs on-device Vision OCR in and around the box (at most 8 lines) and fills `nearbyText` via `FragmentStore.updateNearbyText(_:lines:)`. `TextRecognizer.warmUp()` loads the Vision models at launch, since the first accurate zh-Hans/en request in a process cold-loads them (measured at about 21 s).
5. Pressing `Esc` closes the overlay; committed fragments persist in the staging tray across restarts.

### 2. Delivery

1. In the tray, the user selects staged fragments and triggers **Send to Tivano** or **Copy as Text**.
2. `DeliveryPlan.make(fragments:sessions:attachmentBudget:)` orders items by `(session.createdAt, fragment.createdAt, fragment.number)`, assigns delivery-local numbers `1…n`, builds one overview per used session (`overview-<k>.png`) plus one close-up per item (`crop-<n>.png`), and assigns attachment slots to overviews first and crops second (`attachmentBudget = 8` for Tivano, `0` for plain text copy). When overviews and close-ups exceed the budget but at least one slot remains after the overviews, the plan keeps as many close-ups as possible as their own attachments and packs the rest, in order, onto contact sheets (`sheet-<s>.png`, at most `DeliveryPlan.maxCropsPerSheet = 6` close-ups each). Close-ups not attached on their own stay in the bundle and are listed by path.
3. `BundleExporter.export(_:store:language:now:)` creates a unique bundle folder, renders downscaled annotated overviews (`maxLongSide = 2560`) with fragment annotations underneath numbered boxes and pill badges, copies close-up crops (and for annotated items also writes an unannotated `crop-<n>.raw.png` beside `crop-<n>.png` without consuming an attachment slot), renders contact sheets (numbered close-ups in a grid on a light gray sheet, also `maxLongSide = 2560`), writes the full details (`PromptComposer.compose`: per-item window, region, nearby text, attached image order, and all image paths) to `annotations.md`, writes the short draft text actually sent (`PromptComposer.composeDraft`: header, one `#n note` line per item, and the path of `annotations.md`) to `prompt.md`, and writes `manifest.json` (`markode.bundle/1`, with optional `rawCrop` and `annotations` keys on annotated items). On any error after directory creation, the incomplete bundle directory is removed.
4. For **Send to Tivano**, `DeliveryCoordinator` probes/connects via `TivanoClient`:
   - If a running Tivano advertises `draftAppend`, Markode yields activation to that edition when **Bring Tivano to the front after sending** is on, sends `draftAppend` with `promptText` and `attachmentURLs`, and marks the fragments `.delivered` only when Tivano answers `state: "ended"`. A `bounds` / `attachment_room=<n>` rejection re-plans once with budget `n` and deletes the rejected bundle.
   - If Tivano is not running or does not yet advertise `draftAppend`, Markode deletes any bundle it exported for Tivano, copies a clipboard-ready prompt (with backticked absolute file paths), and informs the user.
5. At launch, hourly while running, after every delivery, and when the setting changes, `AppModel.applyRetention()` runs the auto-discard policy, pruning staged fragments, delivered fragments, and exported bundles older than the configured period (see [Store Layout](#store-layout)); when set to never, pruning is skipped. It waits while a delivery is in flight, and capture adds a new session together with its first fragment in one store call (`FragmentStore.addFragment(in:framePNG:...)`), so pruning never removes either.

### 3. In-App Updates

The native zero-dependency updater delegates core update logic to the locally synced `AppUpdateKit` package while keeping app configuration and localized UI copy in `Markode/Updates/` (see [Packages/AppUpdateKit/README.md](../Packages/AppUpdateKit/README.md) and [ADR 0004](decisions/0004-native-update-channels-and-multi-channel-distribution.md)):

- **`Packages/AppUpdateKit/`**: Cumulative update channels (`Stable`, `Preview`, `Beta`), SemVer + pre-release ordering, multi-source `updates.json` and GitHub Releases JSON decoding (`UpdateFeed`), bilingual release-note extraction (`ReleaseNotesDigest`), periodic/manual `UpdateChecker`, and fail-closed `AppUpdater` / `UpdateDownloader` / `AppBundleInstaller` (HTTPS allowlisted download, SHA-256 verification, read-only mount, `SecStaticCode` designated-requirement signature validation, `spctl` Gatekeeper assessment, and atomic bundle replacement).
- **`Markode/Updates/`**: `MarkodeUpdates` wires `UpdateConfiguration` (`dev.tivano.Markode`, team `5WF7HRPLRX`, `MarkodeReleaseVersion`, `elijah.ac.cn` → `gh-pages` → `raw.githubusercontent.com` mirrors + GitHub Releases API, `markode.*` defaults keys, `FragmentStore.defaultRoot()/Updates` staging root, and automatic check/install hooks) and provides localized formatting for `UpdateCheckState`, `AppUpdater.Phase`, and typed `UpdateError`; `UpdateChannel+Display` provides localized channel metadata.
- All three channels share `dev.tivano.Markode` so in-place updates and channel switches preserve macOS Screen Recording TCC consent and local tray data. Update checks and self-replacement are enabled only in Developer ID-signed Release builds.

## Store Layout

Root directory: `~/Library/Application Support/Markode/`

```text
~/Library/Application Support/Markode/
  pool.json                                   # schema 1: sessions, fragments, nextNumber (atomic write)
  pool.corrupt-<unix-seconds>.json            # preserved automatically if pool.json fails to decode
  sessions/<SESSION-UUID>/frame.png           # full unmarked frozen frame for one capture session
  fragments/<FRAGMENT-UUID>/crop.png          # clean padded close-up for one fragment
  bundles/<yyyyMMdd-HHmmss-xxxxxx>/           # immutable export created per delivery
    manifest.json                             # schema "markode.bundle/1"
    prompt.md                                 # short draft text that was sent or copied
    annotations.md                            # full details the draft points to
    overview-1.png …                          # downscaled frames with annotations and numbered boxes
    crop-1.png …                              # close-ups matching delivery numbers 1…n (annotated when marked)
    crop-1.raw.png …                          # optional unannotated close-ups for annotated items (not attached)
    sheet-1.png …                             # contact sheets, only when close-ups exceed the attachment budget
```

Deleting fragments removes `fragments/<id>/` and garbage-collects any `CaptureSession` (and its `sessions/<id>/` directory) that no longer has remaining fragments.

**Retention (Auto-discard)**: `FragmentStore.prune(before:)` deletes staged fragments whose `createdAt`, delivered fragments whose `deliveredAt` (falling back to `createdAt`), and exported bundle folders whose creation date (falling back to content modification date) are older than the period chosen in Settings (1 day, 3 days, 7 days by default on fresh installs, or never; existing installations migrate to `never` until explicitly changed), along with any sessions left empty. **Delete Exported Bundles…** removes every bundle folder at once (`FragmentStore.deleteAllBundles()`); agents can then no longer open images that earlier drafts referenced by path.

**Pool schema note**: `PoolSnapshot.currentSchema` remains `1` with the addition of optional `Fragment.annotations`; the field is strictly additive, though downgrading to an older version that rewrites `pool.json` will drop `annotations`.

**Bundle schema note**: `markode.bundle/1` gained additive fields without a version bump: image `kind` `"sheet"` and optional item key `sheet` (2026-11-30), plus optional item keys `rawCrop` (`crop-<n>.raw.png`) and `annotations` for annotated fragments. Readers must ignore unknown kinds and keys.

## Coordinate Spaces

- **Core storage (`PixelRect`, `PixelSize`)**: Integer frame pixels with origin `(0, 0)` at the **top-left** of the captured display frame; `x` grows right, `y` grows downward.
- **AppKit overlay view points → frame pixels**: Convert view points (after normalizing to top-left) with `pixel = point × session.scale`.
- **`CGWindowList` global screen points → frame pixels**: `(windowBounds.origin − CGDisplayBounds(display).origin) × session.scale`. Windows extending past the display edge keep negative/overflowing coordinates in `WindowContext.frame`.
- **CoreGraphics bitmap context (`ImageRendering.annotatedOverview`, `ImageRendering.contactSheet`)**: CoreGraphics uses a bottom-left origin (`y` upward), so `ImageRendering` flips each scaled box vertically via `cgY = canvasHeight − (scaledY + scaledHeight)` when stroking boxes and placing number badges.

## Concurrency Model

- **`Markode` app target**: Default actor isolation is `@MainActor`. Window controllers, SwiftUI views, pasteboard writes, and Carbon/AppKit callbacks stay on the main thread.
- **`FragmentStore`**: `actor` serializing all mutations to `pool.json` and per-session/fragment directories; pure path helpers (`root`, `frameURL`, `cropURL`, `bundlesDirectory`) are `nonisolated`.
- **`BundleExporter.export`**: Marked `@concurrent` so PNG decoding, CoreGraphics/CoreText overview rendering, and file copies run on the cooperative background pool off the caller's actor.
- **`TivanoClient` / `TivanoSocket`**: Blocking `AF_UNIX` `connect`/`send`/`recv` calls execute on `DispatchQueue.global(qos: .userInitiated)` wrapped in `withCheckedThrowingContinuation` with socket-level `SO_RCVTIMEO` and `SO_SNDTIMEO`.

## Privacy

- Markode collects zero telemetry and no analytics, and never transmits device identifiers, user data, or the selected update channel preference.
- The sole outbound network access is read-only update checks against public static `updates.json` mirrors / the GitHub Releases API and downloading notarized release DMGs—enabled only in Developer ID-signed Release builds and verified fail-closed before installation (see [ADR 0004](decisions/0004-native-update-channels-and-multi-channel-distribution.md)).
- Full display frames and crops can contain unrelated sensitive content. They live exclusively under `~/Library/Application Support/Markode/` (`sessions/`, `fragments/`, `bundles/`) until their fragments are deleted or pruned by the retention policy, are never accessed by the updater, and leave the store only when the user explicitly delivers or copies items.

## Extension Seams (Phase 2)

- **Richer element context**: `Fragment` already carries structured context fields alongside OCR (`window`, `region`, `nearbyText`). Phase-2 probes—an opt-in macOS Accessibility inspector (`AXRole`, `AXTitle`, `AXIdentifier`) or a browser companion extension (DOM selector, computed styles, React/Vue component source)—can attach optional element metadata to `Fragment` and `manifest.json` without changing the capture or delivery pipeline.
- **Additional delivery targets**: `DeliveryPlan`, `PromptComposer`, and `BundleExporter` produce self-contained on-disk bundles independent of Tivano. Phase 2 can expose staged fragments and bundles over a local MCP server (`list`, `get`, `resolve`) for CLI and IDE agents while sharing the same `FragmentStore`.
