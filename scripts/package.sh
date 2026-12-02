#!/usr/bin/env bash
set -euo pipefail

# Packages dist/MiniBeam.app into distributable .dmg, .zip, and SHA256SUMS.txt
# under dist/release/.
#
# Usage:
#   ./scripts/package.sh [version]
#
# Environment variables:
#   MINIBEAM_VERSION        Override app version (e.g. 1.0.0 or v1.0.0)
#   MINIBEAM_BUILD_NUMBER   Override CFBundleVersion (optional)
#   MINIBEAM_SKIP_BUILD     Set to 1 to package existing dist/MiniBeam.app without rebuilding

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MiniBeam"
ARCH="$(uname -m)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
RELEASE_DIR="$DIST_DIR/release"

RAW_VERSION="${1:-${MINIBEAM_VERSION:-}}"
if [[ -n "$RAW_VERSION" ]]; then
  VERSION="${RAW_VERSION#v}"
  export MINIBEAM_VERSION="$VERSION"
else
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
fi

if [[ "${MINIBEAM_SKIP_BUILD:-0}" != "1" ]]; then
  "$ROOT_DIR/scripts/bundle.sh" release
fi

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Error: App bundle not found at $APP_BUNDLE" >&2
  exit 1
fi

BASENAME="${APP_NAME}-${VERSION}-macos-${ARCH}"
ZIP_PATH="$RELEASE_DIR/${BASENAME}.zip"
DMG_PATH="$RELEASE_DIR/${BASENAME}.dmg"
CHECKSUM_PATH="$RELEASE_DIR/SHA256SUMS.txt"

echo "==> Packaging ${BASENAME} (.zip + .dmg + SHA256SUMS.txt)..."
rm -rf "$RELEASE_DIR"
mkdir -p "$RELEASE_DIR"

# 1. Create .zip archive preserving macOS bundle metadata and signatures
echo "    [1/3] Creating ${BASENAME}.zip..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

# 2. Create drag-to-Applications .dmg disk image
echo "    [2/3] Creating ${BASENAME}.dmg..."
TMP_STAGE="$(mktemp -d)"
trap 'rm -rf "$TMP_STAGE"' EXIT

cp -R "$APP_BUNDLE" "$TMP_STAGE/${APP_NAME}.app"
ln -s /Applications "$TMP_STAGE/Applications"
xattr -cr "$TMP_STAGE/${APP_NAME}.app" 2>/dev/null || true

hdiutil create \
  -volname "${APP_NAME} ${VERSION}" \
  -srcfolder "$TMP_STAGE" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH" >/dev/null

# 3. Generate SHA-256 checksums
echo "    [3/3] Generating SHA256SUMS.txt..."
(
  cd "$RELEASE_DIR"
  shasum -a 256 "${BASENAME}.dmg" "${BASENAME}.zip" > "$CHECKSUM_PATH"
)

echo "==> Release artifacts created in ${RELEASE_DIR}:"
ls -lh "$RELEASE_DIR"
echo "--- SHA256SUMS.txt ---"
cat "$CHECKSUM_PATH"
