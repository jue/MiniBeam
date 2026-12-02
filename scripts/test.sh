#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"
WORK_DIR="$ROOT_DIR/.build/tests"
DEV_DIR="$(xcode-select -p)"

# Full Xcode environments (e.g. GitHub Actions macos runners) support `swift test` directly,
# whereas CommandLineTools-only setups use the direct swiftc + Testing.framework runner below.
if [[ ! -d "${DEV_DIR}/Library/Developer/Frameworks/Testing.framework" ]]; then
  echo "==> Running MiniBeamCoreTests via swift test..."
  exec swift test
fi

echo "==> Building and running MiniBeamCoreTests (${TARGET})..."
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"

CORE_SOURCES=()
while IFS= read -r file; do
  CORE_SOURCES+=("$file")
done < <(find Sources/MiniBeamCore -name '*.swift' | sort)

TEST_SOURCES=()
while IFS= read -r file; do
  TEST_SOURCES+=("$file")
done < <(find Tests/MiniBeamCoreTests -name '*.swift' | sort)

# 1. Build MiniBeamCore dynamic library for test target
swiftc \
  -swift-version 6 \
  -target "$TARGET" \
  -emit-module \
  -emit-library \
  -module-name MiniBeamCore \
  -parse-as-library \
  -o "$WORK_DIR/libMiniBeamCore.dylib" \
  "${CORE_SOURCES[@]}"

# 2. Generate Swift Testing entry point and link test runner
cat > "$WORK_DIR/TestMain.swift" <<'EOF'
import Darwin
import Testing

@main
struct MiniBeamTestMain {
    static func main() async {
        let exitCode: CInt = await Testing.__swiftPMEntryPoint()
        exit(exitCode)
    }
}
EOF

FRAMEWORKS_DIR="${DEV_DIR}/Library/Developer/Frameworks"
INTEROP_LIB_DIR="${DEV_DIR}/Library/Developer/usr/lib"
PLUGIN_DIR="${DEV_DIR}/usr/lib/swift/host/plugins/testing"

swiftc \
  -swift-version 6 \
  -target "$TARGET" \
  -I "$WORK_DIR" \
  -L "$WORK_DIR" \
  -lMiniBeamCore \
  -Xlinker -rpath -Xlinker @loader_path \
  -F "$FRAMEWORKS_DIR" \
  -framework Testing \
  -Xlinker -rpath -Xlinker "$FRAMEWORKS_DIR" \
  -Xlinker -rpath -Xlinker "$INTEROP_LIB_DIR" \
  -plugin-path "$PLUGIN_DIR" \
  -parse-as-library \
  -o "$WORK_DIR/MiniBeamCoreTestsRunner" \
  "${TEST_SOURCES[@]}" \
  "$WORK_DIR/TestMain.swift"

"$WORK_DIR/MiniBeamCoreTestsRunner"
