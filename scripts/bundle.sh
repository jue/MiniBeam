#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

BUILD_CONFIG="${1:-release}"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"
APP_NAME="MiniBeam"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
WORK_DIR="$ROOT_DIR/.build/bundle-${BUILD_CONFIG}"
DEV_DIR="$(xcode-select -p)"

# Select an SDK compatible with available SwiftUI macro plugins (handles CLT-only macOS 27 setups)
SDK_PATH="$(xcrun --show-sdk-path)"
SWIFTUICORE_DIR="${SDK_PATH}/System/Library/Frameworks/SwiftUICore.framework"
if [[ -d "$SWIFTUICORE_DIR" ]] && grep -rIq "StateMacro" "$SWIFTUICORE_DIR" 2>/dev/null; then
  if ! find "$DEV_DIR" -maxdepth 6 -name "*SwiftUIMacros*" 2>/dev/null | grep -q .; then
    for candidate in "${DEV_DIR}/SDKs/MacOSX26.5.sdk" "${DEV_DIR}/SDKs/MacOSX26.sdk" "${DEV_DIR}/SDKs/MacOSX15"*.sdk "${DEV_DIR}/SDKs/MacOSX14"*.sdk; do
      if [[ -d "$candidate" ]] && ! grep -rIq "StateMacro" "${candidate}/System/Library/Frameworks/SwiftUICore.framework" 2>/dev/null; then
        SDK_PATH="$candidate"
        break
      fi
    done
  fi
fi

echo "==> Building ${APP_NAME} (${BUILD_CONFIG}, ${TARGET}, SDK: $(basename "$SDK_PATH"))..."
rm -rf "$WORK_DIR" "$APP_BUNDLE"
mkdir -p "$WORK_DIR" "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

OPT_FLAGS=()
if [[ "$BUILD_CONFIG" == "release" ]]; then
  OPT_FLAGS=(-O -whole-module-optimization)
else
  OPT_FLAGS=(-Onone -g -whole-module-optimization)
fi

CORE_SOURCES=()
while IFS= read -r file; do
  CORE_SOURCES+=("$file")
done < <(find Sources/MiniBeamCore -name '*.swift' | sort)

APP_SOURCES=()
while IFS= read -r file; do
  APP_SOURCES+=("$file")
done < <(find Sources/MiniBeamApp -name '*.swift' | sort)

# 1. Compile MiniBeamCore into a static library + swiftmodule
echo "    [1/4] Compiling MiniBeamCore..."
swiftc \
  -sdk "$SDK_PATH" \
  -swift-version 6 \
  -target "$TARGET" \
  "${OPT_FLAGS[@]}" \
  -module-name MiniBeamCore \
  -parse-as-library \
  -emit-module \
  -emit-module-path "$WORK_DIR/MiniBeamCore.swiftmodule" \
  -emit-object \
  -o "$WORK_DIR/MiniBeamCore.o" \
  "${CORE_SOURCES[@]}"

ar rcs "$WORK_DIR/libMiniBeamCore.a" "$WORK_DIR/MiniBeamCore.o"

# 2. Compile MiniBeamApp and statically link MiniBeamCore into a self-contained binary
echo "    [2/4] Compiling MiniBeamApp..."
swiftc \
  -sdk "$SDK_PATH" \
  -swift-version 6 \
  -target "$TARGET" \
  "${OPT_FLAGS[@]}" \
  -module-name MiniBeamApp \
  -parse-as-library \
  -I "$WORK_DIR" \
  -L "$WORK_DIR" \
  -lMiniBeamCore \
  -framework AppKit \
  -framework SwiftUI \
  -o "$APP_BUNDLE/Contents/MacOS/${APP_NAME}" \
  "${APP_SOURCES[@]}"

# 3. Bundle slim embedded Mutagen engine (unless opted out for fast dev builds)
if [[ "${MINIBEAM_SKIP_EMBED_MUTAGEN:-0}" == "1" ]]; then
  echo "    [3/4] Skipping embedded Mutagen (MINIBEAM_SKIP_EMBED_MUTAGEN=1)"
else
  echo "    [3/4] Bundling slim embedded Mutagen engine..."
  "$ROOT_DIR/scripts/prepare-mutagen.sh" "$APP_BUNDLE/Contents/Resources/bin"
fi

# 4. Assemble .app bundle & ad-hoc sign
echo "    [4/4] Assembling ${APP_BUNDLE}..."
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -n "${MINIBEAM_VERSION:-}" ]]; then
  CLEAN_VERSION="${MINIBEAM_VERSION#v}"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${CLEAN_VERSION}" "$APP_BUNDLE/Contents/Info.plist"
fi
if [[ -n "${MINIBEAM_BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${MINIBEAM_BUILD_NUMBER}" "$APP_BUNDLE/Contents/Info.plist"
fi
UPDATE_REPO="${MINIBEAM_UPDATE_REPO:-${GITHUB_REPOSITORY:-}}"
if [[ -n "$UPDATE_REPO" ]]; then
  /usr/libexec/PlistBuddy -c "Set :MBUpdateGitHubRepository ${UPDATE_REPO}" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :MBUpdateGitHubRepository string ${UPDATE_REPO}" "$APP_BUNDLE/Contents/Info.plist"
fi
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"

if [[ -x "$APP_BUNDLE/Contents/Resources/bin/mutagen" ]]; then
  chmod +x "$APP_BUNDLE/Contents/Resources/bin/mutagen"
  codesign --force --sign - "$APP_BUNDLE/Contents/Resources/bin/mutagen"
fi
codesign --force --deep --sign - "$APP_BUNDLE"

APP_SIZE="$(du -sh "$APP_BUNDLE" | awk '{print $1}')"
echo "==> Done! App bundle created at:"
echo "    $APP_BUNDLE (${APP_SIZE})"
echo "    Run with: open \"$APP_BUNDLE\""
