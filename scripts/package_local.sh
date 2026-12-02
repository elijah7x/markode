#!/usr/bin/env zsh
# Local package: builds Markode (Release) with the Developer ID identity, verifies the
# signature, and installs it to /Applications. Never launches or quits Markode, never
# notarizes, and never builds ad hoc (the Screen Recording grant follows the signature).
set -euo pipefail

cd "${0:A:h:h}"

app=Markode
dest="/Applications/$app.app"
derived=build.noindex/release
product="$derived/Build/Products/Release/$app.app"

if pgrep -f "/$app.app/Contents/MacOS/$app\$" >/dev/null; then
  echo "Markode is running. Quit it before packaging." >&2
  exit 1
fi

echo "==> xcodegen generate"
xcodegen generate --quiet

echo "==> xcodebuild (Markode Release)"
xcodebuild \
  -project Markode.xcodeproj \
  -scheme Markode \
  -configuration Release \
  -derivedDataPath "$derived" \
  -quiet \
  build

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

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$dest/Contents/Info.plist")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$dest/Contents/Info.plist")
echo "Installed $dest ($version, build $build); not launched."
