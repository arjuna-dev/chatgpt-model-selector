#!/bin/sh
set -eu
cd "$(dirname "$0")"
app="build/ModelSlider.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
swiftc -target "$(uname -m)-apple-macos14" -parse-as-library Sources/main.swift -o "$app/Contents/MacOS/ModelSlider"
identity="${MODEL_SLIDER_SIGNING_IDENTITY:-ModelSlider Local Code Signing}"
if ! security find-identity -v -p codesigning | grep -Fq "\"$identity\""; then
    echo "Signing identity '$identity' not found. Set MODEL_SLIDER_SIGNING_IDENTITY to a valid code signing identity." >&2
    exit 1
fi
codesign --force --sign "$identity" "$app"
codesign --verify --strict "$app"
