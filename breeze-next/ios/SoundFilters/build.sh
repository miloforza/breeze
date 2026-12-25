#!/bin/bash
# Makes Avfilter.xcframework: libavfilter of FFmpeg 6.0 (LGPL v3 or later, the
# version inside media_kit_libs_ios_video 1.1.4) with the filters Breeze's
# equalizer, Deep Bass and Spatial Sound use. Everything else of libmpv stays
# media_kit's own. Needs Xcode; takes a few minutes.
#   ios/SoundFilters/build.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

curl -fsSL -o ffmpeg.tar.xz https://ffmpeg.org/releases/ffmpeg-6.0.tar.xz
echo "57be87c22d9b49c112b6d24bc67d42508660e6b718b3db89c44e47e289137082  ffmpeg.tar.xz" | shasum -a 256 -c -
tar -xJf ffmpeg.tar.xz

filters=(overlay scale format null equalizer aresample aformat anull amix volume
  firequalizer lowshelf highshelf alimiter stereowiden stereotools aecho
  acrossover crossfeed dynaudnorm loudnorm)
# libmpv takes these two from libavfilter, which only passes them on.
printf '_av_frame_clone\n_av_get_pix_fmt\n' > passed-on.txt

build() { # name arch sdk target
  mkdir "$1"
  (
    cd "$1"
    ../ffmpeg-6.0/configure --enable-cross-compile --target-os=darwin --arch="$2" \
      --cc="$(xcrun --sdk "$3" -f clang) -arch $2 -isysroot $(xcrun --sdk "$3" --show-sdk-path) -target $4" \
      --disable-autodetect --disable-all --disable-x86asm --disable-debug --disable-static \
      --enable-small --enable-optimizations --enable-shared --enable-pthreads --enable-pic --enable-version3 \
      --enable-avcodec --enable-avformat --enable-swresample --enable-swscale --enable-avfilter \
      "${filters[@]/#/--enable-filter=}" > configure.log
    make -j"$(sysctl -n hw.ncpu)" libavfilter/libavfilter.dylib > make.log
    # Linked again, now passing on what libmpv expects.
    rm libavfilter/libavfilter.9.dylib
    link="$(make V=1 -n libavfilter/libavfilter.9.dylib | grep dynamiclib | tail -1)"
    eval "$link -Wl,-reexported_symbols_list,../passed-on.txt"
    strip -x libavfilter/libavfilter.9.dylib
    install_name_tool -id @rpath/Avfilter.framework/Avfilter \
      -change /usr/local/lib/libswscale.7.dylib @rpath/Swscale.framework/Swscale \
      -change /usr/local/lib/libswresample.4.dylib @rpath/Swresample.framework/Swresample \
      -change /usr/local/lib/libavutil.58.dylib @rpath/Avutil.framework/Avutil \
      libavfilter/libavfilter.9.dylib
  )
}
build phone arm64 iphoneos arm64-apple-ios13.0
build sim-arm64 arm64 iphonesimulator arm64-apple-ios13.0-simulator
build sim-x86_64 x86_64 iphonesimulator x86_64-apple-ios13.0-simulator

framework() { # folder dylib…
  local to="$work/$1/Avfilter.framework"
  shift
  mkdir -p "$to"
  lipo -create "$@" -output "$to/Avfilter"
  for entry in "CFBundleExecutable Avfilter" "CFBundleIdentifier com.github.media-kit.Avfilter" \
    "CFBundlePackageType FMWK" "CFBundleShortVersionString 1.0" "CFBundleVersion 1.0" "MinimumOSVersion 13.0"; do
    /usr/libexec/PlistBuddy -c "Add :${entry%% *} string ${entry#* }" "$to/Info.plist" > /dev/null
  done
  codesign --force --sign - "$to"
}
framework out-phone phone/libavfilter/libavfilter.9.dylib
framework out-sim sim-arm64/libavfilter/libavfilter.9.dylib sim-x86_64/libavfilter/libavfilter.9.dylib
rm -rf "$here/Avfilter.xcframework"
xcodebuild -create-xcframework -framework out-phone/Avfilter.framework \
  -framework out-sim/Avfilter.framework -output "$here/Avfilter.xcframework"
