#!/usr/bin/env zsh
# Local package: builds Markode (Release) with the Developer ID identity, verifies the
# signature and embedded release version metadata, and installs it to /Applications.
# Never launches or quits Markode, never notarizes, and never builds ad hoc (the Screen
# Recording grant follows the code signature).
#
# Usage:
#   zsh scripts/package_local.sh [--release-version <ver>]
#   MARKODE_RELEASE_VERSION=0.1.0-preview.1 zsh scripts/package_local.sh
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage: zsh scripts/package_local.sh [--release-version <ver>]

Options:
  --release-version <ver>  Override MARKODE_RELEASE_VERSION (X.Y.Z, X.Y.Z-preview.N, or X.Y.Z-beta.N).
  -h, --help               Show this help message.

Environment:
  MARKODE_RELEASE_VERSION  Release version override when --release-version is not passed.
                           Defaults to project.yml's MARKODE_RELEASE_VERSION / MARKETING_VERSION.
EOF
  exit "${1:-2}"
}

cli_release_version=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --release-version)
      [[ $# -ge 2 ]] || usage 2
      cli_release_version="$2"
      shift 2
      ;;
    --release-version=*)
      cli_release_version="${1#--release-version=}"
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

cd "${0:A:h:h}"

app="Markode"
dest="/Applications/$app.app"
derived="build.noindex/release"
product="$derived/Build/Products/Release/$app.app"

if pgrep -f "/$app.app/Contents/MacOS/$app\$" >/dev/null; then
  echo "Markode is running. Quit it before packaging." >&2
  exit 1
fi

resolved_override="${cli_release_version:-${MARKODE_RELEASE_VERSION:-}}"
version_meta="$(python3 - "project.yml" "$resolved_override" <<'PY'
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

marketing = read_setting("MARKETING_VERSION")
project_release = read_setting("MARKODE_RELEASE_VERSION")
build = read_setting("CURRENT_PROJECT_VERSION")

if not re.fullmatch(r"\A[0-9]+\.[0-9]+\.[0-9]+\Z", marketing):
    sys.stderr.write(f"MARKETING_VERSION in project.yml must be X.Y.Z: {marketing!r}\n")
    sys.exit(1)

if not re.fullmatch(r"\A[1-9][0-9]*\Z", build):
    sys.stderr.write(f"CURRENT_PROJECT_VERSION in project.yml must be a positive integer: {build!r}\n")
    sys.exit(1)

if override:
    release_version = override
elif project_release and project_release != "$(MARKETING_VERSION)":
    release_version = project_release
else:
    release_version = marketing

if release_version == marketing:
    channel = "stable"
else:
    prerelease = re.fullmatch(
        r"\A" + re.escape(marketing) + r"-(preview|beta)\.([1-9][0-9]*)\Z",
        release_version,
    )
    if not prerelease:
        sys.stderr.write(
            f"MARKODE_RELEASE_VERSION ({release_version}) must be '{marketing}', "
            f"'{marketing}-preview.<N>', or '{marketing}-beta.<N>' (N >= 1, no leading zero)\n"
        )
        sys.exit(1)
    channel = prerelease.group(1)

print(f"{marketing}\t{release_version}\t{build}\t{channel}")
PY
)"
IFS=$'\t' read -r marketing_version release_version build_number channel <<< "$version_meta"

echo "==> xcodegen generate"
xcodegen generate --quiet

echo "==> xcodebuild (Markode Release: $release_version, build $build_number, channel $channel)"
xcodebuild \
  -project "Markode.xcodeproj" \
  -scheme Markode \
  -configuration Release \
  -derivedDataPath "$derived" \
  MARKODE_RELEASE_VERSION="$release_version" \
  -quiet \
  build

echo "==> verify Info.plist version metadata"
product_plist="$product/Contents/Info.plist"
product_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$product_plist")"
product_release_version="$(/usr/libexec/PlistBuddy -c 'Print :MarkodeReleaseVersion' "$product_plist")"
product_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$product_plist")"

if [[ "$product_version" != "$marketing_version" ]]; then
  echo "$product_plist CFBundleShortVersionString ($product_version) differs from expected ($marketing_version)." >&2
  exit 1
fi
if [[ "$product_release_version" != "$release_version" ]]; then
  echo "$product_plist MarkodeReleaseVersion ($product_release_version) differs from expected ($release_version)." >&2
  exit 1
fi
if [[ "$product_build" != "$build_number" ]]; then
  echo "$product_plist CFBundleVersion ($product_build) differs from expected ($build_number)." >&2
  exit 1
fi

echo "==> verify Xcode build signature and capture signing metadata"
codesign --verify --strict --deep "$product"
details="$(codesign -dv --verbose=2 "$product" 2>&1)"
print -r -- "$details" | grep -q '^Authority=Developer ID Application:' || {
  echo "Not signed with a Developer ID Application identity." >&2
  exit 1
}
print -r -- "$details" | grep -q 'flags=.*runtime' || {
  echo "Hardened runtime is not enabled." >&2
  exit 1
}

sign_tmp="$(mktemp -d -t markode-package-sign)"
trap 'rm -rf "$sign_tmp"' EXIT

codesign -d --extract-certificates="$sign_tmp/cert" "$product" 2>/dev/null
if [[ ! -s "$sign_tmp/cert0" ]]; then
  echo "Could not extract signing certificate from $product." >&2
  exit 1
fi
identity="$(shasum -a 1 "$sign_tmp/cert0" | awk '{print toupper($1)}')"

