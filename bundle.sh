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
# A stable identity keeps macOS permissions (Accessibility, microphone)
# across builds; an ad-hoc signature changes every build and loses them.
identity="${BLABLABLA_SIGN_IDENTITY:-Blablabla Dev}"
if security find-identity -p codesigning | grep -q "\"$identity\""; then
  codesign --force --sign "$identity" "$app"
else
  echo "No \"$identity\" signing identity: ad-hoc signature, permissions reset on each build" >&2
  codesign --force --sign - "$app"
fi
echo "$app"
