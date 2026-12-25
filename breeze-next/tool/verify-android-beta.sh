#!/bin/bash
# Checks a Breeze Beta APK and writes its checksum and update metadata.
#   tool/verify-android-beta.sh <apk> [out-dir]
# With out-dir (releases) the APK must be signed with Breeze's own key.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
apk="$1" out="${2:-}"
bt="${BUILD_TOOLS:-$ANDROID_HOME/build-tools/36.0.0}"
prop() { sed -nE "s/^$1=(.*)$/\1/p" "$root/android/version.properties"; }
name="$(prop versionName)" code="$(prop versionCode)"
fail() { echo "::error::$1" >&2; exit 1; }

badging="$("$bt/aapt2" dump badging "$apk")"
has() { grep -qF -- "$1" <<<"$badging" || fail "Expected $1"; }
has "package: name='app.melo.music.beta' versionCode='$code' versionName='$name'"
has "application-label:'Breeze Beta'"
has "targetSdkVersion:'35'"
echo "app.melo.music.beta, Breeze Beta $name ($code)"
[ -n "$out" ] || exit 0

signers="$("$bt/apksigner" verify --print-certs "$apk")" || fail 'The APK is not signed.'
[ "$(grep -c 'certificate SHA-256 digest:' <<<"$signers")" = 1 ] || fail 'Expected one signer.'
! grep -qi 'CN=Android Debug' <<<"$signers" || fail 'Signed with the Android debug key.'
live="$(grep -oE '[a-f0-9]{64}' "$root/../scripts/verify-android-release.ps1" | head -1)"
[ -n "$live" ] || fail "Could not read the live app's certificate."
grep -qi "$live" <<<"$signers" || fail "Not signed with Breeze's key."

mkdir -p "$out"
cp "$apk" "$out/breeze-android-beta.apk"
cd "$out"
sha256sum breeze-android-beta.apk > breeze-android-beta.apk.sha256
printf '{"versionName":"%s","versionCode":%s,"size":%s,"sha256":"%s"}\n' \
  "$name" "$code" "$(stat -c %s breeze-android-beta.apk)" \
  "$(cut -d' ' -f1 breeze-android-beta.apk.sha256)" > breeze-android-beta.json
cat breeze-android-beta.json
