#!/usr/bin/env bash
set -euo pipefail

# Prepares a slim embedded Mutagen binary + slimmed mutagen-agents.tar.gz
# into a cached directory under .build/vendor/mutagen/ and optionally installs
# them into a target directory (e.g. dist/MiniBeam.app/Contents/Resources/bin).
#
# Environment variables:
#   MINIBEAM_MUTAGEN_VERSION        Pinned GitHub release version (default: 0.18.1)
#   MINIBEAM_MUTAGEN_PLATFORMS      Space-separated agent platforms to keep
#                                   (default: "darwin_amd64 darwin_arm64 linux_amd64 linux_arm64")
#   MINIBEAM_FORCE_DOWNLOAD_MUTAGEN Set to 1 to skip local Homebrew lookup and download official release

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DEST_DIR="${1:-}"

PINNED_VERSION="${MINIBEAM_MUTAGEN_VERSION:-0.18.1}"
PLATFORMS_STR="${MINIBEAM_MUTAGEN_PLATFORMS:-darwin_amd64 darwin_arm64 linux_amd64 linux_arm64}"
FORCE_DOWNLOAD="${MINIBEAM_FORCE_DOWNLOAD_MUTAGEN:-0}"

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  arm64|aarch64)
    GOARCH="arm64"
    EXPECTED_FILE_ARCH="arm64"
    ;;
  x86_64|amd64)
    GOARCH="amd64"
    EXPECTED_FILE_ARCH="x86_64"
    ;;
  *)
    echo "Error: Unsupported macOS architecture: ${HOST_ARCH}" >&2
    exit 1
    ;;
esac

# Split PLATFORMS_STR into a sorted array for deterministic cache keys & archives
PLATFORMS=()
while IFS= read -r p; do
  [[ -n "$p" ]] && PLATFORMS+=("$p")
done < <(printf '%s\n' $PLATFORMS_STR | sort -u)

if [[ "${#PLATFORMS[@]}" -eq 0 ]]; then
  echo "Error: MINIBEAM_MUTAGEN_PLATFORMS must contain at least one platform." >&2
  exit 1
fi

PLATFORMS_CANONICAL="$(IFS=,; echo "${PLATFORMS[*]}")"
VENDOR_BASE="$ROOT_DIR/.build/vendor/mutagen"

format_bytes() {
  local bytes="$1"
  awk -v b="$bytes" 'BEGIN {
    if (b >= 1048576) printf "%.2f MiB (%d B)", b / 1048576.0, b;
    else if (b >= 1024) printf "%.1f KiB (%d B)", b / 1024.0, b;
    else printf "%d B", b;
  }'
}

file_size_bytes() {
  stat -f '%z' "$1"
}

binary_matches_host_arch() {
  local bin="$1"
  [[ -x "$bin" ]] && file -b "$bin" | grep -q "$EXPECTED_FILE_ARCH"
}

# Try to find a local Mutagen + mutagen-agents.tar.gz installation (e.g. Homebrew Cellar)
LOCAL_BIN=""
LOCAL_AGENTS=""
LOCAL_VERSION=""
SOURCE_DESC=""

find_local_mutagen() {
  local candidates=()
  if command -v brew >/dev/null 2>&1; then
    local brew_prefix
    brew_prefix="$(brew --prefix mutagen 2>/dev/null || true)"
    [[ -n "$brew_prefix" ]] && candidates+=("$brew_prefix")
  fi
  candidates+=("/opt/homebrew/opt/mutagen" "/usr/local/opt/mutagen")

  if command -v mutagen >/dev/null 2>&1; then
    local path_bin path_dir
    path_bin="$(command -v mutagen)"
    path_dir="$(cd "$(dirname "$path_bin")" && pwd)"
    candidates+=("$path_dir" "$(cd "$path_dir/.." && pwd)")
  fi

  local base bin agents
  for base in "${candidates[@]}"; do
    [[ -d "$base" ]] || continue
    bin=""
    if [[ -x "$base/bin/mutagen" ]]; then
      bin="$base/bin/mutagen"
    elif [[ -x "$base/mutagen" ]]; then
      bin="$base/mutagen"
    else
      continue
    fi

    binary_matches_host_arch "$bin" || continue

    agents=""
    for candidate_agents in \
      "$(dirname "$bin")/mutagen-agents.tar.gz" \
      "$base/libexec/mutagen-agents.tar.gz" \
      "$(dirname "$bin")/../libexec/mutagen-agents.tar.gz"; do
      if [[ -f "$candidate_agents" ]]; then
        agents="$candidate_agents"
        break
      fi
    done

    if [[ -n "$agents" ]]; then
      local ver
      ver="$("$bin" version 2>/dev/null | head -n 1 | tr -d '[:space:]' || true)"
      if [[ -n "$ver" ]]; then
        LOCAL_BIN="$bin"
        LOCAL_AGENTS="$agents"
        LOCAL_VERSION="$ver"
        SOURCE_DESC="local ($bin)"
        return 0
      fi
    fi
  done
  return 1
}

