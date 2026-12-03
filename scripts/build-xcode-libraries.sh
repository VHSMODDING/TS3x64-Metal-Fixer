#!/bin/bash
set -euo pipefail
# The game and its launcher are Intel applications, even on Apple Silicon.
DEST="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
mkdir -p "$DEST"
xcrun clang -arch x86_64 -mmacosx-version-min=10.13 -dynamiclib -fobjc-arc -O2 \
  -Wno-unguarded-availability-new -Wno-deprecated-declarations \
  -o "$DEST/libts3fix.dylib" "$SRCROOT"/dylib/*.m "$SRCROOT/dylib/fishhook.c" \
  -framework Foundation -framework AppKit -framework CoreGraphics -framework QuartzCore \
  -framework Metal -framework AudioToolbox -framework CoreAudio
xcrun clang -arch x86_64 -mmacosx-version-min=10.13 -dynamiclib -fobjc-arc -O2 \
  -Wno-unguarded-availability-new -Wno-deprecated-declarations -Wno-gnu-folding-constant \
  -o "$DEST/libts3launcherfix.dylib" "$SRCROOT"/dylib-launcher/*.m \
  -framework Foundation -framework AppKit -framework WebKit
if [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ]; then
  IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
  [ -n "$IDENTITY" ] || IDENTITY=-
  for LIB in "$DEST/libts3fix.dylib" "$DEST/libts3launcherfix.dylib"; do
    if [ "$IDENTITY" = - ]; then
      codesign --force --sign - "$LIB"
    else
      codesign --force --timestamp --options runtime --sign "$IDENTITY" "$LIB"
    fi
  done
fi
