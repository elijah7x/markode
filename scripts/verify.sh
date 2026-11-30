#!/usr/bin/env zsh
# Offline verification script: runs MarkodeCore tests, generates the Xcode project, and builds Markode.
# Never launches Markode.app, triggers screen capture, or requests TCC permissions.
set -euo pipefail

cd "${0:A:h:h}"

echo "==> 1/3 swift test (MarkodeCore)"
swift test --package-path Packages/MarkodeCore

echo "==> 2/3 xcodegen generate"
xcodegen generate --quiet

echo "==> 3/3 xcodebuild (Markode Debug)"
xcodebuild \
  -project Markode.xcodeproj \
  -scheme Markode \
  -configuration Debug \
  -derivedDataPath build.noindex \
  -quiet \
  build "$@"

echo "verify: OK"
