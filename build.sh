#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app=".build/Aerial Queue.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/aerial-queue.iconset
swift Tools/Icon.swift .build/aerial-queue.iconset
iconutil -c icns .build/aerial-queue.iconset -o "$app/Contents/Resources/aerial-queue.icns"
cp Info.plist "$app/Contents/Info.plist"
cp .build/release/aerial-queue "$app/Contents/MacOS/aerial-queue"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
