#!/bin/bash
# Build, Developer-ID sign, package as a ULMO DMG, and optionally notarize/staple a
# Markode arm64 Release for any channel (stable, preview, or beta).
#
# Artifacts are written outside the repository under:
#   ../local-packages/markode/<releaseVersion>-<build>/   (DerivedData, DMG staging, dSYMs, notes, Stable updates.json)
#   ../local-packages/Markode-<releaseVersion>-<build>.dmg
#   ../local-packages/Markode-<releaseVersion>-<build>.dmg.json
#
# Usage:
#   [MARKODE_RELEASE_VERSION=<ver>] scripts/release.sh --check-only [--release-version <ver>]
#   NOTARY_PROFILE=<profile> scripts/release.sh [all] [--release-version <ver>] [--no-wait]
#   scripts/release.sh --skip-notarize [--release-version 0.1.0-preview.1]
set -euo pipefail

usage() {
    cat >&2 <<EOF
Usage:
  [MARKODE_RELEASE_VERSION=<ver>] $0 --check-only [--release-version <ver>]
  [MARKODE_TEAM_ID=5WF7HRPLRX] [NOTARY_PROFILE=Notarize] [MARKODE_RELEASE_VERSION=<ver>] $0 [all] [options]

Options:
  --check-only             Run upfront repository release preflight gates and exit without building.
  --release-version <ver>  Override MARKODE_RELEASE_VERSION (X.Y.Z, X.Y.Z-preview.N, or X.Y.Z-beta.N).
  --team-id <team>         Override MARKODE_TEAM_ID (default: 5WF7HRPLRX).
  --notary-profile <name>  Override NOTARY_PROFILE keychain profile for notarytool.
  --base-url <url>         Override MARKODE_UPDATE_BASE_URL for Stable updates.json.
  --no-wait                Submit notarization without waiting for completion.
  --skip-notarize          Build, sign, and create the ULMO DMG locally without calling notarytool/stapler.
  -h, --help               Show this help message.

Environment:
  MARKODE_TEAM_ID          Apple Developer Team ID (default: 5WF7HRPLRX).
  MARKODE_SIGNING_IDENTITY Explicit Developer ID Application identity (SHA-1 or full name).
  MARKODE_RELEASE_VERSION  Release version override when --release-version is omitted.
  NOTARY_PROFILE           Keychain profile name for xcrun notarytool (default: Notarize).
  MARKODE_UPDATE_BASE_URL  HTTPS directory URL for Stable updates.json
                           (default: https://github.com/elijah7x/markode/releases/download/v<version>).
  MARKODE_RELEASE_NOTES    Optional path to release notes Markdown file (skips CHANGELOG.md check when non-empty).
  MARKODE_ALLOW_DIRTY      Set to 1 to bypass the clean Git working tree preflight check.
  MARKODE_ARTIFACTS_ROOT   Optional absolute directory outside the repo for local-packages/.
EOF
    exit "${1:-2}"
}

check_only=0
wait_for_notarization=1
skip_notarize=0
cli_release_version=""
cli_team_id=""
cli_notary_profile=""
cli_base_url=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        all)
            shift
            ;;
        --check-only)
            check_only=1
            shift
            ;;
        --release-version)
            [[ $# -ge 2 && -n "$2" ]] || usage 2
            cli_release_version="$2"
            shift 2
            ;;
        --release-version=*)
            cli_release_version="${1#--release-version=}"
            [[ -n "$cli_release_version" ]] || usage 2
            shift
            ;;
        --team-id)
            [[ $# -ge 2 ]] || usage 2
            cli_team_id="$2"
            shift 2
            ;;
        --team-id=*)
            cli_team_id="${1#--team-id=}"
            shift
            ;;
        --notary-profile)
            [[ $# -ge 2 ]] || usage 2
            cli_notary_profile="$2"
            shift 2
            ;;
        --notary-profile=*)
            cli_notary_profile="${1#--notary-profile=}"
            shift
            ;;
        --base-url)
            [[ $# -ge 2 ]] || usage 2
            cli_base_url="$2"
            shift 2
            ;;
        --base-url=*)
            cli_base_url="${1#--base-url=}"
            shift
            ;;
        --no-wait)
            wait_for_notarization=0
            shift
            ;;
        --skip-notarize)
            skip_notarize=1
            shift
            ;;
        -h|--help)
            usage 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            usage 2
            ;;
    esac
