#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/DachsHouse.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
arch="$(uname -m)"
clang -O2 -arch "$arch" -mmacosx-version-min=14.0 -c Sources/Measure.c -o build/Measure.o
swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" -import-objc-header Sources/Measure.h Sources/*.swift build/Measure.o -o "$app/MacOS/DachsHouse"
cp Resources/Info.plist "$app/Info.plist"
cp Resources/DachsHouse.icns Resources/House.png Resources/Dachs-*.png "$app/Resources/"
codesign --force --sign - --identifier local.dachshouse.DachsHouse "build/DachsHouse.app"
