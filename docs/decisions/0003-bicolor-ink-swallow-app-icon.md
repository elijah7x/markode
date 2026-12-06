# 0003. Bicolor Ink-Porcelain Swallow App Icon

- **Status**: Accepted
- **Date**: 2026-12-06
- **Supersedes**: [0002-ceramic-swallow-app-icon.md](0002-ceramic-swallow-app-icon.md)

## Context

`icon-v2` (`v2-ceramic-swallow`, adopted in ADR 0002) successfully unified Markode with the Oort family's dry satin-ceramic 3D SDF visual language and established the 10-slot dual-master sRGB export pipeline. In everyday Dock use, however, placing `icon-v2` alongside Tivano, Token Taken, and Turna produced four consecutive blue-plate, white-subject icons, increasing visual scan cost across the family. In addition, holding a white porcelain letter slip in a white porcelain beak left limited contrast at the grip point at Dock scale.

Switching Markode to the 95% pale celadon-tinted white porcelain plate shared with BeRead C3 breaks the four-app blue-plate convergence and gives the five-app Oort Dock lineup an alternating light/deep value rhythm within the same kiln and glaze language. To avoid any confusion with BeRead C3's upright stacked reading pages, Markode's subject needed an unmistakable dark-on-light silhouette grounded in its existing swallow mark, realistic 3D beak clamping on a staged draft object, and balanced visual weight across both 1024px close-up inspection and 64px–16px Dock/Finder slots.

## Options Considered

### Round 1: Plate and Subject Direction

1. **`C1` (`c1-celadon-coral`) — Song plum celadon plate + white swallow + coral-vermilion folded slip**
   - *Pros*: Breaks the all-blue family streak with a distinctive celadon glaze (`#89C9B4` → `#357762`) and dark emerald eye.
   - *Cons*: Drifts too far from Oort's blue-white porcelain palette, and the mid-tone celadon plate reads slightly soft against some macOS wallpapers.
   - *Verdict*: **Rejected**.

2. **`C2` / `C2b` (`c2-ink-swallow-azure`, `c2b-ink-swallow-coral`) — 95% pale celadon-tinted white porcelain plate + bicolor ink-and-white swallow + azure (`C2`) or vermilion (`C2b`) V-folded slip**
   - *Pros*: Breaks the four-app blue-plate convergence while staying firmly inside Oort's porcelain glaze language; the pine-soot dark plumage delivers crisp silhouette separation from both the pale plate and BeRead C3.
   - *Cons*: Initial Round 1 studies left three issues to resolve: the `smin`-welded upper and lower beaks made the slip look pasted to the beak tip rather than gripped, the composition sat slightly left-heavy/right-empty, and the small monochrome V-folded slip looked sparse at large sizes.
   - *Verdict*: **`C2` advanced to Round 2 refinement**.

3. **`C3` (`c3-slate-kiln-azure`) — Deep slate dark-kiln plate + white swallow + azure folded slip**
   - *Pros*: Strong darkroom atmosphere with high subject contrast (`#3A4B63` → `#141C29`).
   - *Cons*: Outer squircle edges sink into dark wallpapers and macOS Dark Mode Docks.
   - *Verdict*: **Rejected**.

4. **`C4` (`c4-ru-celadon-bluewhite`) — Ru-ware sky-celadon plate + 85% white / 15% underglaze blue-and-white swallow + vermilion slip**
   - *Pros*: Refined ceramic craft with a pale Ru celadon glaze (`#C7E0E6` → `#78A1B0`).
   - *Cons*: Mid-light celadon behind a predominantly white bird yields weaker luminance contrast at small Dock sizes than `C2`'s dark-plumage swallow.
   - *Verdict*: **Rejected**.

### Round 2: `C2` Refinements