done

if [[ $check_only -eq 1 && ( $skip_notarize -eq 1 || $wait_for_notarization -eq 0 ) ]]; then
    echo "error: --check-only cannot be combined with --skip-notarize or --no-wait" >&2
    exit 2
fi
if [[ $skip_notarize -eq 1 && $wait_for_notarization -eq 0 ]]; then
    echo "error: --skip-notarize and --no-wait cannot be combined" >&2
    exit 2
fi

team_id="${cli_team_id:-${MARKODE_TEAM_ID:-5WF7HRPLRX}}"
profile="${cli_notary_profile:-${NOTARY_PROFILE:-Notarize}}"
if [[ $check_only -eq 0 ]]; then
    if [[ -z "$team_id" ]]; then
        echo "error: MARKODE_TEAM_ID must not be empty" >&2
        exit 2
    fi
    if [[ $skip_notarize -eq 0 && -z "$profile" ]]; then
        echo "error: NOTARY_PROFILE (or --notary-profile) is required unless --skip-notarize or --check-only is set" >&2
        usage 2
    fi
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"

required_tools=(git python3)
if [[ $check_only -eq 0 ]]; then
    required_tools+=(xcodegen xcodebuild codesign security diskutil lipo shasum ditto strip nm strings file)
    if [[ $skip_notarize -eq 0 ]]; then
        required_tools+=(xcrun spctl)
    fi
fi
for tool in "${required_tools[@]}"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "$tool is required" >&2
        exit 1
    fi
done

# Preflight (a): Require a clean Git working tree unless explicitly overridden.
if [[ "${MARKODE_ALLOW_DIRTY:-0}" != "1" ]]; then
    dirty_status="$(git -C "$root" status --porcelain)"
    if [[ -n "$dirty_status" ]]; then
        echo "Working tree is not clean; commit or stash changes before releasing (or set MARKODE_ALLOW_DIRTY=1 to override):" >&2
        printf '%s\n' "$dirty_status" >&2
        exit 1
    fi
fi

# Preflight (b): Validate project.yml version settings and release channel version.
resolved_override="${cli_release_version:-${MARKODE_RELEASE_VERSION:-}}"
version_meta="$(python3 - "$root/project.yml" "$resolved_override" <<'PY'
import re
import sys
from pathlib import Path

project_path = Path(sys.argv[1])
if not project_path.is_file():
    sys.stderr.write(f"project.yml not found: {project_path}\n")
    sys.exit(1)

project_text = project_path.read_text(encoding="utf-8")
override = sys.argv[2].strip()

SEMVER_CORE_RE = re.compile(
    r"\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\Z"
)
POSITIVE_INT_RE = re.compile(r"\A[1-9][0-9]*\Z")
EXPECTED_RELEASE_SETTING = "$(MARKETING_VERSION)"


def yaml_setting_pattern(key):
    return re.compile(
        r"\A(?P<prefix>[ \t]*"
        + re.escape(key)
        + r"[ \t]*:[ \t]*)(?:"
        + r'"(?P<dval>[^"]*)"'
        + r"|'(?P<sval>[^']*)'"
        + r"|(?P<uval>[^#\"']*?)"
        + r")(?P<suffix>[ \t]*(?:#.*)?)\Z"
    )


def extract_yaml_setting(key):
    pattern = yaml_setting_pattern(key)
    matches = []
    for raw_line in project_text.splitlines():
        match = pattern.match(raw_line)
        if match:
            value = match.group("dval")
            if value is None:
                value = match.group("sval")
            if value is None:
                value = match.group("uval")
            matches.append(value)
    if len(matches) == 0:
        sys.stderr.write(f"Could not find {key} in project.yml\n")
        sys.exit(1)
    if len(matches) > 1:
        sys.stderr.write(f"Found multiple {key} entries in project.yml\n")
        sys.exit(1)
    return matches[0]


version = extract_yaml_setting("MARKETING_VERSION")
project_release = extract_yaml_setting("MARKODE_RELEASE_VERSION")
build = extract_yaml_setting("CURRENT_PROJECT_VERSION")

