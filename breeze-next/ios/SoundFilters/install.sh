#!/bin/sh
# Build phase of Runner. media_kit's libmpv for iOS comes with a libavfilter
# that has almost no sound filters, and with the equalizer on it plays nothing.
# This puts Breeze's build of the same library in its place; see build.sh.
set -eu
[ "$PLATFORM_NAME" = iphonesimulator ] && slice=ios-arm64_x86_64-simulator || slice=ios-arm64
app="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Avfilter.framework"
[ -d "$app" ] || { echo "error: Avfilter.framework is not in the app"; exit 1; }
cp -f "$SRCROOT/SoundFilters/Avfilter.xcframework/$slice/Avfilter.framework/Avfilter" "$app/Avfilter"
if [ "${CODE_SIGNING_ALLOWED:-NO}" != NO ]; then
  codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --preserve-metadata=identifier,entitlements "$app"
fi
