#!/bin/bash
# Checks an Android APK and writes the checksum and update file its release needs.
#   tool/verify-android.sh beta|stable <apk> [out-dir]
# With out-dir (releases) the APK must be signed with Breeze's own key.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
channel="$1" apk="$2" out="${3:-}"
bt="${BUILD_TOOLS:-$ANDROID_HOME/build-tools/36.0.0}"
prop() { sed -nE "s/^$1=(.*)$/\1/p" "$root/android/version.properties"; }
fail() { echo "::error::$1" >&2; exit 1; }
case "$channel" in
  beta) id=app.melo.music.beta label='Breeze Beta' name="$(prop versionName)" code="$(prop versionCode)"
    file=breeze-android-beta ;;
  # The name Breeze 0.6 looks for when it checks for updates.
  stable) id=app.melo.music.next label=Breeze name="$(prop stableVersionName)" code="$(prop stableVersionCode)"
    file=Breeze-Android ;;
  *) fail "Unknown channel $channel" ;;
esac

badging="$("$bt/aapt2" dump badging "$apk")"
has() { grep -qF -- "$1" <<<"$badging" || fail "Expected $1"; }
has "package: name='$id' versionCode='$code' versionName='$name'"
has "application-label:'$label'"
has "targetSdkVersion:'35'"
has 'leanback-launchable-activity:'
# A device takes the libraries for its own processor, so each kind must hold all of Breeze.
libs="$(unzip -Z1 "$apk" 'lib/*')"
for abi in $(cut -d/ -f2 <<<"$libs" | sort -u); do
  for lib in libflutter.so libapp.so; do
    grep -qxF "lib/$abi/$lib" <<<"$libs" || fail "lib/$abi has no $lib: Breeze would crash there."
  done
done
if [ "$channel" = stable ]; then
  # What an installed 0.6 relies on: the same activity and widgets, and a size its updater accepts.
  has "launchable-activity: name='app.melo.music.MainActivity'"
  manifest="$("$bt/aapt2" dump xmltree --file AndroidManifest.xml "$apk")"
  for class in BreezeWidgetProvider BreezeWidgetLargeProvider; do
    grep -qF "\"app.melo.music.$class\"" <<<"$manifest" || fail "Widgets on home screens need app.melo.music.$class"
  done
  [ "$(stat -c %s "$apk")" -le 100000000 ] || fail 'Breeze 0.6 refuses updates over 100 MB.'
fi
echo "$id, $label $name ($code)"
[ -n "$out" ] || exit 0

signers="$("$bt/apksigner" verify --print-certs "$apk")" || fail 'The APK is not signed.'
[ "$(grep -c 'certificate SHA-256 digest:' <<<"$signers")" = 1 ] || fail 'Expected one signer.'
! grep -qi 'CN=Android Debug' <<<"$signers" || fail 'Signed with the Android debug key.'
grep -qi ca26aa07ee9eae9699cf3f7973d31aa7ee6a2f64955aadb0b597f168fecc6d76 <<<"$signers" ||
  fail "Not signed with Breeze's key."

mkdir -p "$out"
cp "$apk" "$out/$file.apk"
cd "$out"
sha256sum "$file.apk" > "$file.apk.sha256"
size="$(stat -c %s "$file.apk")" hash="$(cut -d' ' -f1 "$file.apk.sha256")"
if [ "$channel" = beta ]; then
  printf '{"versionName":"%s","versionCode":%s,"size":%s,"sha256":"%s"}\n' "$name" "$code" "$size" "$hash" > "$file.json"
  cat "$file.json"
else
  # Breeze 0.6 reads this form, so it must stay.
  printf '{"schema":1,"tag":"v%s","sourceCommit":"%s","packageName":"%s","versionName":"%s","versionCode":%s,"asset":{"name":"%s","size":%s,"sha256":"%s"}}\n' \
    "$name" "${GITHUB_SHA:-}" "$id" "$name" "$code" "$file.apk" "$size" "$hash" > breeze-android.json
  cat breeze-android.json
fi
