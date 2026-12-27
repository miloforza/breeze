#!/usr/bin/env bash
# Checks an IPA before anyone gets it: the right app and version, all four
# icons, and nothing that says who built it.
#   tool/verify-ios.sh Breeze-0.7.0.ipa 0.7.0 700 [app id]
set -euo pipefail

ipa=$1 version=$2 number=$3 id=${4:-app.melo.music.ios}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "error: $*" >&2; exit 1; }

unzip -q "$ipa" -d "$work"
[[ "$(ls "$work")" == Payload && "$(ls "$work/Payload")" == Runner.app ]] ||
  fail 'the IPA must hold Payload/Runner.app and nothing else'
app="$work/Payload/Runner.app"

info() { plutil -extract "$1" raw "$app/Info.plist"; }
[[ "$(info CFBundleIdentifier)" == "$id" ]] || fail 'wrong app id'
[[ "$(info CFBundleShortVersionString)" == "$version" ]] || fail 'wrong version'
[[ "$(info CFBundleVersion)" == "$number" ]] || fail 'wrong build number'

# A signing file names the Apple account and the phones it belongs to.
[[ -z "$(find "$app" -name '*.mobileprovision' -o -name '*.xcent')" ]] ||
  fail 'there is a signing file inside'
while IFS= read -r -d '' item; do
  signature=$(codesign -dvv "$item" 2>&1 || true)
  ! grep -qE '^Authority=Apple Development|^TeamIdentifier=[A-Z0-9]{10}$' <<<"$signature" ||
    fail "$(basename "$item") is signed by someone"
done < <(find "$app" \( -name '*.app' -o -name '*.framework' -o -name '*.dylib' \) -print0)

icons=$(xcrun assetutil --info "$app/Assets.car" |
  sed -nE 's/.*"Name" : "(AppIcon[A-Za-z]*)".*/\1/p' | sort -u | xargs)
[[ "$icons" == 'AppIcon AppIconClassic AppIconFrosted AppIconNight' ]] ||
  fail "icons: $icons"

code="$app/Frameworks/App.framework/App"
grep -aq 'https://breezecloud\.pages\.dev' "$code" || fail 'no server address'
! grep -aq '\.workers\.dev' "$code" || fail 'an old server address is inside'
[[ -s "$app/Frameworks/App.framework/flutter_assets/assets/quran/quran-uthmani.txt" ]] ||
  fail 'the Quran text is missing'

echo "$(basename "$ipa"): Breeze $version ($number), unsigned, all checks passed"
