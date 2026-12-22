#!/bin/bash
# Publish a notarized Markode DMG to GitHub Releases.
#
# Verifies the release provenance manifest (<dmg>.json), fetches and verifies the
# Git release tag locally and on origin against the recorded commit, verifies the
# Developer ID code signature (Team OU), notarization stapler ticket, and Gatekeeper
# spctl assessment, extracts and validates bilingual release notes from CHANGELOG.md,
# and runs `gh release create --verify-tag` with the single DMG asset. Preview and
# Beta releases automatically pass `--prerelease --latest=false`.
#
# Usage:
#   scripts/publish_release.sh [path/to/Markode-<releaseVersion>-<build>.dmg] [options]
#   scripts/publish_release.sh --dmg ../local-packages/Markode-0.1.0-preview.1-3.dmg --dry-run
set -euo pipefail

usage() {
    cat >&2 <<EOF
Usage: $0 [path/to/Markode-<releaseVersion>-<build>.dmg] [options]

Options:
  --dmg <path>             Path to the notarized DMG (defaults to ../local-packages/Markode-<ver>-<build>.dmg).
  --release-version <ver>  Expected release version when inferring default DMG path or cross-checking filename.
  --target <ref>           Optional commit SHA or branch for gh release create --target.
  --repo <owner/repo>      GitHub repository (default: elijah7x/markode or MARKODE_GITHUB_REPO).
  --dry-run                Verify DMG and CHANGELOG locally and print the gh command without publishing.
  -h, --help               Show this help message.

Environment:
  MARKODE_GITHUB_REPO      Default GitHub repository (default: elijah7x/markode).
  MARKODE_TEAM_ID          Expected Developer ID Team OU (default: 5WF7HRPLRX).
  MARKODE_RELEASE_VERSION  Optional expected release version override.
  MARKODE_ARTIFACTS_ROOT   Optional absolute directory for locating default local-packages/ DMG.
EOF
    exit "${1:-2}"
}

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
project="${MARKODE_GITHUB_REPO:-elijah7x/markode}"
team_id="${MARKODE_TEAM_ID:-5WF7HRPLRX}"
dmg=""
cli_release_version=""
target_ref="${RELEASE_REF:-}"
dry_run=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dmg)
            [[ $# -ge 2 ]] || usage 2
            dmg="$2"
            shift 2
            ;;
        --dmg=*)
            dmg="${1#--dmg=}"
            shift
            ;;
        --release-version)
            [[ $# -ge 2 ]] || usage 2
            cli_release_version="$2"
            shift 2
            ;;
        --release-version=*)
            cli_release_version="${1#--release-version=}"
            shift
            ;;
        --target)
            [[ $# -ge 2 ]] || usage 2
            target_ref="$2"
            shift 2
            ;;
        --target=*)
            target_ref="${1#--target=}"
            shift
            ;;
        --repo)
            [[ $# -ge 2 ]] || usage 2
            project="$2"
            shift 2
            ;;
        --repo=*)
            project="${1#--repo=}"
            shift
            ;;
        --dry-run)
            dry_run=1
            shift
            ;;
        -h|--help)
            usage 0
            ;;
        -*)
            echo "Unknown argument: $1" >&2
            usage 2
            ;;
        *)
            if [[ -n "$dmg" ]]; then
                echo "Unexpected extra positional argument: $1" >&2
                usage 2
            fi
            dmg="$1"
            shift
            ;;
    esac
done

required_tools=(git python3 codesign xcrun spctl shasum stat)
if [[ $dry_run -eq 0 ]]; then
    required_tools+=(gh)
fi
for tool in "${required_tools[@]}"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "$tool is required" >&2
        exit 1
    fi
done

# Resolve default DMG path outside the repo when --dmg / positional path was omitted.
if [[ -z "$dmg" ]]; then
    if [[ -n "${MARKODE_ARTIFACTS_ROOT:-}" ]]; then
        artifacts="$MARKODE_ARTIFACTS_ROOT"
    elif common_dir="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
        common_dir="$(cd "$common_dir" && pwd -P)"
        checkout="$(dirname "$common_dir")"
        artifacts="$(dirname "$checkout")"
    else
        artifacts="$(dirname "$root")"
    fi

    resolved_override="${cli_release_version:-${MARKODE_RELEASE_VERSION:-}}"
    default_meta="$(python3 - "$root/project.yml" "$resolved_override" <<'PY'
