#!/usr/bin/env bash
# Build TrollVPN.dylib (Stage A: UI + subscription parser + floating dock).
# Stage B links Libbox.xcframework and the traffic hook layer.
set -euo pipefail
cd "$(dirname "$0")"

OUT_DIR="${OUT_DIR:-dist}"
MIN_IOS="${MIN_IOS:-14.0}"

if ! command -v xcrun >/dev/null 2>&1; then
  echo "This build script needs macOS with Xcode / Command Line Tools." >&2
  exit 1
fi
if ! command -v ldid >/dev/null 2>&1; then
  echo "ldid is required: brew install ldid-procursus" >&2
  exit 1
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
mkdir -p "$OUT_DIR"
echo "SDK: $SDK"

xcrun --sdk iphoneos clang \
  -arch arm64 \
  -miphoneos-version-min="$MIN_IOS" \
  -isysroot "$SDK" \
  -dynamiclib \
  -fobjc-arc \
  -fblocks \
  -O2 \
  -Wall \
  -Wextra \
  -Wno-unused-parameter \
  -I Sources \
  -framework Foundation \
  -framework UIKit \
  -framework CoreGraphics \
  -install_name "@executable_path/Frameworks/TrollVPN.dylib" \
  -o "$OUT_DIR/TrollVPN.dylib" \
  Sources/TVSubscription.m \
  Sources/TVVPNCore.m \
  Sources/TVOverlay.m

ldid -S "$OUT_DIR/TrollVPN.dylib"
file "$OUT_DIR/TrollVPN.dylib"
lipo -info "$OUT_DIR/TrollVPN.dylib"
otool -L "$OUT_DIR/TrollVPN.dylib"
shasum -a 256 "$OUT_DIR/TrollVPN.dylib"
