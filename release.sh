#!/bin/bash
# Makes the files of a GitHub release: the notarized app as a zip for updates and as a DMG for the download page, and the update feed.
# bananapanya.com/apps/dachshouse/appcast.xml redirects to the feed of the latest release.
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
files="$out/files"
downloads="https://github.com/bananapanya/dachshouse/releases/download/v$version/"
mkdir -p build

[ -z "$(git status --porcelain -- Sources Resources Installer build.sh)" ] || fail "커밋하지 않은 변경이 있습니다. 배포본이 태그의 소스와 달라집니다."
identities="$(security find-identity -v -p codesigning)"
[[ "$identities" == *"Developer ID Application: "* ]] || fail "키체인에 Developer ID Application 인증서가 없습니다."
identity="$(sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' <<< "$identities" | sed -n 1p)"
notarize() {
    local result="$out/notarize-${1##*.}.json"
    xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --output-format json > "$result" \
        || { cat "$result" >&2; fail "공증 제출에 실패했습니다. 프로필 만들기: xcrun notarytool store-credentials $profile"; }
    [ "$(plutil -extract status raw -o - "$result")" = Accepted ] \
        || fail "공증이 거절되었습니다. 이유 보기: xcrun notarytool log $(plutil -extract id raw -o - "$result") --keychain-profile $profile"
}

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
mkdir -p "$files"
OUT="$out" ARCHS="arm64 x86_64" SPARKLE="$sparkle" TIMESTAMP=--timestamp ./build.sh

echo "Apple 공증을 기다리는 중입니다. 보통 몇 분 걸립니다."
ditto -c -k --keepParent "$out/DachsHouse.app" "$out/notarize.zip"
notarize "$out/notarize.zip"
xcrun stapler staple -q "$out/DachsHouse.app"
spctl --assess --type execute "$out/DachsHouse.app"

# The stapled app has to be zipped again: the copy sent to Apple has no ticket.
ditto -c -k --keepParent "$out/DachsHouse.app" "$files/DachsHouse-$version.zip"
"$sparkle/bin/generate_appcast" --account "$key_account" --download-url-prefix "$downloads" --link "${feed%/*}/" "$files"
grep -q "sparkle:edSignature" "$files/appcast.xml" || fail "업데이트 파일에 서명되지 않았습니다."

# Made after the feed, so Sparkle offers only the zip. Its window layout is Installer/settings.py.
dmgbuild="$PWD/build/dmgbuild"
if ! cmp -s Installer/requirements.txt "$dmgbuild/requirements.txt"; then
    rm -rf "$dmgbuild"
    python3 -m venv "$dmgbuild"
    "$dmgbuild/bin/pip" install --quiet --disable-pip-version-check -r Installer/requirements.txt
    cp Installer/requirements.txt "$dmgbuild/requirements.txt"
fi
dmg="$files/DachsHouse-$version.dmg"
"$dmgbuild/bin/dmgbuild" -s Installer/settings.py -D "app=$out/DachsHouse.app" -D "settings=$PWD/Installer/settings.py" DachsHouse "$dmg" >/dev/null
codesign --sign "$identity" --timestamp "$dmg"
echo "설치 디스크 이미지를 공증하는 중입니다."
notarize "$dmg"
xcrun stapler staple -q "$dmg"
spctl --assess --type open --context context:primary-signature "$dmg"
echo "완료: $files"
ls -lh "$files"
# Without a target GitHub tags the default branch. With one it refuses a commit that was never pushed.
echo "공개하려면: gh release create v$version \"$files\"/* --target $(git rev-parse HEAD) --title \"DachsHouse $version\" && gh workflow run releases.yml --repo bananapanya/bananapanya.com"