5. **`C2-R1` (`c2r1-layered-seal`) — Layered white-over-azure arched letter slips + vermilion square seal**
   - *Pros*: Introduces a true 3D split-beak grip, rebalances the frame with `SCENE_SHIFT`, echoes Oort's Clear-Sky azure via the angled rear sheet while keeping >75% crisp white porcelain breathing space on the front sheet, and adds a restrained dual-scale detail pair (mist-ink calligraphy strokes + traditional vermilion square seal at `small=0`, cleanly simplified at `small=1`).
   - *Cons*: Continues to rely on an external WebGL2 SDF shader and export pipeline maintained outside Git.
   - *Verdict*: **Chosen (`C2-R1`)**.

6. **`C2-R2` (`c2r2-azure-whisper`) — Single azure arched slip + 45° 3D folded white corner + soft white text strokes + vermilion oval seal**
   - *Pros*: Crisp folded-corner ceramic detail.
   - *Cons*: The predominantly azure slip carries heavier visual weight and less clean white breathing room than `C2-R1`.
   - *Verdict*: **Rejected**.

7. **`C2-R3` (`c2r3-envelope-seal`) — Unmarked white porcelain envelope + rounded triangular azure flap + centered round vermilion seal**
   - *Pros*: Purest and most minimal silhouette in Round 2.
   - *Cons*: Envelope imagery reads as static mail rather than Markode's lightweight screen-marking and staged draft slips.
   - *Verdict*: **Rejected**.

8. **`C2-R4` (`c2r4-gliding-scroll`) — Level-gliding swallow (`-7°` clockwise to `+13°`) + S-curved long scroll slip with azure header and vermilion square seal**
   - *Pros*: Relaxed flight posture that fills the lower-right quadrant evenly.
   - *Cons*: The larger scroll volume competes with the swallow for primacy and reads less taut and buoyant than `C2-R1` at 64px.
   - *Verdict*: **Rejected**.

## Decision

1. **Adopt `C2-R1` (`c2r1-layered-seal`)** as Markode's macOS `AppIcon`, replacing `v2-ceramic-swallow` across all 10 macOS slots in `Markode/Resources/Assets.xcassets/AppIcon.appiconset/`.
2. **Adopt the shared pale celadon-tinted white porcelain plate and Oort studio lighting**:
   - `1024×1024` canvas (`u_mask = 1`, `u_ss = 4` 16× supersampling) containing an `824×824` squircle plate (`r = 185`) with a `100px` transparent outer margin.
   - 4-stop 95% pale celadon-tinted white porcelain gradient: `#F9FBFD` → `#F4F8FC` → `#EEF4FA` → `#E5EEF7`, framed by an `18px` satin porcelain bevel (`#8AB0DA` hairline rim, `#FFFFFF` upper-left lip, `#DCE9F7` inner glaze gather, `#F6E4CF` warm pearl bounce) and cool-porcelain grounding/contact shadows (`#8FB0D8`, `#7FA2CE`).
   - Single upper-left key light at `normalize(-0.55, 0.65, 0.55)` with zero water ripples, caustics, UI wireframe boxes, or numbers.
3. **Define the `C2-R1` bicolor ink-porcelain swallow and composition geometry**:
   - **Bicolor barn-swallow silhouette**: Pine-soot satin black porcelain back, sculpted three-petal relief wings, and slender forked tail (`#2B3648` lit, `#18202C` body, `#101620` deep crease AO, `#B8CBE4` satin specular, `#96B3D5` upward plate bounce) paired with a Hasami pure-white porcelain breast and lower cheek (`#FEFFFF`, bounce `#DCEAF9` / `#AECAEA`, backlit contour `#8AA9CE`) and an inlaid obsidian/deep-cobalt bead eye (`#0E1A37` / `#3373DC`). This sharp diagonal flying-bird silhouette differentiates Markode cleanly from BeRead C3 despite the shared pale plate.
   - **True 3D split-beak clamping**: Upper beak (`dBeakU`, `z = +0.024 → +0.030`) and lower beak (`dBeakL`, `z = +0.016 → +0.008`) meet via a sharp `min(dBeakU, dBeakL)` mouth cleft rather than `smin` welding. The layered slips enter the cleft at `SLIP_GRIP = (0.318, 0.147, 0.017)`, with the upper beak overlapping the front face and casting 3D soft shadow plus `#90AED2` bite-contact AO while per-material analytical normals (`calcMaterialNormal`) prevent seam color bleed.
   - **Balanced left-right weight**: Global framing shift `SCENE_SHIFT = (0.058, -0.018, 0.0)` (approx. `+23.9 px` right, `+7.4 px` down in 1024px space), with the upper tail tip tucked slightly inward to `x = -0.530` and the grounding shadow pool shifted to `(544, 744)` for even margins inside the `824×824` plate.
