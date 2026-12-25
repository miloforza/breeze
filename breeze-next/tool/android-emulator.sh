#!/bin/bash
# Starts the project's own headless test phone (never the ones in ~/.android/avd).
if [ -n "$CONTAINER_ID" ] && command -v distrobox-host-exec >/dev/null; then
  exec distrobox-host-exec "$(realpath "$0")" "$@" </dev/null
fi
export ANDROID_AVD_HOME="$(cd "$(dirname "$0")/.." && pwd)/.dart_tool/avd"
export ANDROID_SDK_ROOT="$HOME/Android/Sdk" ANDROID_HOME="$HOME/Android/Sdk"
log="$ANDROID_AVD_HOME/emulator.log"
# A user service outlives the shell that starts it. Stop it with:
#   systemctl --user stop breeze-emulator
systemctl --user reset-failed breeze-emulator 2>/dev/null || true
exec systemd-run --user --unit=breeze-emulator --collect \
  -E ANDROID_AVD_HOME="$ANDROID_AVD_HOME" -E ANDROID_SDK_ROOT="$ANDROID_SDK_ROOT" \
  -E ANDROID_HOME="$ANDROID_HOME" -p StandardOutput="truncate:$log" -p StandardError="append:$log" \
  "$HOME/Android/Sdk/emulator/emulator" -avd breeze -port 5580 -no-window -no-audio \
  -no-boot-anim -no-snapshot -gpu "${BREEZE_GPU:-host}"
