# 0005. Versioning Policy and Release Guards

- **Status**: Partially Superseded (generic versioning, channel, feed, and release-guard rules are superseded by [Packages/AppUpdateKit/README.md](../../Packages/AppUpdateKit/README.md); Markode-specific bump criteria remain active)
- **Date**: 2026-12-07

> **Note**: Generic SemVer, build monotonicity, cumulative channel, symmetric GitHub `prerelease` enforcement, bilingual changelog validation, and `flat-v1` `updates.json` rules are now governed by [Packages/AppUpdateKit/README.md](../../Packages/AppUpdateKit/README.md). Markode configures the shared CLI (`Packages/AppUpdateKit/CLI/update_kit.py`) through `update-kit.json`, and `scripts/bump_version.py`, `scripts/build_changelog.py`, and `scripts/make_update_feed.py` are thin wrappers around it. Markode-specific major/minor/patch/prerelease bump criteria and release packaging conventions below remain authoritative for this repository.

## Context

[ADR 0004](0004-native-update-channels-and-multi-channel-distribution.md) established Markode's zero-dependency native Swift updater, cumulative update channels (`Stable`, `Preview`, `Beta`), `MarkodeReleaseVersion` tracking in `Info.plist`, bilingual `CHANGELOG.md` extraction, and multi-channel notarized DMG release pipeline. However, several operational rules remained undocumented and unenforced:

- Concrete criteria for cutting major, minor, and patch releases—and when to ship `-beta.N` / `-preview.N` prereleases before graduating to Stable.
- Strict 3-part SemVer core validation, `MARKODE_RELEASE_VERSION` override discipline, and monotonic `CURRENT_PROJECT_VERSION` build progression across branches and Git tags.
- Managing version and build updates in `project.yml` through a single deterministic tool rather than manual edits or an unguarded setter script.
- Hard upfront release guards verifying a clean Git working tree, bilingual changelog completeness, Git tag monotonicity, and stateless `updates.json` manifest validation before archiving, signing, or notarizing.
- Symmetric enforcement of the GitHub Releases `prerelease` flag in `UpdateFeed.swift` so neither Stable nor Preview/Beta releases can leak across channels due to mis-tagged GitHub Releases.
- Offline regression tests covering versioning, bump operations, and release preflight guards.

## Decision

1. **Strict 3-part SemVer core (`X.Y.Z`) and `MARKODE_RELEASE_VERSION` separation**:
   - `MARKETING_VERSION` (expanded into `CFBundleShortVersionString`) in `project.yml` must use a strict 3-part SemVer core `X.Y.Z`, where `X`, `Y`, and `Z` are non-negative integers without leading zeros (for example `0.1.0` or `1.0.0`; two-part versions, four-part versions, and leading zeros are rejected).
   - `MARKODE_RELEASE_VERSION` stays `$(MARKETING_VERSION)` in `project.yml` and is never overwritten with a transient prerelease suffix in source control. Prerelease builds override it at release time via `--release-version <ver>` or the `MARKODE_RELEASE_VERSION` environment variable.

2. **Concrete Markode version bump criteria and prerelease usage**:
   - **Major (`X.0.0`)**: Cut `1.0.0` when Markode's screen-marking, local staging tray, and Tivano draft delivery workflow reaches long-term stability. After `1.0.0`, reserve major bumps for breaking storage or bundle schema changes (`PoolSnapshot`, `markode.bundle/*`), breaking Tivano Local Control wire shifts, or cross-generation UI overhauls.
   - **Minor (`+0.1.0`)**: Use for new user-visible capabilities (new capture or annotation tools, delivery targets or channels, Settings sections, update channels, major tray or overlay UX reworks) or removal/replacement of existing user-visible features.
   - **Patch (`+0.0.1`)**: Use for bug fixes, capture/OCR/memory/performance improvements, and localized copy or visual refinements that do not add core capabilities or restructure navigation.
   - **Prereleases (`X.Y.Z-beta.N` and `X.Y.Z-preview.N`, `N >= 1` without leading zeros)**: Use before promoting to Stable `X.Y.Z` when changes touch the `ScreenCaptureKit` capture pipeline, pool/bundle storage schema, Tivano Local Control wire integration, or the in-app updater. Graduation is strictly forward-only (`X.Y.Z-beta.N < X.Y.Z-preview.N < X.Y.Z`); prereleases publish exclusively via GitHub Releases with `--prerelease` and never generate `updates.json`.

3. **Every packaged build advances the version; monotonic build numbers (`CURRENT_PROJECT_VERSION`)**:
   - Every packaged build (local or release) moves `MARKETING_VERSION` according to the bump criteria in item 2 (`minor` for features or removals and `patch` for fixes).
   - `CURRENT_PROJECT_VERSION` (`CFBundleVersion`) must be a positive integer without leading zeros (`[1-9][0-9]*`) that increments by `+1` on every bump via `scripts/bump_version.py`.
   - **Build-only exception**: Raising only `CURRENT_PROJECT_VERSION` (`python3 scripts/bump_version.py build`) without moving the version is allowed **solely** to rebuild the same unreleased version after a failed packaging or notarization attempt.
   - **Cross-branch convergence**: When prerelease builds advance `CURRENT_PROJECT_VERSION` on a branch, `main` must advance past the highest prerelease build number before cutting Stable so strict `(version, build)` monotonicity holds across channels and Git tags.

