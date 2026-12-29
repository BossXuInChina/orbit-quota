#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/Orbit Quota.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/Orbit.iconset
mkdir -p "$app/Contents/Resources/Safari"
install -m 644 Resources/{cli_versions,collect_usage}.py "$app/Contents/Resources/"
install -m 644 Resources/Orbit.svg "$app/Contents/Resources/Orbit.svg"
install -m 755 Resources/Safari/open "$app/Contents/Resources/Safari/open"
swiftc -enable-bare-slash-regex Sources/Core.swift Sources/Mark.swift Tests/Icon.swift -o build/icon
build/icon
iconutil -c icns build/Orbit.iconset -o "$app/Contents/Resources/Orbit.icns"
cp Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
swiftc -O -file-prefix-map "$PWD"=. -target arm64-apple-macosx14.0 -swift-version 5 -enable-bare-slash-regex Sources/*.swift -o "$app/Contents/MacOS/OrbitQuota"
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
