#!/bin/bash
# =============================================================================
# SixDeck-VIctory — Dump Validator, Transformer & Storage Migration Tool
# =============================================================================
# Handles raw/nested console dumps and converts them into one of 3 layouts:
#   - internal : 100% standalone copy inside local/game/ on internal NVMe
#   - hybrid   : Hot executable + small files on NVMe, large .rpf symlinked
#                from external USB SSD / microSD (zero 200 GiB copy)
#   - external : Direct path reference to an existing folder (zero copy)
#   - --migrate-hybrid : Atomically converts an existing hybrid folder into
#                        a 100% standalone internal NVMe copy (removes symlinks)
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
STATE="$ROOT/local"
SOURCE_DIR=""
MODE=""
MIGRATE_HYBRID=0
HYBRID_THRESHOLD_MB=256   # Files >= 256 MiB are symlinked in hybrid mode

usage() {
  cat <<'EOF'
Usage: scripts/prepare-dump.sh [options]

Options:
  --source DIR        Path to your console dump (root or parent folder)
  --mode MODE         Storage layout: internal | hybrid | external
  --migrate-hybrid    Convert existing symlinked local/game/ to 100% internal NVMe
  -h, --help          Show this help
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --source) SOURCE_DIR=$2; shift 2;;
    --mode) MODE=$2; shift 2;;
    --migrate-hybrid) MIGRATE_HYBRID=1; shift;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 1;;
  esac
done

update_run_conf_game() {
  local game_path="$1"
  local conf="$ROOT/run.conf"
  touch "$conf"
  if grep -q '^GAME=' "$conf" 2>/dev/null; then
    sed -i "s|^GAME=.*|GAME=\"$game_path\"|" "$conf"
  else
    printf 'GAME="%s"\n' "$game_path" >> "$conf"
  fi
  echo "[prepare-dump] Configured GAME=\"$game_path\" in $conf"
}

find_dump_root() {
  local start="$1"
  if [ -f "$start/game_scarlett_master.exe" ]; then
    printf '%s\n' "$start"
    return 0
  fi
  # Search up to 3 levels deep for nested raw dump folders (e.g. extracted archives)
  local found
  found=$(find "$start" -maxdepth 3 -type f -name 'game_scarlett_master.exe' 2>/dev/null | head -n 1 || true)
  if [ -n "$found" ]; then
    dirname "$found"
    return 0
  fi
  return 1
}

validate_dump() {
  local dir="$1"
  local ok=1
  if [ ! -f "$dir/game_scarlett_master.exe" ]; then
    echo "[ERROR] Missing game_scarlett_master.exe in: $dir" >&2
    ok=0
  fi
  if [ ! -f "$dir/shaders.rpf" ]; then
    echo "[ERROR] Missing shaders.rpf in: $dir" >&2
    ok=0
  fi
  local rpf_count
  rpf_count=$(find "$dir" -maxdepth 3 \( -type f -o -type l \) -name '*.rpf' 2>/dev/null | wc -l)
  if (( rpf_count < 10 )); then
    echo "[WARN] Only $rpf_count .rpf archive(s) found — verify your dump is complete." >&2
  fi
  (( ok == 1 ))
}