import re
import sys
from pathlib import Path

project_text = Path(sys.argv[1]).read_text(encoding="utf-8")
override = sys.argv[2].strip()

def read_setting(key):
    match = re.search(
        r"^[ \t]+" + re.escape(key) + r':[ \t]*"?([^"\n#]+?)"?[ \t]*(?:#.*)?$',
        project_text,
        re.MULTILINE,
    )
    return match.group(1).strip() if match else ""

version = read_setting("MARKETING_VERSION")
project_release = read_setting("MARKODE_RELEASE_VERSION")
build = read_setting("CURRENT_PROJECT_VERSION")
if project_release and project_release != "$(MARKETING_VERSION)":
    sys.stderr.write(
        f"MARKODE_RELEASE_VERSION in project.yml must remain '$(MARKETING_VERSION)', got {project_release!r}\n"
    )
    sys.exit(1)
release_version = override or version
print(f"{release_version}\t{build}")
PY
)"
    IFS=$'\t' read -r default_release_version default_build <<< "$default_meta"
    dmg="$artifacts/local-packages/Markode-$default_release_version-$default_build.dmg"
fi

if [[ ! -f "$dmg" ]]; then
    echo "No disk image found at $dmg. Run scripts/release.sh first." >&2
    exit 1
fi

dmg_name="$(basename "$dmg")"
expected_release_version="${cli_release_version:-${MARKODE_RELEASE_VERSION:-}}"
parsed_meta="$(python3 - "$dmg_name" "$expected_release_version" <<'PY'
import re
import sys

dmg_name = sys.argv[1]
expected = sys.argv[2].strip()

SEMVER_CORE_PATTERN = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
RELEASE_VERSION_RE = re.compile(
    r"\A" + SEMVER_CORE_PATTERN + r"(?:-(preview|beta)\.([1-9][0-9]*))?\Z"
)
DMG_NAME_RE = re.compile(
    r"\AMarkode-(" + SEMVER_CORE_PATTERN + r")(?:-(preview|beta)\.([1-9][0-9]*))?-([1-9][0-9]*)\.dmg\Z"
)
TAG_RE = re.compile(
    r"\Av" + SEMVER_CORE_PATTERN + r"(?:-(preview|beta)\.([1-9][0-9]*))?\Z"
)

if expected and not RELEASE_VERSION_RE.fullmatch(expected):
    sys.stderr.write(
        f"Invalid requested release version '{expected}'. Expected strict 3-part SemVer X.Y.Z "
        "without leading zeros, optionally with -preview.<N> or -beta.<N> (N >= 1, no leading zero).\n"
    )
    sys.exit(1)

match = DMG_NAME_RE.fullmatch(dmg_name)
if not match:
    sys.stderr.write(
        f"Invalid DMG filename '{dmg_name}'. Expected Markode-<releaseVersion>-<build>.dmg "
        "with non-leading-zero SemVer, prerelease N >= 1, and positive build number "
        "(e.g. Markode-0.1.0-2.dmg or Markode-0.2.0-preview.1-3.dmg).\n"
    )
    sys.exit(1)

marketing, pre_channel, pre_num, build = match.groups()
if pre_channel:
    release_version = f"{marketing}-{pre_channel}.{pre_num}"
    channel = pre_channel
    label = "Preview" if pre_channel == "preview" else "Beta"
    title = f"Markode {marketing} {label} {pre_num}"
else:
    release_version = marketing
    channel = "stable"
    title = f"Markode {release_version}"

tag = f"v{release_version}"
if not TAG_RE.fullmatch(tag):
    sys.stderr.write(f"Invalid derived release tag '{tag}'.\n")
    sys.exit(1)

if expected and expected != release_version:
    sys.stderr.write(
        f"DMG release version ({release_version}) does not match requested release version ({expected}).\n"
    )
    sys.exit(1)

print(f"{release_version}\t{marketing}\t{build}\t{channel}\t{title}")
PY
)"
IFS=$'\t' read -r release_version marketing_version build_number channel title <<< "$parsed_meta"

tag="v$release_version"
dmg_manifest="${dmg}.json"
if [[ ! -f "$dmg_manifest" ]]; then
    echo "Missing release provenance manifest $dmg_manifest. Run scripts/release.sh first." >&2
    exit 1
fi

