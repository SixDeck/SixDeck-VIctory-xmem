#!/bin/bash
# =============================================================================
# SixDeck-VIctory — 1-Click Diagnostic Report Generator (for GitHub Issues)
# =============================================================================
set -u

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
LOG_DIR="$ROOT/local/run"
mkdir -p "$LOG_DIR"
OUT="$LOG_DIR/diagnostic-report.txt"

{
  echo "==================================================================="
  echo "  SixDeck-VIctory Diagnostic Report"
  echo "==================================================================="
  echo "Generated : $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Kernel    : $(uname -srm)"
  echo "SteamOS   : $(grep -E '^(PRETTY_NAME|VERSION_ID|BUILD_ID)=' /etc/os-release 2>/dev/null | tr '\n' ' ')"
  echo "Read-Only : $(steamos-readonly status 2>/dev/null || echo unknown)"
  echo "Host glibc: $(ldd --version 2>/dev/null | head -n1 || echo unknown)"
  echo

  echo "--- Memory, Swap & GPU VRAM/GTT ---"
  awk '/MemTotal|MemAvailable|SwapTotal|SwapFree/{printf "  %-14s %d MiB\n", $1, int($2/1024)}' /proc/meminfo
  swapon --show 2>/dev/null | sed 's/^/  /' || true
  for card in /sys/class/drm/card*/device; do
    [ -f "$card/vendor" ] || continue
    if [ "$(cat "$card/vendor" 2>/dev/null)" = "0x1002" ]; then
      vram_b=$(cat "$card/mem_info_vram_total" 2>/dev/null || echo 0)
      gtt_b=$(cat "$card/mem_info_gtt_total" 2>/dev/null || echo 0)
      echo "  amdgpu VRAM : $((vram_b / 1048576)) MiB (BIOS UMA)"
      echo "  amdgpu GTT  : $((gtt_b / 1048576)) MiB (kernel limit)"
    fi
  done
  echo "  GRUB cmdline: $(cat /proc/cmdline 2>/dev/null)"
  echo

  echo "--- Storage ---"
  df -h "$ROOT" "$ROOT/local" 2>/dev/null | sed 's/^/  /'
  echo

  echo "--- Bundle Verification (run-steamdeck.sh check) ---"
  "$ROOT/run-steamdeck.sh" check 2>&1 || true
  echo

  echo "--- Binary SHA-256 ---"
  [ -f "$ROOT/local/bin/victory.exe" ] && sha256sum "$ROOT/local/bin/victory.exe"
  [ -f "$ROOT/local/lib/libvulkan_radeon.so" ] && sha256sum "$ROOT/local/lib/libvulkan_radeon.so"
  echo

  echo "--- Active Config (run.deck.conf / run.conf / local/menu.conf) ---"
  for cfg in "$ROOT/run.deck.conf" "$ROOT/run.conf" "$ROOT/local/menu.conf"; do
    if [ -f "$cfg" ]; then
      echo "  [$(basename "$cfg")]"
      grep -vE '^[[:space:]]*(#|$)' "$cfg" | sed -E 's|(/home/)[^/]+|\1<user>|g; s/^/    /' || true
    fi
  done
  echo

  echo "--- Last Run Log Tail (50 lines) ---"
  last_log=$(ls -1t "$LOG_DIR"/gamemode-*.log "$LOG_DIR"/deck-play-*.log 2>/dev/null | head -n 1 || true)
  if [ -n "$last_log" ]; then
    echo "  File: $(basename "$last_log")"
    tail -n 50 "$last_log" | sed -E 's|(/home/)[^/]+|\1<user>|g; s/^/  /' || true
  else
    echo "  (No gameplay logs found yet)"
  fi
} > "$OUT"

echo "[OK] Diagnostic report saved to: $OUT"
echo "     Attach this file when opening a GitHub Issue."