4. **Git tag conventions and artifact naming**:
   - Release Git tags must match:
     ```text
     ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-(beta|preview)\.([1-9][0-9]*))?$
     ```
   - Packaged DMG artifacts follow `Markode-<releaseVersion>-<build>.dmg` (for example `Markode-0.2.0-5.dmg`, `Markode-0.2.0-preview.1-4.dmg`, or `Markode-0.2.0-beta.1-3.dmg`).

5. **Single bump tool (`scripts/bump_version.py`)**:
   - Replace `scripts/set_version.py` with `scripts/bump_version.py` as the single deterministic tool for updating `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` (keeping `MARKODE_RELEASE_VERSION: "$(MARKETING_VERSION)"`).
   - Supports actions `patch`, `minor`, `major`, `build` (reserved solely for rebuilding the same unreleased version after a failed packaging or notarization), or an explicit `<X.Y.Z>`, along with `--build <N>`, `--show`, `--dry-run`, and `--skip-git-tag-check`.

6. **Hard upfront release guards (`scripts/release.sh` and `scripts/make_update_feed.py`)**:
   - `scripts/release.sh` provides `--check-only` for preflight verification and executes the same upfront guards for `all`, `all --no-wait`, and `--skip-notarize` before archiving, signing, or submitting to Apple notarization:
     - **Clean Git working tree**: Rejects dirty working trees by default (overridable explicitly via `MARKODE_ALLOW_DIRTY=1`).
     - **Strict version and build validation**: Enforces strict 3-part SemVer (`X.Y.Z`, `X.Y.Z-preview.N`, or `X.Y.Z-beta.N`) and positive non-leading-zero `CURRENT_PROJECT_VERSION`.
     - **Mandatory bilingual changelog check**: Runs `python3 scripts/build_changelog.py --check <releaseVersion>` unless `MARKODE_RELEASE_NOTES` is explicitly supplied.
     - **Git tag monotonicity**: Enforces strict SemVer and build monotonicity against existing `v*` Git tags, excluding tags pointing to `HEAD` for the same `releaseVersion` so re-packaging an already-tagged `HEAD` commit remains possible.
   - `scripts/make_update_feed.py` remains a stateless DMG-to-JSON generator (so `--no-wait` notarization workflows can still generate `updates.json` later even if the local checkout has moved on) and validates strict Stable `X.Y.Z` versions, positive non-leading-zero build numbers, valid minimum macOS version formatting, and allowlisted HTTPS download hosts.

7. **Symmetric GitHub `prerelease` flag enforcement (`AppUpdateKit`)**:
   - Enforced by `Packages/AppUpdateKit/Sources/AppUpdateKit/UpdateFeed.swift` per [Packages/AppUpdateKit/README.md](../../Packages/AppUpdateKit/README.md) (see also [ADR 0004](0004-native-update-channels-and-multi-channel-distribution.md)): ignore both Stable versions (`X.Y.Z`) marked as GitHub prereleases (`prerelease == true`) and Preview/Beta versions (`X.Y.Z-preview.N`, `X.Y.Z-beta.N`) not marked as GitHub prereleases (`prerelease == false`).

8. **Offline regression suite (`scripts/test_versioning.py`)**:
   - Maintain `python3 scripts/test_versioning.py` to test version/build bumping, SemVer and Git-tag monotonicity checks, `scripts/release.sh --check-only` preflight guards, and `scripts/make_update_feed.py` validation completely offline without running Xcode builds or notarization.

## Consequences

- **Deterministic version management**: All `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` updates flow through `scripts/bump_version.py`, keeping `project.yml` clean of transient prerelease suffixes and maintaining strict build monotonicity across Stable, Preview, and Beta tracks.
- **Fast upfront failure**: `scripts/release.sh --check-only` and upfront release gates catch malformed versions, missing bilingual `CHANGELOG.md` sections, tag regressions, and dirty working trees before Developer ID signing and Apple notarization, while preserving explicit escape hatches (`MARKODE_ALLOW_DIRTY=1`, `MARKODE_RELEASE_NOTES`, `--skip-git-tag-check`).
- **Channel safety**: Symmetric GitHub `prerelease` filtering prevents mis-tagged GitHub Releases from leaking into Stable or behaving inconsistently across Preview/Beta clients, and stateless `scripts/make_update_feed.py` validation prevents prereleases or untrusted hosts from entering static `updates.json` feeds.
- **Trade-off**: Release packaging requires a clean working tree and a validated bilingual `CHANGELOG.md` entry by default, adding minor upfront discipline in exchange for fewer broken or mis-versioned releases.
