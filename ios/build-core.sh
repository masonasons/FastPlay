#!/usr/bin/env bash
# Build FastPlay's engine for the iPhone: everything but the windows, as one static
# library per SDK that the Xcode project links.
#
#   ios/build-core.sh                  (the simulator and the device)
#   ios/build-core.sh iphonesimulator  (one of them)
#   ios/build-core.sh iphoneos
#   ios/build-core.sh watchos          (the Apple Watch app in ios/watch: the watch,
#   ios/build-core.sh watchsimulator    and its simulator; FFmpeg in ffmpeg-watchos/)
#
# Needs what a Mac build needs (download-deps.sh), and FFmpeg for iOS in
# ffmpeg-ios/: ci/ffmpeg/build.sh ios ffmpeg-ios. The libraries come out in
# ios/build/lib/<sdk>/libFastPlayCore.a, FastPlay's own code and the libraries it
# is built with in one; FFmpeg's are linked from ffmpeg-ios/lib/<sdk>.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
config="${CONFIGURATION:-Release}"
ios_min="${IPHONEOS_DEPLOYMENT_TARGET:-17.0}"
watch_min="${WATCHOS_DEPLOYMENT_TARGET:-27.0}"
sdks=("${@:-iphonesimulator iphoneos}")
# shellcheck disable=SC2206
sdks=(${sdks[*]})

for sdk in "${sdks[@]}"; do
    case "$sdk" in
        iphoneos) system=iOS archs="arm64" min="$ios_min" ;;
        iphonesimulator) system=iOS archs="arm64;x86_64" min="$ios_min" ;;
        # Series 9 and later: arm64, not the older watches' arm64_32
        watchos) system=watchOS archs="arm64" min="$watch_min" ;;
        watchsimulator) system=watchOS archs="arm64" min="$watch_min" ;;
        *) echo "usage: $0 [iphonesimulator] [iphoneos] [watchos] [watchsimulator]" >&2; exit 2 ;;
    esac
    build="$root/ios/build/core-$sdk"
    cmake -S "$root" -B "$build" \
        -DCMAKE_SYSTEM_NAME="$system" \
        -DCMAKE_OSX_SYSROOT="$sdk" \
        -DCMAKE_OSX_ARCHITECTURES="$archs" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$min" \
        -DCMAKE_BUILD_TYPE="$config" \
        -DFETCHCONTENT_QUIET=ON
    cmake --build "$build" --parallel "$(sysctl -n hw.ncpu)"

    # One library of them all, for the app to link
    out="$root/ios/build/lib/$sdk"
    mkdir -p "$out"
    libs=()
    while IFS= read -r lib; do libs+=("$lib"); done < <(find "$build" -name '*.a' -not -path '*/CMakeFiles/*')
    libtool -static -no_warning_for_no_symbols -o "$out/libFastPlayCore.a" "${libs[@]}"
    echo "FastPlayCore for $sdk: $out/libFastPlayCore.a"
done
