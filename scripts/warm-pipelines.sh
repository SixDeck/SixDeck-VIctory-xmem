#!/bin/bash
# =============================================================================
# SixDeck-VIctory — Offline Shader Extraction & Pipeline Pre-Warmer
# =============================================================================
# Extracts shaders.rpf and compiles native RADV pipelines offline with
# systemd-inhibit (prevents Steam Deck sleep mid-compile).
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
JOBS="${DECK_WARM_JOBS:-4}"
LIMIT="${DECK_WARM_LIMIT:-0}"   # 0 = full warm (all pipelines); e.g. 4000 for quick early-entry warm

while (( $# > 0 )); do
  case "$1" in
    --jobs) JOBS=$2; shift 2;;
    --limit) LIMIT=$2; shift 2;;
    --quick) LIMIT=4000; shift;;
    --full) LIMIT=0; shift;;
    -h|--help)
      echo "Usage: scripts/warm-pipelines.sh [--quick | --full] [--jobs 4] [--limit N]"
      echo "  --quick   Pre-compile top 4,000 early-entry pipelines (~2-4 min)"
      echo "  --full    Pre-compile ALL pipelines (0 live shader stutter in gameplay)"
      exit 0;;
    *) echo "Unknown option: $1" >&2; exit 1;;
  esac
done

export HOME="${HOME:-/home/deck}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

echo "==================================================================="
echo "  SixDeck-VIctory — Offline Shader & Pipeline Pre-Warm"
echo "==================================================================="
echo "Jobs  : $JOBS"
echo "Limit : $([ "$LIMIT" = 0 ] && echo 'ALL (full pre-warm)' || echo "$LIMIT pipelines")"
echo "Plug your Steam Deck into power before running a full pre-warm."
echo

run_warm() {
  echo "[1/2] Ensuring shaders.rpf is extracted & translated..."
  "$ROOT/run-steamdeck.sh" shaders WINE_CPU_TOPOLOGY="8:0,1,2,3,4,5,6,7"
  echo
  echo "[2/2] Pre-compiling native RADV pipelines..."
  "$ROOT/run-steamdeck.sh" warm \
    DECK_WARM_JOBS="$JOBS" \
    DECK_WARM_LIMIT="$LIMIT" \
    WINE_CPU_TOPOLOGY="8:0,1,2,3,4,5,6,7"
}

if command -v systemd-inhibit >/dev/null 2>&1; then
  systemd-inhibit --what=sleep:idle --who="SixDeck-VIctory" --why="Pre-compiling RADV shader pipelines" \
    bash -c "$(declare -f run_warm); ROOT='$ROOT' JOBS='$JOBS' LIMIT='$LIMIT' run_warm"
else
  run_warm
fi

echo
echo "==================================================================="
echo "  PRE-WARM COMPLETE! You can now launch SixDeck-VIctory in Gaming Mode."
echo "==================================================================="
