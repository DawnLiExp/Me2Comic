#!/bin/bash
# Archive the same app, CLI and worker targets that Xcode builds for development.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/prepare-engine.sh

out="$PWD/output/worker"
mkdir -p "$out"
stage="$(mktemp -d "$out/.archive.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

xcodebuild archive -project Me2Comic.xcodeproj -scheme Me2Comic -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$PWD/output/WorkerDerivedData" \
    -archivePath "$stage/Me2Comic.xcarchive" CODE_SIGNING_ALLOWED=NO \
    ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO

app="$stage/Me2Comic.xcarchive/Products/Applications/Me2Comic.app"
worker="$app/Contents/MacOS/Me2ComicWorker"
cli="$app/Contents/MacOS/me2comic-cli"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
zip="Me2Comic-$version-universal.zip"

[[ -s "$app/Contents/Resources/ThirdPartyNotices.txt" ]]
[[ -z "$(find "$app" -name gm -print)" ]]
for binary in "$worker" "$cli" "$app/Contents/MacOS/Me2Comic"; do
    [[ -x "$binary" ]]
    lipo "$binary" -verify_arch arm64 x86_64
    otool -arch all -L "$binary" | awk '/^\t/ && $1 !~ /^\/(usr\/lib|System\/Library)\// {
        print "Unexpected dynamic dependency", $1; exit 1
    }'
    vtool -show-build "$binary" | awk '$1 == "minos" && $2 == "14.0" {count++} END {exit count != 2}'
done

codesign --force --sign - --options runtime "$worker"
codesign --force --sign - --options runtime "$cli"
codesign --force --sign - --options runtime "$app"
codesign --verify --deep --strict "$app"
env -i PATH=/usr/bin:/bin "$worker" </dev/null | grep -F 'GraphicsMagick'
env -i PATH=/usr/bin:/bin "$cli" --version | plutil -extract version raw - | grep -Fx "$version"
ditto -c -k --keepParent "$app" "$stage/$zip"

# Replace the complete generated bundle so old executables cannot survive an update.
if [[ -d "$out/Me2Comic.app" ]]; then mv "$out/Me2Comic.app" "$stage/previous.app"; fi
mv "$app" "$out/Me2Comic.app"
mv "$stage/$zip" "$out/$zip"
echo "$out/Me2Comic.app"
echo "$out/$zip"