4. **Define the layered arched letter slips and dual-scale surface details**:
   - Both slips share a `-11°` gravity droop (`+9°` pitch, `-5°` yaw) and gentle S-curve arch (`slipArch`).
   - **Rear sheet (`sdSlipBack`)**: Oort Clear-Sky satin azure glaze (`#589FF0` → `#478FE8` → `#387EE0`, deep `#2A65C3`, spec `#D5EAFE`), offset `(-0.026, +0.004)` and rotated `+7°` counter-clockwise to echo Markode's draft delivery link to Tivano.
   - **Front sheet (`sdSlipFront`)**: Hasami pure-white porcelain (`#FEFFFF`) with a crisp cool-porcelain rim (`#94B2D6`), soft shadow (`#C0D7F0`), and >75% unobstructed white space.
   - **Full-detail master (`small=0`, `≥ 128px`)**: Renders two faint cool-slate mist-ink strokes (`#547091`, opacity `≤ 0.22`) across the upper-middle front sheet and a matte vermilion square seal (`#C84B3C`, dark `#943128`) in the lower-right corner with an outer frame, four asymmetric seal-script strokes, and subtle ink-paste grain.
   - **Small-size master (`small=1`, `≤ 64px`)**: Scales the slips up `1.14×`, thickens wing/tail tips by `+18%`, slightly enlarges the cobalt eye bead, widens the rear-sheet offset to `(-0.029, +0.007)`, disables the mist-ink strokes completely, and simplifies the vermilion seal into a clean solid rounded square accent.
5. **Retain the 10-slot dual-master sRGB export pipeline and external source boundary**:
   - `out/c2r1-layered-seal.png` (`small=0`) feeds the `1024`, `512`, `256`, and `128px` slots (`icon_512x512@2x.png`, `icon_512x512.png`, `icon_256x256@2x.png`, `icon_256x256.png`, `icon_128x128@2x.png`, `icon_128x128.png`).
   - `out/c2r1-layered-seal-small.png` (`small=1`) feeds the `64`, `32`, and `16px` slots (`icon_32x32@2x.png`, `icon_32x32.png`, `icon_16x16@2x.png`, `icon_16x16.png`).
   - Every exported PNG receives an embedded sRGB ICC profile via `sips` through `../design-archive/icon-v3/export-appicon.sh`.
   - All authoring sources (WebGL2 HTML shaders, design notes, review galleries, render/export scripts, and master PNGs) remain outside this repository under `../design-archive/icon-v3/`.

## Consequences

- **Positive**: Markode now stands out immediately from Tivano, Token Taken, and Turna in the Dock while preserving the Oort porcelain-glaze family language, avoids confusion with BeRead C3 through its bicolor ink-swallow silhouette, achieves convincing 3D beak clamping and balanced framing, and scales cleanly from 1024px to 16px; only the 10 exported `AppIcon` PNGs enter Git.
- **Unchanged surfaces**: The monochrome menu-bar template glyph and floating trigger `SwallowIcon` in `Markode/Support/Theme.swift` remain unchanged.
- **Legacy generator**: `scripts/generate_icon.swift` remains untouched as a legacy reference and is not invoked by `scripts/verify.sh` or `scripts/package_local.sh`.
- **Local install refresh**: An existing `/Applications/Markode.app` installation requires running `zsh scripts/package_local.sh` locally to update the bundle and refresh macOS Dock and Finder icon caches.
