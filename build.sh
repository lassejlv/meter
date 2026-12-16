#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
build="$PWD/.build/xcode"
xcodebuild -quiet -scheme Meter -configuration Release -sdk macosx \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$build" \
    CODE_SIGNING_ALLOWED=NO build
bin="$build/Build/Products/Release"
linked="$(xcrun vtool -show-build "$bin/Meter" | awk '$1 == "sdk" {print $2}')"
if [[ "$linked" != "$sdk" ]]; then
    echo "Expected macOS SDK $sdk, but Meter links against $linked." >&2
    exit 1
fi
echo "Meter linked with macOS SDK $linked"
stage="$(mktemp -d .build/packaging.XXXXXXXX)"
app="$stage/Meter.app"
resources="$app/Contents/Resources"
icons="$stage/Meter.iconset"
mkdir -p "$app/Contents/MacOS" "$resources" "$icons" dist
cp Packaging/Info.plist "$app/Contents/"
cp "$bin/Meter" "$app/Contents/MacOS/"
ditto "$bin/Meter_Meter.bundle" "$resources/Meter_Meter.bundle"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [ "$scale" -eq 2 ]; then suffix="@2x"; fi
        rsvg-convert -w "$((size * scale))" Packaging/Meter.svg -o "$icons/icon_${size}x${size}${suffix}.png"
    done
done
iconutil -c icns "$icons" -o "$resources/Meter.icns"
codesign -s - --force "$app"
codesign --verify --deep --strict "$app"
if [ -d dist/Meter.app ]; then mv dist/Meter.app "$stage/previous.app"; fi
mv "$app" dist/
ditto -c -k --keepParent dist/Meter.app dist/Meter.zip
