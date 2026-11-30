#!/bin/sh
# Build Blablabla.app in build/ from the SwiftPM release binary.
set -eu
cd "$(dirname "$0")"
swift build -c release
app=build/Blablabla.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Blablabla "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
cp Support/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "$app"