asset_label="$dmg_name (Apple silicon, notarized)"
notes="$(mktemp -t markode-release-notes)"
trap 'rm -f "$notes"' EXIT

step() { printf '\n==> %s\n' "$1"; }

dmg_size="$(stat -f %z "$dmg")"
dmg_sha256="$(shasum -a 256 "$dmg" | awk '{print $1}')"

step "Verifying DMG provenance manifest $(basename "$dmg_manifest")"
recorded_commit="$(python3 - "$dmg_manifest" "$dmg_name" "$release_version" "$build_number" "$dmg_sha256" <<'PY'
import json
import re
import sys
from pathlib import Path

manifest_path = Path(sys.argv[1])
expected_dmg_name, expected_release_version, expected_build, actual_sha256 = sys.argv[2:6]

COMMIT_RE = re.compile(r"\A[0-9a-f]{40}(?:[0-9a-f]{24})?\Z")
SHA256_RE = re.compile(r"\A[0-9a-f]{64}\Z")

try:
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
except ValueError as err:
    sys.stderr.write(f"Invalid JSON in {manifest_path}: {err}\n")
    sys.exit(1)

if not isinstance(data, dict):
    sys.stderr.write(f"Manifest {manifest_path} must be a JSON object.\n")
    sys.exit(1)

commit = data.get("commit")
if not isinstance(commit, str) or not COMMIT_RE.fullmatch(commit.lower()):
    sys.stderr.write(
        f"Manifest {manifest_path} has missing or invalid full git commit: {commit!r}\n"
    )
    sys.exit(1)
commit = commit.lower()

rec_release_version = data.get("release_version")
if rec_release_version != expected_release_version:
    sys.stderr.write(
        f"Manifest release_version ({rec_release_version!r}) does not match DMG ({expected_release_version!r}).\n"
    )
    sys.exit(1)

rec_build = data.get("build")
if isinstance(rec_build, bool) or str(rec_build) != expected_build:
    sys.stderr.write(
        f"Manifest build ({rec_build!r}) does not match DMG ({expected_build!r}).\n"
    )
    sys.exit(1)

rec_dmg = data.get("dmg")
if rec_dmg is not None and rec_dmg != expected_dmg_name:
    sys.stderr.write(
        f"Manifest dmg ({rec_dmg!r}) does not match DMG filename ({expected_dmg_name!r}).\n"
    )
    sys.exit(1)

rec_sha256 = data.get("sha256")
if not isinstance(rec_sha256, str) or not SHA256_RE.fullmatch(rec_sha256.lower()):
    sys.stderr.write(
        f"Manifest {manifest_path} has missing or invalid sha256: {rec_sha256!r}\n"
    )
    sys.exit(1)
rec_sha256 = rec_sha256.lower()

if rec_sha256 != actual_sha256.lower():
    sys.stderr.write(
        f"DMG SHA-256 ({actual_sha256.lower()}) differs from manifest {manifest_path} ({rec_sha256}); refusing to publish.\n"
    )
    sys.exit(1)

print(commit)
PY
)"

step "Fetching tags and verifying $tag locally and on origin"
if ! git -C "$root" fetch --tags origin; then
    echo "Failed to fetch tags from origin; refusing to publish." >&2
    exit 1
fi

python3 - "$root" "$tag" "$recorded_commit" <<'PY'
import subprocess
import sys

root, tag, recorded_commit = sys.argv[1:4]
ref_name = f"refs/tags/{tag}"

local_ref = subprocess.run(
    ["git", "-C", root, "show-ref", "--verify", "--quiet", ref_name],
    capture_output=True,
    text=True,
)
if local_ref.returncode != 0:
    sys.stderr.write(
        f"Tag {tag} does not exist locally ({ref_name}); create and push the tag before publishing.\n"
    )
    sys.exit(1)

local_commit_proc = subprocess.run(
    ["git", "-C", root, "rev-parse", "--verify", f"{ref_name}^{{commit}}"],
    capture_output=True,
    text=True,
)
if local_commit_proc.returncode != 0:
    sys.stderr.write(
        f"Could not resolve local tag {tag} to a commit: {local_commit_proc.stderr.strip()}\n"
    )
    sys.exit(1)
local_commit = local_commit_proc.stdout.strip().lower()