if [[ "$FORCE_DOWNLOAD" != "1" ]] && find_local_mutagen; then
  TARGET_VERSION="$LOCAL_VERSION"
else
  TARGET_VERSION="$PINNED_VERSION"
fi

CACHE_DIR="$VENDOR_BASE/v${TARGET_VERSION}/darwin_${GOARCH}"
SLIM_DIR="$CACHE_DIR/slim"
META_FILE="$SLIM_DIR/metadata.env"

cache_is_valid() {
  [[ -x "$SLIM_DIR/mutagen" ]] && \
  [[ -f "$SLIM_DIR/mutagen-agents.tar.gz" ]] && \
  [[ -f "$META_FILE" ]] && \
  grep -qx "PLATFORMS='${PLATFORMS_CANONICAL}'" "$META_FILE" && \
  binary_matches_host_arch "$SLIM_DIR/mutagen"
}

if ! cache_is_valid; then
  mkdir -p "$CACHE_DIR"

  SRC_BIN=""
  SRC_AGENTS=""
  TMP_WORK="$(mktemp -d)"
  trap 'rm -rf "$TMP_WORK"' EXIT

  if [[ -n "$LOCAL_BIN" && -n "$LOCAL_AGENTS" ]]; then
    SRC_BIN="$LOCAL_BIN"
    SRC_AGENTS="$LOCAL_AGENTS"
  else
    TARBALL_NAME="mutagen_darwin_${GOARCH}_v${TARGET_VERSION}.tar.gz"
    TARBALL_PATH="$CACHE_DIR/$TARBALL_NAME"
    DOWNLOAD_URL="https://github.com/mutagen-io/mutagen/releases/download/v${TARGET_VERSION}/${TARBALL_NAME}"
    SOURCE_DESC="github-release (v${TARGET_VERSION})"

    if [[ ! -f "$TARBALL_PATH" ]]; then
      echo "    Downloading Mutagen v${TARGET_VERSION} (darwin/${GOARCH}) from GitHub..."
      TMP_TARBALL="${TARBALL_PATH}.tmp.$$"
      rm -f "$TMP_TARBALL"
      curl -fL --retry 3 --retry-delay 2 --silent --show-error \
        -o "$TMP_TARBALL" "$DOWNLOAD_URL"
      mv "$TMP_TARBALL" "$TARBALL_PATH"
    else
      SOURCE_DESC="cached-release (v${TARGET_VERSION})"
    fi

    # Verify SHA256 for known official release tarballs
    EXPECTED_SHA256=""
    if [[ "$TARGET_VERSION" == "0.18.1" && "$GOARCH" == "arm64" ]]; then
      EXPECTED_SHA256="6f810416d9e5fc4fd5e18431146f8b3c5a2056ba5a24f76c1e66da86eb3257e2"
    fi
    if [[ -n "$EXPECTED_SHA256" ]]; then
      ACTUAL_SHA256="$(shasum -a 256 "$TARBALL_PATH" | awk '{print $1}')"
      if [[ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]]; then
        echo "Error: SHA256 mismatch for ${TARBALL_NAME}!" >&2
        echo "  Expected: ${EXPECTED_SHA256}" >&2
        echo "  Actual:   ${ACTUAL_SHA256}" >&2
        rm -f "$TARBALL_PATH"
        exit 1
      fi
    fi

    mkdir -p "$TMP_WORK/extracted"
    tar -xzf "$TARBALL_PATH" -C "$TMP_WORK/extracted"
    SRC_BIN="$TMP_WORK/extracted/mutagen"
    SRC_AGENTS="$TMP_WORK/extracted/mutagen-agents.tar.gz"

    if [[ ! -x "$SRC_BIN" || ! -f "$SRC_AGENTS" ]]; then
      echo "Error: Release archive ${TARBALL_NAME} is missing mutagen or mutagen-agents.tar.gz" >&2
      exit 1
    fi
  fi

  ORIG_AGENTS_BYTES="$(file_size_bytes "$SRC_AGENTS")"
  ORIG_AGENT_COUNT="$(tar -tzf "$SRC_AGENTS" | wc -l | tr -d '[:space:]')"
  ACTUAL_VERSION="$("$SRC_BIN" version 2>/dev/null | head -n 1 | tr -d '[:space:]' || echo "$TARGET_VERSION")"

  # Repack mutagen-agents.tar.gz keeping only the required platforms
  mkdir -p "$TMP_WORK/agents" "$TMP_WORK/slim_out"
  SLIM_MODE="slim"

  if tar -xzf "$SRC_AGENTS" -C "$TMP_WORK/agents" "${PLATFORMS[@]}" 2>/dev/null; then
    # Verify all requested platform binaries exist and are non-empty
    MISSING=0
    for p in "${PLATFORMS[@]}"; do
      if [[ ! -s "$TMP_WORK/agents/$p" ]]; then
        MISSING=1
        break
      fi
    done

    if [[ "$MISSING" -eq 0 ]]; then
      xattr -cr "$TMP_WORK/agents" 2>/dev/null || true
      COPYFILE_DISABLE=1 tar -C "$TMP_WORK/agents" --format ustar -cf - "${PLATFORMS[@]}" \
        | gzip -9 > "$TMP_WORK/slim_out/mutagen-agents.tar.gz"

      if ! gzip -t "$TMP_WORK/slim_out/mutagen-agents.tar.gz" 2>/dev/null; then
        SLIM_MODE="full-fallback"
      fi
    else
      SLIM_MODE="full-fallback"
    fi
  else
    SLIM_MODE="full-fallback"
  fi

  if [[ "$SLIM_MODE" == "full-fallback" ]]; then
    echo "    Warning: Could not repack mutagen-agents.tar.gz for (${PLATFORMS_CANONICAL}); falling back to full bundle." >&2
    cp "$SRC_AGENTS" "$TMP_WORK/slim_out/mutagen-agents.tar.gz"
  fi

  cp "$SRC_BIN" "$TMP_WORK/slim_out/mutagen"
  chmod +x "$TMP_WORK/slim_out/mutagen"
  xattr -cr "$TMP_WORK/slim_out" 2>/dev/null || true

  SLIM_AGENTS_BYTES="$(file_size_bytes "$TMP_WORK/slim_out/mutagen-agents.tar.gz")"
  MUTAGEN_BYTES="$(file_size_bytes "$TMP_WORK/slim_out/mutagen")"

  {
    printf 'VERSION=%q\n' "$ACTUAL_VERSION"
    printf 'ARCH=%q\n' "$GOARCH"
    printf 'SOURCE=%q\n' "$SOURCE_DESC"
    printf 'SLIM_MODE=%q\n' "$SLIM_MODE"
    printf "PLATFORMS='%s'\n" "$PLATFORMS_CANONICAL"
    printf 'ORIG_AGENT_COUNT=%q\n' "$ORIG_AGENT_COUNT"
    printf 'ORIG_AGENTS_BYTES=%q\n' "$ORIG_AGENTS_BYTES"
    printf 'SLIM_AGENTS_BYTES=%q\n' "$SLIM_AGENTS_BYTES"
    printf 'MUTAGEN_BYTES=%q\n' "$MUTAGEN_BYTES"
  } > "$TMP_WORK/slim_out/metadata.env"

  rm -rf "$SLIM_DIR"
  mv "$TMP_WORK/slim_out" "$SLIM_DIR"
