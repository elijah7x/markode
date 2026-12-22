# 0004. Native Update Channels and Multi-Channel Distribution

- **Status**: Accepted
- **Date**: 2026-12-07

## Context

Markode is distributed outside the Mac App Store as a `Developer ID Application`-signed (`5WF7HRPLRX`), hardened-runtime macOS app (`dev.tivano.Markode`) that holds the macOS Screen Recording TCC permission and maintains a persistent local staging tray under `~/Library/Application Support/Markode/`. Until now, distributing builds required manual local packaging via `scripts/package_local.sh`, with no notarized DMG pipeline, no release channels for staged rollouts (`Preview` / `Beta`), and no in-app update mechanism.

Both sibling Oort apps—Tivano and Token Taken—already run a zero-dependency native Swift update architecture backed by signed/notarized DMGs, redundant static `updates.json` feeds, and GitHub Releases API pre-release channels. Bringing Markode onto the same model required settling four design questions:

1. Should Markode integrate Sparkle 2 or reuse the Tivano / Token Taken zero-dependency native Swift updater?
2. Should `Stable`, `Preview`, and `Beta` use separate bundle identifiers for side-by-side installation or share the single production bundle identifier `dev.tivano.Markode`?
3. How should pre-release versions be represented in `Info.plist`, discovered across feeds, and verified before replacing the running bundle?
4. How do we preserve Markode's strict local-only privacy posture once update checks and DMG downloads exist?

## Options Considered

### Update Engine

1. **Sparkle 2 (Swift Package / XCFramework dependency)**
   - *Pros*: Mature macOS appcast ecosystem with EdDSA signing, binary delta patches, and standard update dialogs.
   - *Cons*: Introduces a third-party Objective-C/XPC framework into an otherwise zero-dependency Swift 6 repository; expands code-signing and notarization complexity with nested XPC helper services; requires maintaining a separate EdDSA signing key lifecycle alongside Apple Developer ID + notarization; diverges from the native Swift updater already proven in Tivano and Token Taken.
   - *Verdict*: **Rejected**.