migrate_hybrid_to_internal() {
  local target=""
  if [ -d "$STATE/game" ]; then
    target="$STATE/game"
  elif [ -d "$STATE/game-hybrid" ]; then
    target="$STATE/game-hybrid"
  else
    echo "[ERROR] No local/game or local/game-hybrid directory found." >&2
    exit 1
  fi

  local links=()
  while IFS= read -r -d '' l; do
    links+=("$l")
  done < <(find "$target" -type l -print0)

  if (( ${#links[@]} == 0 )); then
    echo "[OK] $target already has 0 symlinks (100% standalone internal NVMe)."
    update_run_conf_game "$target"
    exit 0
  fi

  local need_bytes=0 broken=0
  for l in "${links[@]}"; do
    if [ ! -e "$l" ]; then
      echo "[ERROR] Broken symlink (is your external USB/microSD plugged in?): $l" >&2
      broken=1
    else
      local sz
      sz=$(stat -Lc '%s' "$l")
      need_bytes=$((need_bytes + sz))
    fi
  done
  (( broken == 0 )) || exit 1

  local avail_bytes
  avail_bytes=$(df -B1 "$target" | awk 'NR==2 {print $4}')
  local margin_bytes=$((10 * 1024 * 1024 * 1024)) # keep 10 GiB free
  local need_gib=$((need_bytes / 1073741824))
  local avail_gib=$((avail_bytes / 1073741824))
  echo "[migrate] ${#links[@]} symlinked file(s) (~${need_gib} GiB) to materialize on internal NVMe (available: ${avail_gib} GiB)."

  if (( avail_bytes - need_bytes < margin_bytes )); then
    echo "[ERROR] Not enough free space on internal NVMe (need ~${need_gib} GiB + 10 GiB safety margin)." >&2
    exit 1
  fi

  local idx=0 total=${#links[@]}
  for l in "${links[@]}"; do
    idx=$((idx + 1))
    local real tmp
    real=$(readlink -f "$l")
    tmp="${l}.sixdeck-tmp"
    echo "[migrate $idx/$total] $(basename "$l")..."
    cp -f --sparse=auto "$real" "$tmp"
    mv -f "$tmp" "$l"
  done

  sync
  echo "[OK] Migration complete! 0 symlinks remaining. You may safely unmount your external drive."
  update_run_conf_game "$target"
}

if (( MIGRATE_HYBRID == 1 )); then
  migrate_hybrid_to_internal
  exit 0
fi

if [ -z "$SOURCE_DIR" ] || [ -z "$MODE" ]; then
  echo "[ERROR] Both --source and --mode are required." >&2
  usage >&2
  exit 1
fi

if [ ! -d "$SOURCE_DIR" ]; then
  echo "[ERROR] Source directory not found: $SOURCE_DIR" >&2
  exit 1
fi

DUMP_ROOT=$(find_dump_root "$SOURCE_DIR" || true)
if [ -z "$DUMP_ROOT" ]; then
  echo "[ERROR] Could not find game_scarlett_master.exe inside: $SOURCE_DIR" >&2
  echo "        Make sure your console dump is extracted (not a raw .xvd image)." >&2
  exit 1
fi

echo "[prepare-dump] Detected dump root: $DUMP_ROOT"
validate_dump "$DUMP_ROOT"

mkdir -p "$STATE"

case "$MODE" in
  external)
    echo "[prepare-dump] Using external dump directly (zero copy)."
    update_run_conf_game "$DUMP_ROOT"
    ;;

  internal)
    dest="$STATE/game"
    mkdir -p "$dest"
    need_bytes=$(du -sbL "$DUMP_ROOT" | awk '{print $1}')
    exist_bytes=$(du -sb "$dest" 2>/dev/null | awk '{print $1}' || echo 0)
    delta_bytes=$(( need_bytes > exist_bytes ? need_bytes - exist_bytes : 0 ))
    avail_bytes=$(df -B1 "$dest" | awk 'NR==2 {print $4}')
    margin_bytes=$((10 * 1024 * 1024 * 1024))
    if (( avail_bytes - delta_bytes < margin_bytes )); then
      echo "[ERROR] Not enough free space on internal NVMe for a full copy (~$((need_bytes/1073741824)) GiB + 10 GiB margin)." >&2
      echo "        Use --mode hybrid or --mode external instead." >&2
      exit 1
    fi
    echo "[prepare-dump] Copying dump to $dest (resumable, preserving integrity)..."
    if command -v rsync >/dev/null 2>&1; then
      rsync -aL --info=progress2 --partial "$DUMP_ROOT/" "$dest/"
    else
      cp -aL "$DUMP_ROOT/." "$dest/"
    fi
    sync
    validate_dump "$dest"
    update_run_conf_game "$dest"
    echo "[OK] Dump is now 100% standalone on internal NVMe: $dest"
    ;;

  hybrid)
    dest="$STATE/game"
    mkdir -p "$dest"
    thresh_bytes=$((HYBRID_THRESHOLD_MB * 1024 * 1024))
    echo "[prepare-dump] Building hybrid layout in $dest (files < ${HYBRID_THRESHOLD_MB} MiB on NVMe, large .rpf symlinked)..."
    while IFS= read -r -d '' f; do
      rel="${f#"$DUMP_ROOT/"}"
      out_f="$dest/$rel"
      mkdir -p "$(dirname "$out_f")"
      sz=$(stat -Lc '%s' "$f")
      if (( sz >= thresh_bytes )) && [[ "$f" == *.rpf ]]; then
        ln -sfn "$(readlink -f "$f")" "$out_f"
      else
        if [ ! -f "$out_f" ] || [ -L "$out_f" ] || (( $(stat -c '%s' "$out_f" 2>/dev/null || echo 0) != sz )); then
          rm -f "$out_f"
          cp -f "$f" "$out_f"
        fi
      fi
    done < <(find "$DUMP_ROOT" \( -type f -o -type l \) -print0)
    sync
    validate_dump "$dest"
    update_run_conf_game "$dest"
    echo "[OK] Hybrid layout ready in $dest."
    echo "     Tip: run './scripts/prepare-dump.sh --migrate-hybrid' later to move 100% to internal NVMe."
    ;;

  *)
    echo "[ERROR] Invalid --mode: $MODE (expected: internal, hybrid, or external)" >&2
    exit 1
    ;;
esac
