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

app=Markode
dest="/Applications/$app.app"
derived=build.noindex/release
product="$derived/Build/Products/Release/$app.app"

if pgrep -f "/$app.app/Contents/MacOS/$app\$" >/dev/null; then
  echo "Markode is running. Quit it before packaging." >&2
  exit 1
fi

resolved_override="${cli_release_version:-${MARKODE_RELEASE_VERSION:-}}"
version_meta="$(python3 - project.yml "$resolved_override" <<'PY'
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
  -project Markode.xcodeproj \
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

echo "==> verify signature"
codesign --verify --strict --deep "$product"
details=$(codesign -dv --verbose=2 "$product" 2>&1)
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