2. **Zero-dependency native Swift updater (`AppUpdateKit`, aligned with Tivano and Token Taken)**
   - *Pros*: Zero external dependencies; clean `Markode (App) → AppUpdateKit` separation where channel rules, SemVer pre-release comparison, feed decoding, bilingual release-note parsing, checking, and fail-closed DMG installation live in the locally synced `Packages/AppUpdateKit` package (covered by offline tests in `MarkodeCoreTests` and shared test vectors); relies directly on Apple's Developer ID + notarization trust root (`SecStaticCode` + `spctl`) plus SHA-256 digest verification; consistent operational scripts and feed conventions across the app family.
   - *Cons*: Ships full DMGs rather than binary deltas (minor impact given Markode's small binary footprint) and owns the mount/verify/replace handoff code directly.
   - *Verdict*: **Chosen**.

### Channel Identity

3. **Separate bundle identifiers per channel (`dev.tivano.Markode`, `dev.tivano.Markode.preview`, `dev.tivano.Markode.beta`)**
   - *Pros*: Allows installing Stable, Preview, and Beta side by side.
   - *Cons*: macOS binds Screen Recording TCC consent to the bundle identifier and code signature—switching channels would force users through repeated Screen Recording prompts and leave duplicate entries in System Settings; multiple installations would either fragment the local staging tray (`~/Library/Application Support/Markode/`) or contend on the same `pool.json` and global shortcut (`⌃⌥M`).
   - *Verdict*: **Rejected**.

4. **Single production bundle identifier (`dev.tivano.Markode`) with three cumulative channels (`Stable`, `Preview`, `Beta`)**
   - *Pros*: Upgrading or switching channels in place preserves the macOS Screen Recording TCC grant, global shortcut registration, preferences, and local staging tray without re-onboarding; cumulative channel membership ensures `Preview` and `Beta` users automatically advance onto newer `Stable` releases rather than getting stranded on an older pre-release tag; separate notarized DMG artifacts per channel remain downloadable for direct distribution.
   - *Cons*: Users cannot run two release channels simultaneously on the same Mac.
   - *Verdict*: **Chosen**.

## Decision

1. **Adopt a zero-dependency native Swift updater via `Packages/AppUpdateKit` and `Markode/Updates`**:
   - **`Packages/AppUpdateKit/`**: Locally synced Swift 6 package (`UpdateConfiguration.swift`, `UpdateFeed.swift`, `ReleaseNotesDigest.swift`, `UpdateChecker.swift`, `AppUpdater.swift`, `UpdateDownloader.swift`, `AppBundleInstaller.swift`) and Python stdlib release CLI (`CLI/update_kit.py`), free of app-specific UI strings (see [Packages/AppUpdateKit/README.md](../../Packages/AppUpdateKit/README.md)). Defines the `Stable`, `Preview`, and `Beta` channels, SemVer + pre-release parsing and ordering, cumulative channel filtering, static `updates.json` and GitHub Releases JSON decoding, bilingual (`English` / `简体中文`) release-note digestion, concurrent source checking, and fail-closed DMG download, verification, and atomic replacement. Feed and release-note behavior is verified offline in `MarkodeCoreTests` (`UpdateFeedTests.swift`, `ReleaseNotesDigestTests.swift`).
   - **`Markode/Updates/`**: App-layer configuration and localized copy (`MarkodeUpdates.swift`, `UpdateChannel+Display.swift`), wiring Markode's feed URLs, signing requirements, developer-tools installer probe, and localized status/error labels.
   - **Release-only gating, no developer-tools dependency**: Update checks and installation run only in Developer ID-signed Release builds (Debug, ad-hoc, or unsigned builds never self-replace). Installation runs through `/bin/sh` and programs that ship with macOS (`AppUpdateKit` v0.1.3 or later), so it works on Macs without Xcode or the command line tools.

2. **Share the single bundle identifier `dev.tivano.Markode` across three cumulative channels**:
   - All `Stable`, `Preview`, and `Beta` artifacts build with `PRODUCT_BUNDLE_IDENTIFIER = dev.tivano.Markode`, `DEVELOPMENT_TEAM = 5WF7HRPLRX`, `CODE_SIGN_IDENTITY = "Developer ID Application"`, and Hardened Runtime enabled.
   - Channel eligibility is strictly cumulative:
     - **`Stable`**: accepts stable releases only (`X.Y.Z`).
     - **`Preview`**: accepts `Stable` and `Preview` releases (`X.Y.Z`, `X.Y.Z-preview.N`).
     - **`Beta`**: accepts `Stable`, `Preview`, and `Beta` releases (`X.Y.Z`, `X.Y.Z-preview.N`, `X.Y.Z-beta.N`).
   - Sharing `dev.tivano.Markode` guarantees that switching channels or taking an in-place update retains macOS Screen Recording TCC consent and seamless access to `~/Library/Application Support/Markode/`.

3. **Record the full release identifier in `Info.plist` under `MarkodeReleaseVersion`**:
   - macOS tooling expects `CFBundleShortVersionString` (`MARKETING_VERSION`) to remain a numeric `X.Y.Z` triple and `CFBundleVersion` (`CURRENT_PROJECT_VERSION`) to be a monotonically increasing integer.
   - Every build writes the exact semantic release tag (for example `0.2.0`, `0.2.0-preview.1`, or `0.2.0-beta.2`) to `MarkodeReleaseVersion` in `Markode/Resources/Info.plist`.
   - `UpdateChecker` reads `MarkodeReleaseVersion` first (falling back to `CFBundleShortVersionString` if absent) so pre-release precedence (`0.2.0-beta.1 < 0.2.0-preview.1 < 0.2.0`) and same-base upgrades from pre-release to Stable compare deterministically. Concrete version bump criteria, monotonic build rules, and release guards are specified in [ADR 0005](0005-versioning-and-release-guards.md).

4. **Resolve updates via concurrent multi-source feeds and enforce a fail-closed verification chain**:
   - **Concurrent source fetch**: Every update check queries four HTTPS endpoints at the same time in an ephemeral session—the three static `updates.json` mirrors (`elijah.ac.cn`, `elijah7x.github.io`, and `raw.githubusercontent.com`) plus the GitHub Releases API (`elijah7x/markode`)—and evaluates the responses locally:
     - **Stable channel**: Accepts eligible `Stable` releases from the static `updates.json` mirrors and GitHub Releases (merging download mirrors when SHA-256 and file size match, and staying resilient even if the GitHub API is rate-limited). Static `updates.json` publishes `Stable` releases only.
     - **Preview and Beta channels**: Select the highest eligible release for the user's cumulative channel across GitHub Releases (including pre-releases) and static `Stable` feeds that carries a matching DMG asset and SHA-256 checksum.
   - **Fail-closed verification and atomic replacement** (`AppUpdater`): Before touching the installed app bundle, the updater executes every step below and aborts cleanly—leaving the running app untouched—on any error:
     1. **SHA-256 verification**: Download the release DMG over HTTPS to a temporary staging directory and verify its SHA-256 digest against the expected checksum from the manifest/release metadata.
     2. **Mount and bundle inspection**: Attach the DMG read-only (`nobrowse`) and locate `Markode.app`, verifying expected bundle identifier (`dev.tivano.Markode`) and version metadata.
     3. **`SecStaticCode` signature check**: Validate the staged `Markode.app` via `Security.framework` (`SecStaticCodeCreateWithPath` / `SecStaticCodeCheckValidity`) against a strict designated requirement pinning `Developer ID Application`, team `5WF7HRPLRX`, and bundle ID `dev.tivano.Markode`.
     4. **`spctl` notarization assessment**: Run `spctl --assess --type execute` against the staged bundle to confirm Apple notarization and Gatekeeper acceptance.
     5. **Atomic replacement and relaunch**: Copy the verified bundle alongside the destination app, perform an atomic filesystem swap, detach/clean temporary staging artifacts, and hand off relaunch to the newly installed bundle.

5. **Enforce strict privacy invariants**:
   - **Zero telemetry**: Markode collects no analytics, crash pings, install counts, or device/machine identifiers.
   - **Local-only channel preference**: The chosen update channel (`Stable` / `Preview` / `Beta`) is stored locally in user defaults and is never sent in query strings, custom HTTP headers, or request bodies; all four update endpoints are queried identically via anonymous, read-only `GET` requests that expose only standard HTTPS request metadata (client IP address and `User-Agent: Markode/<version>`; see [PRIVACY.md](../../PRIVACY.md)).
   - **Capture data never leaves the machine**: Frozen display frames, close-up crops, `pool.json`, and exported bundles remain strictly local under `~/Library/Application Support/Markode/` and are never read by or exposed to the update subsystem.

6. **Standardize the multi-channel notarized DMG build and release script matrix**:

   | Script | Responsibility |
   | --- | --- |
   | `scripts/package_local.sh` | Fast local Developer ID Release build installed directly to `/Applications/Markode.app` (no DMG, no notarization, never launches). |
   | `scripts/bump_version.py` | Single deterministic bump tool for `MARKETING_VERSION` and monotonic `CURRENT_PROJECT_VERSION` in `project.yml` (`patch`, `minor`, `major`, `build`, or `<X.Y.Z>`), keeping `MARKODE_RELEASE_VERSION` as `$(MARKETING_VERSION)` (prereleases override it via `--release-version` / `MARKODE_RELEASE_VERSION`). |
   | `scripts/build_changelog.py` | Validates bilingual (`English` / `简体中文`) `CHANGELOG.md` structure (`--check <version>`) and extracts per-version release notes for GitHub Releases and feeds. |
   | `scripts/release.sh` | Enforces upfront release guards (also runnable standalone via `scripts/release.sh --check-only`), builds the Developer ID Release archive for a target channel, packages the DMG, submits for Apple notarization, staples the ticket, and generates Stable `updates.json`. |
   | `scripts/publish_release.sh` | Uploads the notarized DMG and extracted bilingual release notes to GitHub Releases (`elijah7x/markode`), marking `Preview` and `Beta` as pre-releases. |
   | `scripts/make_update_feed.py` | Stateless generator and validator for the Stable `updates.json` manifest (version, build, DMG URL, SHA-256, bilingual notes) from release artifacts and `CHANGELOG.md`. |
   | `scripts/publish_update_feed.py` | Validates and publishes the Stable `updates.json` feed to the `gh-pages` branch (serving both `elijah7x.github.io` and `raw.githubusercontent.com`; the `elijah.ac.cn` mirror hosts the matching feed file). |
   | `scripts/test_versioning.py` | Offline regression test suite covering `scripts/bump_version.py`, `scripts/release.sh --check-only` guards, and `scripts/make_update_feed.py` validation (see [ADR 0005](0005-versioning-and-release-guards.md)). |

## Consequences

- **Positive**: Aligns Markode's update and release infrastructure with Tivano and Token Taken with zero third-party dependencies; preserves macOS Screen Recording TCC consent and local staging tray continuity across all three channels; guarantees fail-closed cryptographic and Gatekeeper verification before replacing the installed app; keeps Stable updates resilient across three static mirrors plus GitHub Releases fallback; maintains strict zero-telemetry privacy.
- **Negative / Trade-offs**: Sharing `dev.tivano.Markode` prevents running Stable and Preview/Beta side by side on one Mac; updates transfer full DMGs instead of binary deltas; `Preview` and `Beta` checks depend on GitHub Releases API reachability and unauthenticated rate limits.
- **Operational requirements**: Releases must follow [ADR 0005](0005-versioning-and-release-guards.md) (passing `scripts/release.sh --check-only` and `python3 scripts/build_changelog.py --check <version>`), be signed with `Developer ID Application` (`5WF7HRPLRX`) and notarized via `scripts/release.sh`, and publish Stable feed updates via `scripts/publish_update_feed.py` (alongside syncing `elijah.ac.cn`) so `elijah.ac.cn`, `gh-pages`, and `raw.githubusercontent.com` stay in sync with GitHub Releases.
