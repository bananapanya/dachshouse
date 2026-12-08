#!/bin/bash
# Makes the two files to put at bananapanya.com: the notarized app and the update feed.
# Sends the app to Apple for notarization. Publishes nothing.
set -euo pipefail
cd "$(dirname "$0")"
profile="${NOTARY_PROFILE:-dachsniff}" # One Apple account, so Dachsniff's notarytool login works here too.
key_account=bananapanya
sparkle_version=2.10.1
sparkle_sha=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27

plist() { /usr/libexec/PlistBuddy -c "Print :$1" Resources/Info.plist; }
fail() { echo "$1" >&2; exit 1; }
version="$(plist CFBundleShortVersionString)"
number="$(plist CFBundleVersion)"
feed="$(plist SUFeedURL)"
sparkle="$PWD/build/sparkle-$sparkle_version"
out="$PWD/build/release"
site="$out/site"
mkdir -p build

identities="$(security find-identity -v -p codesigning)"
[[ "$identities" == *"Developer ID Application: "* ]] || fail "키체인에 Developer ID Application 인증서가 없습니다."

# Sparkle ignores an update whose build number did not go up.
code="$(curl -sSL -m 30 -o build/live-appcast.xml -w '%{http_code}' "$feed")" || fail "배포된 버전을 확인하지 못했습니다: $feed"
case "$code" in
    200) live="$(sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' build/live-appcast.xml | sort -n | tail -1)"
         [ -n "$live" ] || fail "배포된 appcast.xml을 읽을 수 없습니다: $feed"
         [ "$number" -gt "$live" ] || fail "Info.plist의 CFBundleVersion($number)을 배포된 $live보다 크게 올리세요." ;;
    404) echo "첫 배포입니다." ;;
    *) fail "배포된 버전을 확인하지 못했습니다($code): $feed" ;;
esac

./test.sh

if [ ! -d "$sparkle/Sparkle.framework" ]; then
    mkdir -p "$sparkle"
    curl -fsSL -o "$sparkle.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz"
    echo "$sparkle_sha  $sparkle.tar.xz" | shasum -a 256 -c - >/dev/null || fail "Sparkle 파일의 체크섬이 다릅니다."
    tar -xJf "$sparkle.tar.xz" -C "$sparkle"
fi
[ "$("$sparkle/bin/generate_keys" --account "$key_account" -p)" = "$(plist SUPublicEDKey)" ] \
    || fail "키체인의 업데이트 서명 키가 Info.plist의 SUPublicEDKey와 다릅니다."

rm -rf "$out"
mkdir -p "$site"
OUT="$out" ARCHS="arm64 x86_64" SPARKLE="$sparkle" TIMESTAMP=--timestamp ./build.sh

echo "Apple 공증을 기다리는 중입니다. 보통 몇 분 걸립니다."
ditto -c -k --keepParent "$out/DachsHouse.app" "$out/notarize.zip"
xcrun notarytool submit "$out/notarize.zip" --keychain-profile "$profile" --wait --output-format json > "$out/notarize.json" \
    || { cat "$out/notarize.json" >&2; fail "공증 제출에 실패했습니다. 프로필 만들기: xcrun notarytool store-credentials $profile"; }
[ "$(plutil -extract status raw -o - "$out/notarize.json")" = Accepted ] \
    || fail "공증이 거절되었습니다. 이유 보기: xcrun notarytool log $(plutil -extract id raw -o - "$out/notarize.json") --keychain-profile $profile"
xcrun stapler staple -q "$out/DachsHouse.app"
spctl --assess --type execute "$out/DachsHouse.app"

# The stapled app has to be zipped again: the copy sent to Apple has no ticket.
ditto -c -k --keepParent "$out/DachsHouse.app" "$site/DachsHouse-$version.zip"
"$sparkle/bin/generate_appcast" --account "$key_account" --download-url-prefix "${feed%/*}/" --link "${feed%/*}/" "$site"
grep -q "sparkle:edSignature" "$site/appcast.xml" || fail "업데이트 파일에 서명되지 않았습니다."
echo "완료: $site"
ls -lh "$site"