if not SEMVER_CORE_RE.fullmatch(version):
    sys.stderr.write(
        f"MARKETING_VERSION must be strict 3-part SemVer X.Y.Z without leading zeros: {version}\n"
    )
    sys.exit(1)

if not POSITIVE_INT_RE.fullmatch(build):
    sys.stderr.write(
        f"CURRENT_PROJECT_VERSION must be a positive integer without leading zeros: {build}\n"
    )
    sys.exit(1)

if project_release != EXPECTED_RELEASE_SETTING:
    sys.stderr.write(
        f"MARKODE_RELEASE_VERSION in project.yml must remain '{EXPECTED_RELEASE_SETTING}' "
        f"(got '{project_release}'); do not hardcode prerelease or literal versions in project.yml—"
        "pass --release-version or MARKODE_RELEASE_VERSION at release time\n"
    )
    sys.exit(1)

release_version = override if override else version

if release_version == version:
    channel = "stable"
else:
    prerelease = re.fullmatch(
        r"\A" + re.escape(version) + r"-(preview|beta)\.([1-9][0-9]*)\Z",
        release_version,
    )
    if not prerelease:
        sys.stderr.write(
            f"MARKODE_RELEASE_VERSION ({release_version}) must be '{version}', "
            f"'{version}-preview.<N>', or '{version}-beta.<N>' (N >= 1, no leading zero)\n"
        )
        sys.exit(1)
    channel = prerelease.group(1)

print(f"{version}\t{release_version}\t{build}\t{channel}")
PY
)"
IFS=$'\t' read -r version release_version build_number channel <<< "$version_meta"

# Preflight (c): Require valid bilingual CHANGELOG.md section unless explicit non-empty release notes are given.
if [[ -n "${MARKODE_RELEASE_NOTES:-}" ]]; then
    if [[ ! -f "$MARKODE_RELEASE_NOTES" || ! -s "$MARKODE_RELEASE_NOTES" ]]; then
        echo "MARKODE_RELEASE_NOTES must point to an existing non-empty file: $MARKODE_RELEASE_NOTES" >&2
        exit 1
    fi
else
    python3 "$root/scripts/build_changelog.py" --check "$release_version"
fi

# Preflight (d): Enforce Git release tag version and build monotonicity.
python3 - "$root" "$release_version" "$build_number" <<'PY'
import re
import subprocess
import sys

root, release_version, build_number_str = sys.argv[1], sys.argv[2], sys.argv[3]
build_number = int(build_number_str)

RELEASE_VERSION_RE = re.compile(
    r"\A((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))"
    r"(?:-(beta|preview)\.([1-9][0-9]*))?\Z"
)
RELEASE_TAG_RE = re.compile(
    r"\Av((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))"
    r"(?:-(beta|preview)\.([1-9][0-9]*))?\Z"
)
BUILD_LINE_RE = re.compile(
    r'^[ \t]*CURRENT_PROJECT_VERSION[ \t]*:[ \t]*["\']?([0-9]+)["\']?(?:[ \t]*(?:#.*))?$',
    re.MULTILINE,
)
CHANNEL_ORDER = {"beta": 0, "preview": 1, None: 2}


def version_key(core_str, channel, pre_str):
    parts = core_str.split(".")
    major, minor, patch = int(parts[0]), int(parts[1]), int(parts[2])
    pre_num = int(pre_str) if pre_str is not None else 0
    return (major, minor, patch, CHANNEL_ORDER[channel], pre_num)


rel_match = RELEASE_VERSION_RE.fullmatch(release_version)
if not rel_match:
    sys.stderr.write(f"Invalid release version: {release_version}\n")
    sys.exit(1)

release_key = version_key(rel_match.group(1), rel_match.group(2), rel_match.group(3))
current_tag = f"v{release_version}"

head_proc = subprocess.run(
    ["git", "-C", root, "rev-parse", "HEAD^{commit}"],
    capture_output=True,
    text=True,
)
if head_proc.returncode != 0:
    sys.stderr.write(f"Could not resolve HEAD commit: {head_proc.stderr.strip()}\n")
    sys.exit(1)
head_commit = head_proc.stdout.strip()

tags_proc = subprocess.run(
    ["git", "-C", root, "tag", "--list"],
    capture_output=True,
    text=True,
)
if tags_proc.returncode != 0:
    sys.stderr.write(f"Could not list Git tags: {tags_proc.stderr.strip()}\n")
    sys.exit(1)

