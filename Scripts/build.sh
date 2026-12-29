#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin="$(swift build -c release --show-bin-path)"
app=dist/TwinHarbor.app
mkdir -p "$app/Contents/"{MacOS,Resources} .build/AppIcon.iconset
cp "$bin/TwinHarbor" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
swift Scripts/Icon.swift .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent --norsrc "$app" "dist/TwinHarbor-$(uname -m).zip"
echo "Ready: $app"
