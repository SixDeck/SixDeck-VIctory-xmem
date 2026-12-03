#!/bin/bash
# =============================================================================
# SixDeck-VIctory — Personal Pipeline & Shader Cache Backup / Restore Tool
# =============================================================================
# Export your locally compiled pipelines/shaders to a .tar.zst archive so you
# never have to recompile them after a SteamOS reset or reinstall.
# (For personal backup only — never upload game-derived caches publicly.)
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
STATE="$ROOT/local"

usage() {
  cat <<'EOF'
Usage:
  scripts/cache-backup.sh export /path/to/sixdeck-cache-backup.tar.zst
  scripts/cache-backup.sh import /path/to/sixdeck-cache-backup.tar.zst
EOF
}

if (( $# < 2 )); then
  usage >&2
  exit 1
fi

CMD=$1
ARCHIVE=$2

case "$CMD" in
  export)
    mkdir -p "$(dirname "$ARCHIVE")"
    items=()
    for d in cache mesa-cache vkd3d-cache; do
      [ -d "$STATE/$d" ] && items+=("$d")
    done
    if (( ${#items[@]} == 0 )); then
      echo "[ERROR] No cache directories found in $STATE." >&2
      exit 1
    fi
    echo "[export] Archiving ${items[*]} -> $ARCHIVE (zstd -3, multi-threaded)..."
    tar -C "$STATE" -I 'zstd -T0 -3' -cf "$ARCHIVE" "${items[@]}"
    sha256sum "$ARCHIVE" > "${ARCHIVE}.sha256"
    ls -lh "$ARCHIVE"
    echo "[OK] Personal cache backup saved (+ .sha256 checksum)."
    ;;

  import)
    if [ ! -f "$ARCHIVE" ]; then
      echo "[ERROR] Archive not found: $ARCHIVE" >&2
      exit 1
    fi
    if [ -f "${ARCHIVE}.sha256" ]; then
      echo "[import] Verifying SHA-256 checksum..."
      (cd "$(dirname "$ARCHIVE")" && sha256sum -c "$(basename "${ARCHIVE}.sha256")")
    fi
    mkdir -p "$STATE"
    echo "[import] Extracting $ARCHIVE into $STATE..."
    tar -C "$STATE" --zstd -xf "$ARCHIVE"
    sync
    echo "[OK] Pipeline & shader cache restored into $STATE!"
    ;;

  *)
    usage >&2
    exit 1
    ;;
esac
