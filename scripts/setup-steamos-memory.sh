#!/bin/bash
# =============================================================================
# SixDeck-VIctory — Safe & Reversible SteamOS Memory Setup
# =============================================================================
# Configures two critical 16 GiB UMA improvements on SteamOS 3:
#   1. Kernel GTT 12 GiB (amdgpu.gttsize=12288 ttm.pages_limit=3145728) via
#      /etc/default/grub + update-grub -> expands total GPU memory to 16 GiB
#      (4 GiB BIOS VRAM + 12 GiB GTT).
#   2. Persistent 16 GiB NVMe Swapfile (priority 200 > ZRAM priority 100) in
#      /etc/fstab -> keeps physical RAM free instead of letting ZRAM consume
#      ~1.5 GiB of LPDDR5 RAM.
#
# Safety guarantees:
#   - NEVER disables steamos-readonly and NEVER runs pacman.
#   - Creates .bak-sixdeck backups of /etc/default/grub and /etc/fstab before
#     any modification (restored automatically by scripts/uninstall-sixdeck.sh).
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
SWAPFILE="${SWAPFILE:-$ROOT/local/swapfile}"
SWAP_SIZE_MIB="${SWAP_SIZE_MIB:-16384}"   # 16 GiB
APPLY_GTT=1
APPLY_SWAP=1

while (( $# > 0 )); do
  case "$1" in
    --skip-gtt) APPLY_GTT=0; shift;;
    --skip-swap) APPLY_SWAP=0; shift;;
    --swap-mb) SWAP_SIZE_MIB=$2; shift 2;;
    -h|--help)
      echo "Usage: scripts/setup-steamos-memory.sh [--skip-gtt] [--skip-swap] [--swap-mb 16384]"
      exit 0;;
    *) echo "Unknown option: $1" >&2; exit 1;;
  esac
done

echo "==================================================================="
echo "  SixDeck-VIctory — SteamOS Memory Setup (GTT 12 GiB + 16 GiB Swap)"
echo "==================================================================="
echo "Guarantees: steamos-readonly stays ENABLED; zero pacman; full .bak backups."
echo

# Check if user password is set (required for sudo on stock SteamOS)
pw_status=$(passwd -S "$USER" 2>/dev/null | awk '{print $2}' || echo "")
if [ "$pw_status" = "NP" ] || [ "$pw_status" = "L" ]; then
  echo "[INFO] No password is set for user '$USER' yet (required once for sudo)."
  echo "       Open the virtual keyboard (STEAM + X) and set a password now:"
  passwd
fi

sudo -v
REBOOT_NEEDED=0

# -----------------------------------------------------------------------------
# 1. Kernel GTT 12 GiB in /etc/default/grub
# -----------------------------------------------------------------------------
if (( APPLY_GTT == 1 )); then
  GRUB_FILE="/etc/default/grub"
  if [ -f "$GRUB_FILE" ]; then
    if grep -q 'amdgpu.gttsize=12288' "$GRUB_FILE" && grep -q 'ttm.pages_limit=3145728' "$GRUB_FILE"; then
      echo "[OK] Kernel GTT 12 GiB parameters already present in $GRUB_FILE."
    else
      if [ ! -f "${GRUB_FILE}.bak-sixdeck" ]; then
        sudo cp -a "$GRUB_FILE" "${GRUB_FILE}.bak-sixdeck"
        echo "[BACKUP] Saved ${GRUB_FILE}.bak-sixdeck"
      fi
      # Remove any older gttsize / ttm.pages_limit values before adding ours
      sudo python3 - "$GRUB_FILE" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()
def patch_line(m):
    val = m.group(1)
    val = re.sub(r'\bamdgpu\.gttsize=\S+', '', val)
    val = re.sub(r'\bttm\.pages_limit=\S+', '', val)
    val = re.sub(r'\s+', ' ', val).strip()
    val = (val + " amdgpu.gttsize=12288 ttm.pages_limit=3145728").strip()
    return f'GRUB_CMDLINE_LINUX_DEFAULT="{val}"'
