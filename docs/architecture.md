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
        |  DeliveryPlan + BundleExporter   |  (overview-k.png, crop-n.png, prompt.md, manifest.json)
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
| Core | `MarkodeCore` (`Packages/MarkodeCore`) | Pixel geometry & 3×3 region hints (`Geometry`), session & fragment models (`CaptureSession`, `Fragment`), atomic persistence (`FragmentStore`), PNG I/O, cropping & numbered overview rendering (`ImageRendering`), attachment budgeting (`DeliveryPlan`), `zh-Hans`/`en` prompt formatting (`PromptComposer`), bundle export (`BundleExporter`), Tivano Local Control wire framing, `AF_UNIX` socket validation, and client (`TivanoWire`, `TivanoSocket`, `TivanoClient`) | `Foundation`, `CoreGraphics`, `ImageIO`, `CoreText`, `UniformTypeIdentifiers`, `Darwin` |
| App | `Markode` (`Markode/`) | App lifecycle & preferences (`App/`), display freeze frame, window list snapshot, Vision OCR & full-screen annotation overlay (`Capture/`), Carbon global shortcut, menu-bar status item & optional floating trigger (`Entry/`), staging tray UI (`Tray/`), delivery orchestration & clipboard fallback (`Delivery/`), settings UI (`Settings/`) | `MarkodeCore`, `AppKit`, `SwiftUI`, `ScreenCaptureKit`, `Vision`, `Carbon` |

`Markode` depends on `MarkodeCore`; `MarkodeCore` has no knowledge of the UI layer.

## Data Flows

### 1. Capture and Staging

1. An enabled entry point triggers capture for the display currently under the mouse cursor.
2. `WindowSnapshot` reads on-screen window bounds and titles via `CGWindowListCopyWindowInfo` (front-to-back) and converts bounds into display frame pixels; `ScreenCapturer` grabs a still `CGImage` of that display via `ScreenCaptureKit`.
3. `OverlayController` covers the display with a borderless window showing the frozen frame so hover states and transient popovers remain visible while marking.
4. When the user drags a box, types a note, and presses `Return`:
   - On the first committed box of the capture, the app writes the full frozen PNG via `FragmentStore.addSession(_:framePNG:)`.
   - `ImageRendering.crop` extracts a clean padded close-up from the unmarked frame; `TextRecognizer` runs on-device Vision OCR in and around the box (at most 8 lines); `CaptureSession.window(containing:)` and `RegionHint.locate(_:in:)` resolve window and 3×3 region metadata.
   - `FragmentStore.addFragment(...)` assigns a monotonically increasing `#number`, writes `crop.png`, and atomically updates `pool.json`.
5. Pressing `Esc` closes the overlay; committed fragments persist in the staging tray across restarts.

### 2. Delivery

1. In the tray, the user selects staged fragments and triggers **Send to Tivano** or **Copy as Text**.
2. `DeliveryPlan.make(fragments:sessions:attachmentBudget:)` orders items by `(session.createdAt, fragment.createdAt, fragment.number)`, assigns delivery-local numbers `1…n`, builds one overview per used session (`overview-<k>.png`) plus one close-up per item (`crop-<n>.png`), and assigns attachment slots to overviews first and crops second (`attachmentBudget = 8` for Tivano, `0` for plain text copy).
3. `BundleExporter.export(_:store:language:now:)` creates a unique bundle folder, renders downscaled annotated overviews (`maxLongSide = 2560`) with `#FF3B30` boxes and pill badges, copies close-up crops, writes `prompt.md`, and writes `manifest.json` (`markode.bundle/1`). On any error after directory creation, the incomplete bundle directory is removed.
4. For **Send to Tivano**, `DeliveryCoordinator` probes/connects via `TivanoClient`:
   - If a running Tivano advertises `draftAppend`, Markode sends `draftAppend` with `promptText` and `attachmentURLs`, marks the fragments `.delivered`, and activates Tivano's composer.
   - If Tivano is not running or does not yet advertise `draftAppend`, Markode copies a clipboard-ready prompt (with backticked absolute file paths) and informs the user.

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
    prompt.md                                 # exact prompt text
    overview-1.png …                          # downscaled frames with numbered red boxes
    crop-1.png …                              # clean close-ups matching delivery numbers 1…n
```

Deleting fragments removes `fragments/<id>/` and garbage-collects any `CaptureSession` (and its `sessions/<id>/` directory) that no longer has remaining fragments.

## Coordinate Spaces

- **Core storage (`PixelRect`, `PixelSize`)**: Integer frame pixels with origin `(0, 0)` at the **top-left** of the captured display frame; `x` grows right, `y` grows downward.
- **AppKit overlay view points → frame pixels**: Convert view points (after normalizing to top-left) with `pixel = point × session.scale`.
- **`CGWindowList` global screen points → frame pixels**: `(windowBounds.origin − CGDisplayBounds(display).origin) × session.scale`. Windows extending past the display edge keep negative/overflowing coordinates in `WindowContext.frame`.
- **CoreGraphics bitmap context (`ImageRendering.annotatedOverview`)**: CoreGraphics uses a bottom-left origin (`y` upward), so `ImageRendering` flips each scaled box vertically via `cgY = canvasHeight − (scaledY + scaledHeight)` when stroking boxes and placing number badges.

## Concurrency Model

- **`Markode` app target**: Default actor isolation is `@MainActor`. Window controllers, SwiftUI views, pasteboard writes, and Carbon/AppKit callbacks stay on the main thread.
- **`FragmentStore`**: `actor` serializing all mutations to `pool.json` and per-session/fragment directories; pure path helpers (`root`, `frameURL`, `cropURL`, `bundlesDirectory`) are `nonisolated`.
- **`BundleExporter.export`**: Marked `@concurrent` so PNG decoding, CoreGraphics/CoreText overview rendering, and file copies run on the cooperative background pool off the caller's actor.
- **`TivanoClient` / `TivanoSocket`**: Blocking `AF_UNIX` `connect`/`send`/`recv` calls execute on `DispatchQueue.global(qos: .userInitiated)` wrapped in `withCheckedThrowingContinuation` with socket-level `SO_RCVTIMEO` and `SO_SNDTIMEO`.

## Privacy

- Markode makes zero network connections and collects no analytics.
- Full display frames can contain unrelated sensitive content. They live exclusively under `~/Library/Application Support/Markode/sessions/` until their fragments are deleted, and only exported bundles leave the store when the user explicitly delivers or copies items.

## Extension Seams (Phase 2)

- **Richer element context**: `Fragment` already carries structured context fields alongside OCR (`window`, `region`, `nearbyText`). Phase-2 probes—an opt-in macOS Accessibility inspector (`AXRole`, `AXTitle`, `AXIdentifier`) or a browser companion extension (DOM selector, computed styles, React/Vue component source)—can attach optional element metadata to `Fragment` and `manifest.json` without changing the capture or delivery pipeline.
- **Additional delivery targets**: `DeliveryPlan`, `PromptComposer`, and `BundleExporter` produce self-contained on-disk bundles independent of Tivano. Phase 2 can expose staged fragments and bundles over a local MCP server (`list`, `get`, `resolve`) for CLI and IDE agents while sharing the same `FragmentStore`.
