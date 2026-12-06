# 0002. Sculpted Ceramic Swallow App Icon

- **Status**: Superseded by [0003-bicolor-ink-swallow-app-icon.md](0003-bicolor-ink-swallow-app-icon.md)
- **Date**: 2026-12-05

## Context

Markode's macOS app icon sits alongside sibling Oort family apps in the Dock and Finder—specifically Tivano's sky-glaze Teru Teru Bozu figurine icon and Token Taken's A1 azure-twin coin icon. While the family shares a cohesive sky-glaze ceramic visual language, Markode's own workflow is strictly dry and tactile rather than liquid: freeze/capture a display, hold numbered fragments in a tray, and deliver or cite them as a reviewable draft. At the same time, Markode already uses a swallow mark across its menu-bar template icon and floating trigger, so the Dock icon should preserve clear continuity with that existing swallow identity rather than introducing an unrelated mascot.

## Options Considered

1. **Retain the flat Bauhaus navy swallow (`scripts/generate_icon.swift`)**
   - *Pros*: Already in the repository and generated procedurally with a single Swift script.
   - *Cons*: Visually isolated from the Oort family's sky-glaze ceramic lighting, palette, and 3D tactile presence; feels flat next to Tivano and Token Taken in the Dock.
   - *Verdict*: **Rejected**.

2. **`icon-v1`: literal UI wireframe boxes/circles with water/caustic effects**
   - *Pros*: Directly depicts bounding boxes and echoes the luminous cyan-blue color temperature of sibling icons.
   - *Cons*: Inflated 3D UI wireframe geometry looks awkward and noisy at icon scale, and water/caustic optics have no conceptual tie to Markode's dry capture-and-draft workflow.
   - *Verdict*: **Rejected**.

3. **`icon-v2`: dry Clear-Sky Satin Ceramic Glaze plate with 3D SDF white porcelain sculptures (`V1`–`V8`)**
   - *Pros*: Unifies Markode with the Oort family through a dry satin ceramic plate and consistent studio lighting while keeping the metaphor physically grounded. Eight porcelain metaphors were explored: `V1` origami swallow, `V2` Ceramic Swallow (*素瓷信燕*), `V3` valet dish, `V4` porcelain pin, `V5` paperweight, `V6` porcelain seal, `V7` folded pocket, and `V8` swallowtail ribbon. Among them, `V2` delivers the strongest warmth, instant silhouette legibility across sizes, direct family harmony next to Tivano's ceramic figurine, and unmistakable continuity with Markode's menu-bar swallow.
   - *Cons*: Authoring relies on an external WebGL2 SDF renderer and export pipeline kept outside the Git repository.
   - *Verdict*: **Chosen (`V2` Ceramic Swallow)**.

## Decision

1. **Adopt `V2` (`v2-ceramic-swallow`)** as Markode's macOS `AppIcon`, exported into all 10 macOS slots of `Markode/Resources/Assets.xcassets/AppIcon.appiconset/`.
2. **Enforce dry Oort family visual invariants** across the icon plate:
   - `1024×1024` canvas containing an `824×824` squircle plate (`r = 185`) with a `100px` transparent outer margin.
   - 4-stop Clear-Sky Satin Ceramic Glaze gradient: `#77BAF5` → `#62AAF2` → `#4C97EB` → `#2F74DB`.
   - Single upper-left key light at `normalize(-0.55, 0.65, 0.55)`.
   - Zero water ripples, caustics, UI wireframe boxes, or numbers.
3. **Define the `V2` subject geometry**:
   - Sculpted white porcelain swallow figurine resting cleanly inside the glazed plate.
   - Inlaid deep cobalt bead eye (`#2A63C9`).
   - Thin, blank `1.6:1` V-folded porcelain letter slip held at the beak tip, symbolizing a staged draft ready for delivery.
4. **Use a 10-slot dual-master sRGB export pipeline**:
   - The full-detail master feeds the `1024`, `512`, `256`, and `128px` slots (`icon_512x512@2x.png`, `icon_512x512.png`, `icon_256x256@2x.png`, `icon_256x256.png`, `icon_128x128@2x.png`, `icon_128x128.png`).
   - An optically tuned `small=1` master feeds the `64`, `32`, and `16px` slots (`icon_32x32@2x.png`, `icon_32x32.png`, `icon_16x16@2x.png`, `icon_16x16.png`) to preserve silhouette and beak-slip clarity at small scales.
   - Every exported PNG receives an embedded sRGB ICC profile via `sips`.
5. **Keep authoring sources out of Git**: The WebGL2 source HTML, design notes, review gallery, and master PNGs live outside this repository under `../design-archive/icon-v2/`.

## Consequences

- **Positive**: Markode's Dock and Finder icon now harmonizes with Tivano and Token Taken while staying true to Markode's dry capture-and-draft identity and swallow mark; only the 10 exported `AppIcon` PNGs enter Git, keeping the repository lightweight.
- **Unchanged surfaces**: The monochrome menu-bar template glyph and the floating trigger `SwallowIcon` in `Markode/Support/Theme.swift` remain unchanged.
- **Legacy generator**: `scripts/generate_icon.swift` is superseded as the active icon generator and kept untouched as a legacy reference; it is not invoked by `scripts/verify.sh` or `scripts/package_local.sh`.
- **Local install refresh**: An existing `/Applications/Markode.app` installation requires a local package run (`zsh scripts/package_local.sh`) to refresh macOS Dock and Finder icon caches.
