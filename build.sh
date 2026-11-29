#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}"
app="$PWD/build/DockGlow.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconset="$PWD/build/DockGlow.iconset"
swift Assets/DrawAppIcon.swift "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/DockGlow.icns"
cp Info.plist "$app/Contents/Info.plist"
arch="$(uname -m)"
swiftc -O -target "${arch}-apple-macos13.0" Sources/*.swift -o "$app/Contents/MacOS/DockGlow"
codesign --force --sign - "$app"
echo "$app"