extract_codesign_flags() {
  local target_path="$1"
  local target_details
  target_details="$(codesign -dv --verbose=2 "$target_path" 2>&1 || true)"
  python3 - "$target_details" <<'PY'
import re
import sys

details = sys.argv[1]
valid_options = {
    "host",
    "hard",
    "kill",
    "expires",
    "library",
    "runtime",
    "restrict",
    "enforcement",
}
options = []
match = re.search(r"flags=0x[0-9a-fA-F]+\(([^)]*)\)", details)
if match:
    for item in match.group(1).split(","):
        opt = item.strip()
        if opt in valid_options and opt not in options:
            options.append(opt)
if "runtime" not in options:
    options.append("runtime")

has_timestamp = any(
    line.startswith("Timestamp=") for line in details.splitlines()
)
print(",".join(options) + "\t" + ("timestamp" if has_timestamp else "none"))
PY
}

main_executable="$product/Contents/MacOS/$app"
if [[ ! -f "$main_executable" ]]; then
  echo "Missing main executable: $main_executable" >&2
  exit 1
fi

macho_files=()
nested_machos=()
main_macho_found=0
while IFS= read -r -d '' candidate; do
  file_desc="$(file -b -- "$candidate")"
  if [[ "$file_desc" == *Mach-O* ]]; then
    macho_files+=("$candidate")
    if [[ "$candidate" == "$main_executable" ]]; then
      main_macho_found=1
    else
      nested_machos+=("$candidate")
    fi
  fi
done < <(find "$product" -type f -print0)

if (( main_macho_found != 1 )); then
  echo "Main executable $main_executable was not identified as a Mach-O binary." >&2
  exit 1
fi

app_entitlements="$sign_tmp/app-entitlements.plist"
codesign -d --entitlements "$app_entitlements" --xml "$product" 2>/dev/null || true
IFS=$'\t' read -r app_sign_options app_timestamp_mode <<< "$(extract_codesign_flags "$product")"

nested_options=()
nested_timestamps=()
nested_entitlements=()
nested_index=0
for nested_macho in "${nested_machos[@]}"; do
  nested_index=$((nested_index + 1))
  nested_ent="$sign_tmp/nested-$nested_index-entitlements.plist"
  codesign -d --entitlements "$nested_ent" --xml "$nested_macho" 2>/dev/null || true
  IFS=$'\t' read -r n_opts n_ts <<< "$(extract_codesign_flags "$nested_macho")"
  nested_options+=("$n_opts")
  nested_timestamps+=("$n_ts")
  nested_entitlements+=("$nested_ent")
done

echo "==> strip debugging symbols and check for /Users/ leaks"
scan_tmp="$sign_tmp/macho-scan.txt"
for macho in "${macho_files[@]}"; do
  strip -S "$macho"
  nm -ap "$macho" > "$scan_tmp"
  if grep -Fq "/Users/" "$scan_tmp"; then
    echo "Refusing package: 'nm -ap' still contains '/Users/' in $macho after strip -S:" >&2
    grep -F "/Users/" "$scan_tmp" | head -n 20 >&2 || true
    exit 1
  fi
  strings "$macho" > "$scan_tmp"
  if grep -Fq "/Users/" "$scan_tmp"; then
    echo "Refusing package: 'strings' still contains '/Users/' in $macho after strip -S:" >&2
    grep -F "/Users/" "$scan_tmp" | head -n 20 >&2 || true
    exit 1
  fi
done

echo "==> re-sign stripped bundle"
for (( i = 1; i <= ${#nested_machos[@]}; i++ )); do
  nested_macho="${nested_machos[i]}"
  n_opts="${nested_options[i]}"
  n_ts="${nested_timestamps[i]}"
  n_ent="${nested_entitlements[i]}"
  sign_args=(--force --options "$n_opts" --sign "$identity")
  if [[ "$n_ts" == "timestamp" ]]; then
    sign_args+=(--timestamp)
  else
    sign_args+=(--timestamp=none)
  fi
  if [[ -s "$n_ent" ]]; then
    sign_args+=(--entitlements "$n_ent")
  fi
  codesign "${sign_args[@]}" "$nested_macho"
done

app_sign_args=(--force --options "$app_sign_options" --sign "$identity")
if [[ "$app_timestamp_mode" == "timestamp" ]]; then
  app_sign_args+=(--timestamp)
else
  app_sign_args+=(--timestamp=none)
fi
if [[ -s "$app_entitlements" ]]; then
  app_sign_args+=(--entitlements "$app_entitlements")
fi
codesign "${app_sign_args[@]}" "$product"

echo "==> verify signature"
codesign --verify --strict --deep "$product"
details="$(codesign -dv --verbose=2 "$product" 2>&1)"
print -r -- "$details" | grep -q '^Authority=Developer ID Application:' || {
  echo "Not signed with a Developer ID Application identity." >&2
  exit 1
}
print -r -- "$details" | grep -q 'flags=.*runtime' || {
  echo "Hardened runtime is not enabled." >&2
  exit 1
}

echo "==> install $dest"
rm -rf "$dest.installing"
ditto "$product" "$dest.installing"
rm -rf "$dest"
mv "$dest.installing" "$dest"
touch "$dest"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest" || true
codesign --verify --strict --deep "$dest"

installed_plist="$dest/Contents/Info.plist"
installed_release_version="$(/usr/libexec/PlistBuddy -c 'Print :MarkodeReleaseVersion' "$installed_plist")"
installed_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$installed_plist")"
if [[ "$installed_release_version" != "$release_version" ]]; then
  echo "$installed_plist MarkodeReleaseVersion ($installed_release_version) differs from expected ($release_version)." >&2
  exit 1
fi

echo "Installed $dest ($installed_release_version, build $installed_build, channel $channel); not launched."
