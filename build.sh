#!/usr/bin/env bash
# Build TrollVPN Stage B: subscription/UI + Libbox (sing-box) + PerAppProxy traffic capture.
set -euo pipefail
cd "$(dirname "$0")"

OUT_DIR="${OUT_DIR:-dist}"
MIN_IOS="${MIN_IOS:-14.0}"
LIBBOX_DIR="${LIBBOX_DIR:-Frameworks/Libbox.xcframework/ios-arm64}"
LIBBOX_FRAMEWORK="$LIBBOX_DIR/Libbox.framework"

if ! command -v xcrun >/dev/null 2>&1; then
  echo "This build script needs macOS with Xcode / Command Line Tools." >&2
  exit 1
fi
if ! command -v ldid >/dev/null 2>&1; then
  echo "ldid is required: brew install ldid-procursus" >&2
  exit 1
fi
if [ ! -d "$LIBBOX_FRAMEWORK" ]; then
  echo "Libbox.framework missing at $LIBBOX_FRAMEWORK; run the workflow fetch step first" >&2
  exit 1
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
mkdir -p "$OUT_DIR"
echo "SDK:    $SDK"
echo "Libbox: $LIBBOX_FRAMEWORK"

xcrun --sdk iphoneos clang \
  -arch arm64 \
  -miphoneos-version-min="$MIN_IOS" \
  -isysroot "$SDK" \
  -dynamiclib \
  -fobjc-arc \
  -fblocks \
  -fmodules \
  -fcxx-modules \
  -fvisibility=hidden \
  -O2 \
  -Wall \
  -Wextra \
  -Wno-unused-parameter \
  -Wno-unused-command-line-argument \
  -I Sources \
  -I PerAppProxy \
  -I "$LIBBOX_FRAMEWORK/Headers" \
  -F "$LIBBOX_DIR" \
  -framework Libbox \
  -framework Foundation \
  -framework UIKit \
  -framework CoreGraphics \
  -framework CFNetwork \
  -framework AVFoundation \
  -framework MobileCoreServices \
  -framework Security \
  -framework Network \
  -lresolv \
  -Wl,-undefined,dynamic_lookup \
  -install_name "@executable_path/Frameworks/TrollVPN.dylib" \
  -o "$OUT_DIR/TrollVPN.dylib" \
  Sources/TVEnvironment.c \
  Sources/TVSubscription.m \
  Sources/TVVPNCore.m \
  Sources/TVOverlay.m \
  PerAppProxy/PPPLog.m \
  PerAppProxy/PPPVersion.m \
  PerAppProxy/PPPSettings.m \
  PerAppProxy/PPPRuntimeConfig.m \
  PerAppProxy/PPPProxyEngine.m \
  PerAppProxy/PPPSocketHook.m \
  PerAppProxy/PPPMediaServer.m \
  PerAppProxy/PPPAVRelay.m \
  PerAppProxy/PPPCrashGuard.m \
  PerAppProxy/fishhook.c

ldid -S "$OUT_DIR/TrollVPN.dylib"
echo "--- built artifact ---"
ls -lh "$OUT_DIR/TrollVPN.dylib"
file "$OUT_DIR/TrollVPN.dylib"
lipo -info "$OUT_DIR/TrollVPN.dylib"
otool -L "$OUT_DIR/TrollVPN.dylib" | head -40
shasum -a 256 "$OUT_DIR/TrollVPN.dylib"
