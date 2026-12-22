#!/bin/bash
# release.sh sets OUT, ARCHS, SPARKLE and TIMESTAMP. A plain build needs none of them.
set -euo pipefail
cd "$(dirname "$0")"
out="${OUT:-build}"
bundle="$out/DachsHouse.app"
app="$bundle/Contents"
rm -rf "$bundle"
mkdir -p build "$app/MacOS" "$app/Resources"

flags=()
[ -z "${SPARKLE:-}" ] || flags=(-F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
binaries=()
for arch in ${ARCHS:-$(uname -m)}; do
    clang -O2 -arch "$arch" -mmacosx-version-min=14.0 -c Sources/Measure.c -o "build/Measure-$arch.o"
    clang -O2 -fobjc-arc -arch "$arch" -mmacosx-version-min=14.0 -c Sources/ChargeLimit.m -o "build/ChargeLimit-$arch.o"
    swiftc -O -j "$(sysctl -n hw.ncpu)" -swift-version 5 -target "$arch-apple-macos14.0" -import-objc-header Sources/Bridge.h ${flags[@]+"${flags[@]}"} \
        Sources/*.swift "build/Measure-$arch.o" "build/ChargeLimit-$arch.o" -o "$out/DachsHouse-$arch"
    binaries+=("$out/DachsHouse-$arch")
done
lipo -create "${binaries[@]}" -output "$app/MacOS/DachsHouse"
rm "${binaries[@]}"
cp Resources/Info.plist "$app/Info.plist"
cp Resources/DachsHouse.icns Resources/House.png Resources/Dachs-*.png Resources/Skin-*.jpg "$app/Resources/"

# A Developer ID keeps privacy permissions across rebuilds. Without one, sign ad hoc.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sed -n 1p)}"
sign() { codesign --force --options runtime "${TIMESTAMP:---timestamp=none}" --sign "${identity:--}" "$@"; }

if [ -n "${SPARKLE:-}" ]; then
    framework="$app/Frameworks/Sparkle.framework"
    mkdir -p "$app/Frameworks"
    ditto "$SPARKLE/Sparkle.framework" "$framework"
    cp "$SPARKLE/LICENSE" "$app/Resources/Sparkle-LICENSE.txt"
    # The XPC services only serve sandboxed apps, and headers only serve the compiler.
    for part in XPCServices Headers PrivateHeaders Modules; do rm -rf "$framework/$part" "$framework/Versions/B/$part"; done
    sign "$framework/Versions/B/Autoupdate"
    sign "$framework/Versions/B/Updater.app"
    sign "$framework"
fi
sign --entitlements Resources/DachsHouse.entitlements "$bundle"
codesign --verify --deep --strict "$bundle"
