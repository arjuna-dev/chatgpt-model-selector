#!/bin/sh
set -eu
cd "$(dirname "$0")"
app="build/ModelSlider.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
swiftc -target "$(uname -m)-apple-macos14" -parse-as-library Sources/main.swift -o "$app/Contents/MacOS/ModelSlider"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
