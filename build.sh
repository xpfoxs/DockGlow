#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}"
app="$PWD/build/MacDock.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconset="$PWD/build/MacDock.iconset"
swift Assets/DrawAppIcon.swift "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/MacDock.icns"
cp Info.plist "$app/Contents/Info.plist"
arch="$(uname -m)"
swiftc -O -target "${arch}-apple-macos13.0" Sources/*.swift -o "$app/Contents/MacOS/MacDock"
codesign --force --sign - "$app"
echo "$app"