fi

# Load metadata for summary output
# shellcheck disable=SC1090
source "$META_FILE"

if [[ -n "$DEST_DIR" ]]; then
  mkdir -p "$DEST_DIR"
  cp "$SLIM_DIR/mutagen" "$DEST_DIR/mutagen"
  cp "$SLIM_DIR/mutagen-agents.tar.gz" "$DEST_DIR/mutagen-agents.tar.gz"
  chmod +x "$DEST_DIR/mutagen"
  xattr -cr "$DEST_DIR" 2>/dev/null || true
fi

TOTAL_EMBEDDED_BYTES=$((MUTAGEN_BYTES + SLIM_AGENTS_BYTES))
SAVED_BYTES=$((ORIG_AGENTS_BYTES - SLIM_AGENTS_BYTES))
SAVED_PCT="$(awk -v orig="$ORIG_AGENTS_BYTES" -v saved="$SAVED_BYTES" 'BEGIN { if (orig > 0) printf "%.1f%%", (saved * 100.0) / orig; else print "0.0%"; }')"

echo "    Embedded Mutagen v${VERSION} (darwin/${ARCH}, source: ${SOURCE}, mode: ${SLIM_MODE})"
echo "      - mutagen binary:        $(format_bytes "$MUTAGEN_BYTES")"
echo "      - mutagen-agents.tar.gz: $(format_bytes "$SLIM_AGENTS_BYTES") [slimmed from $(format_bytes "$ORIG_AGENTS_BYTES"), -${SAVED_PCT}]"
echo "      - included platforms:    ${PLATFORMS} (from ${ORIG_AGENT_COUNT} upstream platforms)"
echo "      - total Mutagen payload: $(format_bytes "$TOTAL_EMBEDDED_BYTES")"
