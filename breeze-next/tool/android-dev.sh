#!/bin/bash
# Runs a command in breeze-next with the Android + Flutter toolchain, on the host.
#   tool/android-dev.sh flutter test --no-pub -j 6
#   tool/android-dev.sh apk debug        (or: apk release)
#   BREEZE_FLAVOR=stable tool/android-dev.sh apk release   (Breeze itself, not the beta)
#   tool/android-dev.sh kotlin-test
# It borrows the JDK and Android SDK packages in ~/Projects/Chill/.build (read-only,
# through links) and never lets Gradle install SDK packages.
set -e
root="$(cd "$(dirname "$0")/.." && pwd)"
if [ -n "$CONTAINER_ID" ] && command -v distrobox-host-exec >/dev/null; then
  exec distrobox-host-exec "$root/tool/android-dev.sh" "$@" </dev/null
fi
from="${BREEZE_TOOLCHAIN:-$HOME/Projects/Chill/.build}"
sdk="$root/.dart_tool/android-sdk"
[ -d "$from/sdk" ] || { echo "No Android SDK at $from/sdk. Set BREEZE_TOOLCHAIN." >&2; exit 1; }
if [ ! -e "$sdk/platform-tools" ]; then
  mkdir -p "$sdk"/{platforms,build-tools,ndk,cmake}
  for item in platforms/android-34 platforms/android-35 platforms/android-36 \
      build-tools/36.0.0 ndk/28.2.13676358 cmake/3.22.1 platform-tools; do
    ln -sfn "$from/sdk/$item" "$sdk/$item"
  done
  cp -r "$from/sdk/licenses" "$sdk/"
fi
export JAVA_HOME="$from/java" ANDROID_HOME="$sdk" ANDROID_SDK_ROOT="$sdk"
export PATH="$sdk/platform-tools:$HOME/development/flutter/bin:$JAVA_HOME/bin:/usr/local/bin:/usr/bin:/bin"
cd "$root"
case "$1" in
  apk) exec flutter build apk --flavor "${BREEZE_FLAVOR:-beta}" --target-platform "${3:-android-arm64}" \
         --android-project-arg android.builder.sdkDownload=false "--${2:-debug}" ;;
  kotlin-test) cd android && exec ./gradlew :app:testBetaDebugUnitTest :app:testStableDebugUnitTest --console=plain \
         -Pandroid.builder.sdkDownload=false -Ptarget-platform=android-arm64 ;;
  *) exec "$@" ;;
esac