new_text, n = re.subn(r'^GRUB_CMDLINE_LINUX_DEFAULT="([^"]*)"', patch_line, text, count=1, flags=re.M)
if n != 1:
    sys.stderr.write("ERROR: Could not locate GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub\n")
    sys.exit(1)
open(path, "w", encoding="utf-8").write(new_text)
PY
      echo "[1/2] Updating GRUB bootloader..."
      if command -v update-grub >/dev/null 2>&1; then
        sudo update-grub
      elif command -v grub-mkconfig >/dev/null 2>&1; then
        sudo grub-mkconfig -o /boot/grub/grub.cfg
      else
        echo "[WARN] Neither update-grub nor grub-mkconfig found; check your bootloader." >&2
      fi
      REBOOT_NEEDED=1
      echo "[OK] GTT 12 GiB configured (takes effect after reboot)."
    fi
  else
    echo "[WARN] $GRUB_FILE not found; skipping GTT setup."
  fi
fi

# -----------------------------------------------------------------------------
# 2. Persistent 16 GiB NVMe Swapfile (priority 200 > ZRAM priority 100)
# -----------------------------------------------------------------------------
if (( APPLY_SWAP == 1 )); then
  mkdir -p "$(dirname "$SWAPFILE")"
  need_bytes=$((SWAP_SIZE_MIB * 1024 * 1024))
  exist_bytes=$(stat -c '%s' "$SWAPFILE" 2>/dev/null || echo 0)
  delta_bytes=$(( need_bytes > exist_bytes ? need_bytes - exist_bytes : 0 ))
  avail_bytes=$(df -B1 "$(dirname "$SWAPFILE")" | awk 'NR==2 {print $4}')
  margin_bytes=$((10 * 1024 * 1024 * 1024))

  if (( avail_bytes - delta_bytes < margin_bytes )); then
    echo "[ERROR] Not enough free space on $(dirname "$SWAPFILE") for ${SWAP_SIZE_MIB} MiB swapfile + 10 GiB margin." >&2
    exit 1
  fi

  if swapon --show=NAME --noheadings 2>/dev/null | grep -Fxq "$SWAPFILE"; then
    echo "[OK] Swapfile $SWAPFILE is already active."
  else
    if (( exist_bytes != need_bytes )); then
      echo "[2/2] Creating ${SWAP_SIZE_MIB} MiB NVMe swapfile (~15-25 s, one-time)..."
      sudo rm -f "$SWAPFILE"
      sudo dd if=/dev/zero of="$SWAPFILE" bs=4M count=$((SWAP_SIZE_MIB / 4)) status=progress
      sudo chmod 600 "$SWAPFILE"
      sudo mkswap "$SWAPFILE"
    else
      sudo chmod 600 "$SWAPFILE"
    fi
    sudo swapon -p 200 "$SWAPFILE"
    echo "[OK] Activated $SWAPFILE with priority 200 (ahead of ZRAM)."
  fi

  FSTAB="/etc/fstab"
  if [ -f "$FSTAB" ] && ! grep -Fq "$SWAPFILE" "$FSTAB"; then
    if [ ! -f "${FSTAB}.bak-sixdeck" ]; then
      sudo cp -a "$FSTAB" "${FSTAB}.bak-sixdeck"
      echo "[BACKUP] Saved ${FSTAB}.bak-sixdeck"
    fi
    printf '%s none swap sw,nofail,pri=200 0 0\n' "$SWAPFILE" | sudo tee -a "$FSTAB" >/dev/null
    echo "[OK] Added persistent swap entry to $FSTAB (survives reboots)."
  fi
fi

echo
echo "=== Current Memory & Swap Status ==="
swapon --show || true
free -h || true
if (( REBOOT_NEEDED == 1 )); then
  echo
  echo "[ACTION REQUIRED] Please reboot your Steam Deck once so the 12 GiB GTT kernel limit activates."
fi
