#!/usr/bin/env bash
# Build single TrollVPN.dylib: UI + subscription + PerAppProxy + embedded libbox (sing-box).
# TVEnvironment.o is compiled and linked FIRST so GOMAXPROCS/GODEBUG are set before Go's __rt0_arm64_ios_lib.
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
OBJ="$OUT_DIR/obj"
rm -rf "$OBJ"
mkdir -p "$OBJ" "$OUT_DIR"
echo "SDK:    $SDK"
echo "Libbox: $LIBBOX_FRAMEWORK"

COMMON=(
  -arch arm64
  -miphoneos-version-min="$MIN_IOS"
  -isysroot "$SDK"
  -fblocks
  -fmodules
  -fcxx-modules
  -fvisibility=hidden
  -O2
  -Wall
  -Wextra
  -Wno-unused-parameter
  -Wno-unused-command-line-argument
  -I Sources
  -I PerAppProxy
  -I "$LIBBOX_FRAMEWORK/Headers"
  -F "$LIBBOX_DIR"
)

for src in Sources/TVSubscription.m Sources/TVVPNCore.m Sources/TVOverlay.m PerAppProxy/PPPLog.m PerAppProxy/PPPVersion.m PerAppProxy/PPPSettings.m PerAppProxy/PPPRuntimeConfig.m PerAppProxy/PPPProxyEngine.m PerAppProxy/PPPSocketHook.m PerAppProxy/PPPMediaServer.m PerAppProxy/PPPAVRelay.m PerAppProxy/PPPCrashGuard.m; do
  name="$(basename "${src%.m}")"
  xcrun --sdk iphoneos clang "${COMMON[@]}" -fobjc-arc -c "$src" -o "$OBJ/$name.o"
done
for src in Sources/TVEnvironment.c PerAppProxy/fishhook.c; do
  name="$(basename "${src%.c}")"
  xcrun --sdk iphoneos clang "${COMMON[@]}" -c "$src" -o "$OBJ/$name.o"
done

# Link order is deliberate: TVEnvironment.o first, libbox framework last.
# This puts TVConfigureEmbeddedRuntime at __init_offsets[0], ahead of Go's runtime initializer.
OBJECTS=(
  "$OBJ/TVEnvironment.o"
  "$OBJ/TVSubscription.o"
  "$OBJ/TVVPNCore.o"
  "$OBJ/TVOverlay.o"
  "$OBJ/PPPLog.o"
  "$OBJ/PPPVersion.o"
  "$OBJ/PPPSettings.o"
  "$OBJ/PPPRuntimeConfig.o"
  "$OBJ/PPPProxyEngine.o"
  "$OBJ/PPPSocketHook.o"
  "$OBJ/PPPMediaServer.o"
  "$OBJ/PPPAVRelay.o"
  "$OBJ/PPPCrashGuard.o"
  "$OBJ/fishhook.o"
)

xcrun --sdk iphoneos clang \
  -arch arm64 \
  -miphoneos-version-min="$MIN_IOS" \
  -isysroot "$SDK" \
  -dynamiclib \
  -O2 \
  "${OBJECTS[@]}" \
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
  -o "$OUT_DIR/TrollVPN.dylib"

ldid -S "$OUT_DIR/TrollVPN.dylib"
echo "--- built artifact ---"
ls -lh "$OUT_DIR/TrollVPN.dylib"
file "$OUT_DIR/TrollVPN.dylib"
lipo -info "$OUT_DIR/TrollVPN.dylib"
otool -L "$OUT_DIR/TrollVPN.dylib" | head -40
shasum -a 256 "$OUT_DIR/TrollVPN.dylib"
