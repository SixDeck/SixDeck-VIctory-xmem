#!/bin/bash
# =============================================================================
# SixDeck-VIctory — Clean Uninstaller & SteamOS Restore Tool
# =============================================================================
# Safely reverses all SteamOS memory tweaks from .bak-sixdeck backups,
# disables and deletes the NVMe swapfile, and optionally deletes local/ state.
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
SWAPFILE="$ROOT/local/swapfile"
PURGE_LOCAL=0

while (( $# > 0 )); do
  case "$1" in
    --purge-local) PURGE_LOCAL=1; shift;;
    -h|--help)
      echo "Usage: scripts/uninstall-sixdeck.sh [--purge-local]"
      echo "  --purge-local   Also delete local/ (runtime, prefix, caches — NOT your saves unless confirmed)"
      exit 0;;
    *) echo "Unknown option: $1" >&2; exit 1;;
  esac
done

echo "==================================================================="
echo "  SixDeck-VIctory — Clean Uninstaller"
echo "==================================================================="
sudo -v

# 1. Disable and remove swapfile
if swapon --show=NAME --noheadings 2>/dev/null | grep -Fxq "$SWAPFILE"; then
  echo "[1/3] Turning off swapfile $SWAPFILE..."
  sudo swapoff "$SWAPFILE"
fi
if [ -f "$SWAPFILE" ]; then
  sudo rm -f "$SWAPFILE"
  echo "[OK] Removed $SWAPFILE"
fi

# 2. Restore /etc/fstab
if [ -f /etc/fstab.bak-sixdeck ]; then
  echo "[2/3] Restoring /etc/fstab from /etc/fstab.bak-sixdeck..."
  sudo cp -a /etc/fstab.bak-sixdeck /etc/fstab
  sudo rm -f /etc/fstab.bak-sixdeck
elif grep -Fq "$SWAPFILE" /etc/fstab 2>/dev/null; then
  echo "[2/3] Removing swapfile entry from /etc/fstab..."
  sudo grep -Fv "$SWAPFILE" /etc/fstab | sudo tee /etc/fstab.tmp >/dev/null
  sudo mv /etc/fstab.tmp /etc/fstab
else
  echo "[2/3] /etc/fstab already clean."
fi

# 3. Restore /etc/default/grub
if [ -f /etc/default/grub.bak-sixdeck ]; then
  echo "[3/3] Restoring /etc/default/grub from /etc/default/grub.bak-sixdeck..."
  sudo cp -a /etc/default/grub.bak-sixdeck /etc/default/grub
  sudo rm -f /etc/default/grub.bak-sixdeck
  if command -v update-grub >/dev/null 2>&1; then
    sudo update-grub
  elif command -v grub-mkconfig >/dev/null 2>&1; then
    sudo grub-mkconfig -o /boot/grub/grub.cfg
  fi
  echo "[OK] GRUB restored (reboot to revert GTT limit)."
else
  echo "[3/3] No GRUB backup found (nothing to revert)."
fi

if (( PURGE_LOCAL == 1 )); then
  echo "[PURGE] Removing local/bin, local/lib, local/dlls, local/prefix, local/cache, local/run..."
  rm -rf "$ROOT/local/bin" "$ROOT/local/lib" "$ROOT/local/dlls" "$ROOT/local/prefix" "$ROOT/local/cache" "$ROOT/local/mesa-cache" "$ROOT/local/vkd3d-cache" "$ROOT/local/run" "$ROOT/local/vulkan"
  echo "[NOTE] local/data (your saves) and local/game were preserved for safety."
fi

echo
echo "Uninstall complete! Remember to remove the Non-Steam shortcut from Steam if desired."