remote_proc = subprocess.run(
    ["git", "-C", root, "ls-remote", "--tags", "origin", ref_name, f"{ref_name}^{{}}"],
    capture_output=True,
    text=True,
)
if remote_proc.returncode != 0:
    sys.stderr.write(
        f"Could not inspect tag {tag} on origin: {remote_proc.stderr.strip()}\n"
    )
    sys.exit(1)

remote_refs = {}
for line in remote_proc.stdout.splitlines():
    parts = line.strip().split("\t", 1)
    if len(parts) == 2:
        remote_refs[parts[1]] = parts[0].lower()

origin_commit = remote_refs.get(f"{ref_name}^{{}}") or remote_refs.get(ref_name)
if not origin_commit:
    sys.stderr.write(
        f"Tag {tag} does not exist on origin; push {tag} to origin before publishing.\n"
    )
    sys.exit(1)

if local_commit != recorded_commit:
    sys.stderr.write(
        f"Local tag {tag} points to {local_commit}, which differs from recorded DMG commit {recorded_commit}.\n"
    )
    sys.exit(1)

if origin_commit != recorded_commit:
    sys.stderr.write(
        f"Origin tag {tag} points to {origin_commit}, which differs from recorded DMG commit {recorded_commit}.\n"
    )
    sys.exit(1)
PY

step "Validating bilingual CHANGELOG.md section [$release_version]"
python3 "$root/scripts/build_changelog.py" --check "$release_version"
python3 "$root/scripts/build_changelog.py" --section "$release_version" > "$notes"
if [[ ! -s "$notes" ]]; then
    echo "Extracted release notes for [$release_version] are empty." >&2
    exit 1
fi

python3 - "$notes" "$project" "$tag" "$dmg_name" <<'PY'
import sys
from pathlib import Path

notes_path, project, tag, filename = sys.argv[1:]
path = Path(notes_path)
body = path.read_text(encoding="utf-8")
url = f"https://github.com/{project}/releases/download/{tag}/{filename}"
header = (
    f"[Download Markode (.dmg, Apple silicon)]({url})\n\n"
    "Open the DMG and drag Markode to Applications. "
    "The Source code archives below are for developers, not app installers.\n\n"
)
path.write_text(header + body, encoding="utf-8")
PY

step "Verifying DMG Developer ID signature, notarization ticket, and Gatekeeper"
codesign --verify --strict \
    -R="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = \"$team_id\"" \
    "$dmg"
xcrun stapler validate "$dmg" > /dev/null
spctl --assess --type open --context context:primary-signature --ignore-cache --no-cache "$dmg"

gh_cmd=(
    gh release create "$tag"
    "$dmg#$asset_label"
    -R "$project"
    --verify-tag
    --title "$title"
    --notes-file "$notes"
)
if [[ -n "$target_ref" ]]; then
    gh_cmd+=(--target "$target_ref")
fi
if [[ "$channel" != "stable" ]]; then
    gh_cmd+=(--prerelease --latest=false)
fi

if [[ $dry_run -eq 1 ]]; then
    step "Dry run summary (no GitHub changes made)"
    echo "Repository:      $project"
    echo "Tag:             $tag"
    echo "Commit:          $recorded_commit"
    echo "Title:           $title"
    echo "Channel:         $channel"
    echo "Prerelease:      $([[ "$channel" != "stable" ]] && echo true || echo false)"
    echo "DMG:             $dmg ($dmg_size bytes)"
    echo "Manifest:        $dmg_manifest"
    echo "SHA-256:         $dmg_sha256"
    printf 'Command:        '
    printf ' %q' "${gh_cmd[@]}"
    printf '\n'
    exit 0
fi

step "Checking that release $tag does not already exist"
if gh release view "$tag" -R "$project" >/dev/null 2>&1; then
    echo "Release $tag already exists in $project; refusing to overwrite." >&2
    exit 1
fi

step "Publishing GitHub Release $tag ($channel)"
"${gh_cmd[@]}"

printf '\nPublished: https://github.com/%s/releases/tag/%s\n' "$project" "$tag"
echo "DMG SHA-256: $dmg_sha256"
if [[ "$channel" != "stable" ]]; then
    echo "Prerelease ($channel) is GitHub-only; do not publish updates.json or gh-pages."
else
    echo "Next step (Stable): publish updates.json to gh-pages with:"
    echo "  python3 scripts/publish_update_feed.py --feed <path/to/updates.json> --dmg \"$dmg\""
fi