highest_version_tag = None
highest_build_tag = None

for raw_tag in tags_proc.stdout.splitlines():
    tag = raw_tag.strip()
    if not tag:
        continue
    match = RELEASE_TAG_RE.fullmatch(tag)
    if not match:
        continue

    if tag == current_tag:
        tag_commit_proc = subprocess.run(
            ["git", "-C", root, "rev-parse", f"{tag}^{{commit}}"],
            capture_output=True,
            text=True,
        )
        if tag_commit_proc.returncode != 0:
            sys.stderr.write(
                f"Could not resolve tag {tag}: {tag_commit_proc.stderr.strip()}\n"
            )
            sys.exit(1)
        if tag_commit_proc.stdout.strip() == head_commit:
            continue

    tag_key = version_key(match.group(1), match.group(2), match.group(3))
    if highest_version_tag is None or tag_key > highest_version_tag[0]:
        highest_version_tag = (tag_key, tag)

    show_proc = subprocess.run(
        ["git", "-C", root, "show", f"{tag}:project.yml"],
        capture_output=True,
        text=True,
    )
    if show_proc.returncode != 0:
        stderr = show_proc.stderr.strip()
        if "does not exist" in stderr or "exists on disk, but not in" in stderr:
            continue
        sys.stderr.write(f"Could not read {tag}:project.yml: {stderr}\n")
        sys.exit(1)

    build_match = BUILD_LINE_RE.search(show_proc.stdout)
    if build_match:
        tag_build = int(build_match.group(1))
        if highest_build_tag is None or tag_build > highest_build_tag[0]:
            highest_build_tag = (tag_build, tag)

errors = []
if highest_version_tag is not None and release_key <= highest_version_tag[0]:
    errors.append(
        f"Release version {release_version} must be strictly greater than "
        f"existing release tag {highest_version_tag[1]}"
    )
if highest_build_tag is not None and build_number <= highest_build_tag[0]:
    errors.append(
        f"Build number {build_number} must be strictly greater than "
        f"existing release tag {highest_build_tag[1]} (build {highest_build_tag[0]})"
    )

if errors:
    for error in errors:
        sys.stderr.write(error + "\n")
    sys.exit(1)
PY

if [[ $check_only -eq 1 ]]; then
    echo "PASS: release checks succeeded for $release_version (build $build_number, channel $channel)"
    exit 0
fi

release_commit="$(git -C "$root" rev-parse --verify "HEAD^{commit}")"

write_dmg_manifest() {
    local manifest_path="$1"
    local dmg_path="$2"
    local commit_sha="$3"
    local rel_ver="$4"
    local mkt_ver="$5"
    local bld_num="$6"
    local ch_name="$7"
    local sha256_hex="$8"

    python3 - "$manifest_path" "$dmg_path" "$commit_sha" "$rel_ver" "$mkt_ver" "$bld_num" "$ch_name" "$sha256_hex" <<'PY'
import json
import os
import sys
import tempfile
from pathlib import Path

manifest_path = Path(sys.argv[1])
dmg_path = Path(sys.argv[2])
payload = {
    "schema_version": 1,
    "commit": sys.argv[3],
    "release_version": sys.argv[4],
    "version": sys.argv[5],
    "build": sys.argv[6],
    "channel": sys.argv[7],
    "dmg": dmg_path.name,
    "sha256": sys.argv[8],
}
content = json.dumps(payload, indent=2, ensure_ascii=False) + "\n"
manifest_path.parent.mkdir(parents=True, exist_ok=True)
tmp_path = None
try:
    with tempfile.NamedTemporaryFile(
        mode="w",
        encoding="utf-8",
        dir=str(manifest_path.parent),
        prefix=f".{manifest_path.name}.",
        suffix=".tmp",
        delete=False,
    ) as handle:
        tmp_path = Path(handle.name)
        handle.write(content)
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(tmp_path, manifest_path)
except Exception:
    if tmp_path is not None:
        try:
            tmp_path.unlink()
        except OSError:
            pass
    raise
PY
}

if [[ -n "${MARKODE_SIGNING_IDENTITY:-}" ]]; then
    identity="$MARKODE_SIGNING_IDENTITY"
