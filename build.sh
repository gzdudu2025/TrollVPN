#!/usr/bin/env bash
# Build TrollVPN: UI/capture dylib (no Go runtime) + standalone TrollVPNHelper.app hosting Libbox.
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

# 1) Target-app dylib: UI + subscription + PerAppProxy only. No Go runtime in the host app.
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

# 2) Helper app: Libbox + local mixed inbound + loopback HTTP control + silent-audio keepalive.
HELPER_APP_DIR="$OUT_DIR/TrollVPNHelper.app"
rm -rf "$HELPER_APP_DIR"
mkdir -p "$HELPER_APP_DIR"
xcrun --sdk iphoneos clang \
  -arch arm64 \
  -miphoneos-version-min="$MIN_IOS" \
  -isysroot "$SDK" \
  -fobjc-arc \
  -fblocks \
  -fmodules \
  -fcxx-modules \
  -O2 \
  -Wall \
  -Wextra \
  -Wno-unused-parameter \
  -Wno-unused-command-line-argument \
  -I Sources \
  -I Helper \
  -I "$LIBBOX_FRAMEWORK/Headers" \
  -F "$LIBBOX_DIR" \
  -framework Libbox \
  -framework Foundation \
  -framework UIKit \
  -framework AVFoundation \
  -framework CoreGraphics \
  -framework Security \
  -framework Network \
  -framework CFNetwork \
  -lresolv \
  -Wl,-undefined,dynamic_lookup \
  -o "$HELPER_APP_DIR/TrollVPNHelper" \
  Sources/TVEnvironment.c \
  Helper/main.m \
  Helper/TVHelperHTTP.m \
  Helper/TVHelperProxy.m

cp Helper/Info.plist "$HELPER_APP_DIR/Info.plist"
ldid -S"Helper/entitlements.plist" "$HELPER_APP_DIR/TrollVPNHelper"

# 3) Package helper as an IPA for TrollStore installation.
rm -rf "$OUT_DIR/ipa" "$OUT_DIR/TrollVPNHelper.ipa"
mkdir -p "$OUT_DIR/ipa/Payload"
cp -R "$HELPER_APP_DIR" "$OUT_DIR/ipa/Payload/"
( cd "$OUT_DIR/ipa" && zip -qry "../TrollVPNHelper.ipa" "Payload" )
rm -rf "$OUT_DIR/ipa"

echo "--- built artifacts ---"
ls -lh "$OUT_DIR/TrollVPN.dylib" "$OUT_DIR/TrollVPNHelper.ipa"
file "$OUT_DIR/TrollVPN.dylib" "$HELPER_APP_DIR/TrollVPNHelper"
lipo -info "$OUT_DIR/TrollVPN.dylib"
echo "--- dylib deps ---"
otool -L "$OUT_DIR/TrollVPN.dylib" | head -40
echo "--- helper deps ---"
otool -L "$HELPER_APP_DIR/TrollVPNHelper" | head -40
shasum -a 256 "$OUT_DIR/TrollVPN.dylib" "$OUT_DIR/TrollVPNHelper.ipa"