else
    identities_output="$(security find-identity -v -p codesigning)"
    identity="$(python3 - "$team_id" "$identities_output" <<'PY'
import re
import sys

team_id = sys.argv[1]
output = sys.argv[2]
pattern = re.compile(
    r'^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"Developer ID Application:.*\('
    + re.escape(team_id)
    + r'\)"\s*$'
)
matches = []
for line in output.splitlines():
    match = pattern.match(line)
    if match:
        matches.append((match.group(1).upper(), line.strip()))

if len(matches) == 0:
    sys.stderr.write(f"No valid 'Developer ID Application' identity found for team {team_id}\n")
    sys.exit(1)
if len(matches) > 1:
    sys.stderr.write(
        f"Multiple 'Developer ID Application' identities found for team {team_id}; "
        "set MARKODE_SIGNING_IDENTITY explicitly:\n"
    )
    for _, line in matches:
        sys.stderr.write(f"  {line}\n")
    sys.exit(1)

print(matches[0][0])
PY
)"
fi

if [[ -n "${MARKODE_ARTIFACTS_ROOT:-}" ]]; then
    case "$MARKODE_ARTIFACTS_ROOT" in
        /*) artifacts="$MARKODE_ARTIFACTS_ROOT" ;;
        *) echo "MARKODE_ARTIFACTS_ROOT must be an absolute path" >&2; exit 1 ;;
    esac
else
    if common_dir="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
        common_dir="$(cd "$common_dir" && pwd -P)"
        checkout="$(dirname "$common_dir")"
        artifacts="$(dirname "$checkout")"
    else
        artifacts="$(dirname "$root")"
    fi
fi
mkdir -p "$artifacts"
artifacts="$(cd "$artifacts" && pwd -P)"
case "$artifacts/" in
    "$root/"*) echo "Release artifacts must be outside the source tree" >&2; exit 1 ;;
esac

release_dir="$artifacts/local-packages/markode/$release_version-$build_number"
derived_data="$release_dir/DerivedData"
stage="$release_dir/DMG"
dmg="$artifacts/local-packages/Markode-$release_version-$build_number.dmg"
dmg_manifest="${dmg}.json"
mkdir -p "$release_dir"

echo "==> Building Markode $release_version (build $build_number, channel $channel, team $team_id)"
(cd "$root" && xcodegen generate --quiet)
xcodebuild \
    -project "$root/Markode.xcodeproj" \
    -scheme Markode \
    -configuration Release \
    -derivedDataPath "$derived_data" \
    ARCHS="arm64" \
    ONLY_ACTIVE_ARCH=NO \
    DEVELOPMENT_TEAM="$team_id" \
    CODE_SIGN_IDENTITY="$identity" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGNING_ALLOWED=YES \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    ENABLE_HARDENED_RUNTIME=YES \
    DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
    MARKODE_RELEASE_VERSION="$release_version" \
    build

app="$derived_data/Build/Products/Release/Markode.app"
main_executable="$app/Contents/MacOS/Markode"
if [[ ! -d "$app" || ! -f "$main_executable" ]]; then
    echo "Missing release product: $app" >&2
    exit 1
fi

info_plist="$app/Contents/Info.plist"
actual_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info_plist")"
actual_release_version="$(/usr/libexec/PlistBuddy -c 'Print :MarkodeReleaseVersion' "$info_plist")"
actual_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info_plist")"
if [[ "$actual_version" != "$version" ]]; then
    echo "$info_plist CFBundleShortVersionString ($actual_version) differs from expected ($version)" >&2
    exit 1
fi
if [[ "$actual_release_version" != "$release_version" ]]; then
    echo "$info_plist MarkodeReleaseVersion ($actual_release_version) differs from expected ($release_version)" >&2
    exit 1
fi
if [[ "$actual_build" != "$build_number" ]]; then
    echo "$info_plist CFBundleVersion ($actual_build) differs from expected ($build_number)" >&2
    exit 1
fi

# Markode release builds ship for Apple silicon only.
archs="$(lipo -archs "$main_executable")"
if [[ "$archs" != "arm64" ]]; then
    echo "$main_executable reports '$archs'; the release must be arm64 only" >&2
    exit 1
fi

# Preserve dSYMs alongside the package for crash symbolication.
products="$derived_data/Build/Products/Release"
rm -rf "$release_dir/dSYMs"
mkdir -p "$release_dir/dSYMs"
dsym_count=0
for dsym in "$products"/*.dSYM; do
    if [[ -d "$dsym" ]]; then
        ditto "$dsym" "$release_dir/dSYMs/$(basename "$dsym")"
        dsym_count=$((dsym_count + 1))
    fi
done
if [[ "$dsym_count" -eq 0 ]]; then
    echo "No dSYMs found in $products; release builds must preserve dSYMs for symbolication" >&2
    exit 1
fi

# Strip debugging symbols from the main executable and any nested Mach-O, then
# fail if nm -ap or strings still exposes /Users/ paths.
macho_files=()
nested_machos=()
nested_macho_count=0
main_macho_found=0
scan_tmp="$(mktemp -t markode-macho-scan)"
trap 'rm -f "$scan_tmp"' EXIT

while IFS= read -r -d '' candidate; do
    file_desc="$(file -b -- "$candidate")"
    if [[ "$file_desc" == *Mach-O* ]]; then
        macho_files+=("$candidate")
        if [[ "$candidate" == "$main_executable" ]]; then
            main_macho_found=1
        else
            nested_machos+=("$candidate")
            nested_macho_count=$((nested_macho_count + 1))
        fi
    fi
done < <(find "$app" -type f -print0)

if [[ "$main_macho_found" -ne 1 ]]; then
    echo "Main executable $main_executable was not identified as a Mach-O binary" >&2
    exit 1
fi

for macho in "${macho_files[@]}"; do
    strip -S "$macho"
    nm -ap "$macho" > "$scan_tmp"
    if grep -Fq "/Users/" "$scan_tmp"; then
        echo "Refusing release: 'nm -ap' still contains '/Users/' in $macho after strip -S:" >&2
        grep -F "/Users/" "$scan_tmp" | head -n 20 >&2 || true
        exit 1
    fi
    strings "$macho" > "$scan_tmp"
    if grep -Fq "/Users/" "$scan_tmp"; then
        echo "Refusing release: 'strings' still contains '/Users/' in $macho after strip -S:" >&2
        grep -F "/Users/" "$scan_tmp" | head -n 20 >&2 || true
        exit 1
    fi
done
rm -f "$scan_tmp"

if [[ "$nested_macho_count" -gt 0 ]]; then
    for nested_macho in "${nested_machos[@]}"; do
        codesign --force --options runtime --timestamp --sign "$identity" "$nested_macho"
    done
fi

codesign --force --options runtime --timestamp --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
sign_details="$(codesign -dv --verbose=2 "$app" 2>&1)"
grep -q '^Authority=Developer ID Application:' <<<"$sign_details" || {
    echo "App is not signed with a Developer ID Application identity." >&2
    exit 1
}
grep -q 'flags=.*runtime' <<<"$sign_details" || {
    echo "Hardened runtime is not enabled on $app." >&2
    exit 1
}

rm -rf "$stage"
mkdir -p "$stage"
ditto "$app" "$stage/Markode.app"
if [[ -f "$root/LICENSE" ]]; then
    cp "$root/LICENSE" "$stage/LICENSE"
fi
ln -s /Applications "$stage/Applications"
rm -f "$dmg" "$dmg_manifest"
diskutil image create from --format ULMO --volumeName "Markode" "$stage" "$dmg"

# Sign the DMG itself so codesign --verify and spctl assess the primary signature.
codesign --force --timestamp --sign "$identity" "$dmg"
codesign --verify --strict "$dmg"

feed="$release_dir/updates.json"
update_base_url="${cli_base_url:-${MARKODE_UPDATE_BASE_URL:-https://github.com/elijah7x/markode/releases/download/v$version}}"
feed_args=(
    --dmg "$dmg"
    --version "$version"
    --build "$build_number"
    --base-url "$update_base_url"
    --minimum-system-version "15.0"
    --output "$feed"
)

extracted_notes=""
if [[ -n "${MARKODE_RELEASE_NOTES:-}" ]]; then
    feed_args+=(--notes-file "$MARKODE_RELEASE_NOTES")
else
    candidate_notes="$release_dir/release-notes-$release_version.md"
    python3 "$root/scripts/build_changelog.py" --section "$release_version" >"$candidate_notes"
    if [[ ! -s "$candidate_notes" ]]; then
        rm -f "$candidate_notes"
        echo "Extracted CHANGELOG.md section for $release_version is empty" >&2
        exit 1
    fi
    extracted_notes="$candidate_notes"
    feed_args+=(--notes-file "$extracted_notes")
fi

if [[ $skip_notarize -eq 1 ]]; then
    dmg_sha256="$(shasum -a 256 "$dmg" | awk '{print $1}')"
    write_dmg_manifest "$dmg_manifest" "$dmg" "$release_commit" "$release_version" "$version" "$build_number" "$channel" "$dmg_sha256"
    echo "Note: --skip-notarize enabled; skipped notarytool and stapler. Do not publish an unnotarized DMG."
    echo "DMG SHA-256: $dmg_sha256"
    echo "DMG manifest: $dmg_manifest"
    if [[ "$channel" == "stable" ]]; then
        feed_path="$(python3 "$root/scripts/make_update_feed.py" "${feed_args[@]}")"
        echo "Update feed (unnotarized dry-run): $feed_path"
    else
        echo "Note: updates.json is Stable-only and was not generated for this $channel release."
        echo "Update channel: $channel"
        echo "Recommended GitHub prerelease tag: v$release_version"
        echo "Reminder: notarize and staple before publishing on GitHub Releases with --prerelease."
    fi
elif [[ $wait_for_notarization -eq 1 ]]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    spctl --assess --type open --context context:primary-signature --ignore-cache --no-cache "$dmg"

    dmg_sha256="$(shasum -a 256 "$dmg" | awk '{print $1}')"
    write_dmg_manifest "$dmg_manifest" "$dmg" "$release_commit" "$release_version" "$version" "$build_number" "$channel" "$dmg_sha256"
    echo "DMG manifest: $dmg_manifest"
    if [[ "$channel" == "stable" ]]; then
        feed_path="$(python3 "$root/scripts/make_update_feed.py" "${feed_args[@]}")"
        echo "Update feed: $feed_path"
        echo "DMG SHA-256: $dmg_sha256"
    else
        echo "Note: updates.json is Stable-only and was not generated for this $channel release."
        echo "Update channel: $channel"
        echo "Recommended GitHub prerelease tag: v$release_version"
        echo "Reminder: publish this release on GitHub Releases with --prerelease (scripts/publish_release.sh adds it automatically)."
        echo "DMG SHA-256: $dmg_sha256"
    fi
else
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --no-wait
    echo "Notarization was submitted without waiting. After acceptance, run:"
    echo "  xcrun stapler staple \"$dmg\""
    echo "  xcrun stapler validate \"$dmg\""
    echo "  spctl --assess --type open --context context:primary-signature --ignore-cache --no-cache \"$dmg\""
    echo "  dmg_sha256=\"\$(shasum -a 256 \"$dmg\" | awk '{print \$1}')\""
    printf '  python3 -c '\''import json, pathlib, sys; pathlib.Path(sys.argv[1]).write_text(json.dumps({"schema_version":1,"commit":sys.argv[2],"release_version":sys.argv[3],"version":sys.argv[4],"build":sys.argv[5],"channel":sys.argv[6],"dmg":pathlib.Path(sys.argv[7]).name,"sha256":sys.argv[8]}, indent=2) + "\\n", encoding="utf-8")'\'' %q %q %q %q %q %q %q "$dmg_sha256"\n' \
        "$dmg_manifest" "$release_commit" "$release_version" "$version" "$build_number" "$channel" "$dmg"
    if [[ "$channel" == "stable" ]]; then
        printf '  python3 %q' "$root/scripts/make_update_feed.py"
        printf ' %q' "${feed_args[@]}"
        printf '\n'
    else
        echo "Note: updates.json is Stable-only and is not generated for $channel releases."
        echo "Update channel: $channel"
        echo "Recommended GitHub prerelease tag: v$release_version"
        echo "Reminder: after stapling, publish this release on GitHub Releases with --prerelease."
    fi
fi

echo "Release version: $release_version (build $build_number, channel $channel)"
echo "dSYMs: $release_dir/dSYMs"
if [[ -n "$extracted_notes" ]]; then
    echo "Release notes: $extracted_notes"
fi
echo "Release artifact: $dmg"
