#!/bin/bash
# =============================================================================
# SixDeck-VIctory — 1-Click Steam Deck Installer (Zenity GUI + CLI Fallback)
# =============================================================================
# Walks Steam Deck users through:
#   1. Verifying the prebuilt userspace runtime bundle (local/)
#   2. Selecting & preparing their own console dump (internal / hybrid / external)
#   3. Choosing a calibrated performance profile
#   4. Applying reversible SteamOS memory tweaks (GTT 12 GiB + 16 GiB NVMe swap)
#   5. Adding SixDeck-VIctory as a Non-Steam game in Gaming Mode
#   6. Optional 1-click offline shader/pipeline pre-warm (or personal cache import)
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
STATE="$ROOT/local"
USE_GUI=0
if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v zenity >/dev/null 2>&1 && [ "${SIXDECK_CLI:-0}" != 1 ]; then
  USE_GUI=1
fi

info_box() {
  if (( USE_GUI == 1 )); then
    zenity --info --title="SixDeck-VIctory" --width=540 --text="$1" 2>/dev/null || true
  else
    printf '\n[INFO] %s\n' "$1"
  fi
}

err_box() {
  if (( USE_GUI == 1 )); then
    zenity --error --title="SixDeck-VIctory — Error" --width=540 --text="$1" 2>/dev/null || true
  else
    printf '\n[ERROR] %s\n' "$1" >&2
  fi
}

ask_yesno() {
  local prompt="$1"
  if (( USE_GUI == 1 )); then
    zenity --question --title="SixDeck-VIctory" --width=540 --text="$prompt" 2>/dev/null
  else
    local ans=""
    read -r -p "$prompt [y/N]: " ans
    [[ "$ans" =~ ^[Yy] ]]
  fi
}

run_in_terminal() {
  local title="$1"; shift
  if (( USE_GUI == 1 )); then
    if command -v konsole >/dev/null 2>&1; then
      konsole --hold -p tabtitle="$title" -e bash -c "$*; echo; echo 'Press Enter or close this window to continue...'; read -r _"
      return $?
    fi
  fi
  bash -c "$*"
}

chmod +x "$ROOT/run-steamdeck.sh" "$ROOT/scripts/"*.sh 2>/dev/null || true

# -----------------------------------------------------------------------------
# 0. Welcome & Runtime Verification
# -----------------------------------------------------------------------------
info_box "Welcome to SixDeck-VIctory Setup!

This wizard configures SixDeck-VIctory 100% in userspace on SteamOS 3 (steamos-readonly stays ENABLED; pacman is never used).

You will need your own legally obtained console dump (game_scarlett_master.exe + shaders.rpf) and Proton Experimental installed in Steam."

if [ ! -f "$STATE/bin/victory.exe" ] || [ ! -f "$STATE/lib/libvulkan_radeon.so" ]; then
  if ask_yesno "Prebuilt runtime bundle not found in local/.

Did you clone the source repo instead of downloading the Release archive?
Would you like to build the runtime from source via Podman/Distrobox now (~25 min)?"; then
    run_in_terminal "SixDeck-VIctory Build" "'$ROOT/scripts/build-container.sh' --profile release"
  else
    err_box "Please download the prebuilt SixDeck-VIctory Release tarball from GitHub Releases and extract it into:
$ROOT"
    exit 1
  fi
fi

# -----------------------------------------------------------------------------
# 1. Locate & Prepare User's Dump
# -----------------------------------------------------------------------------
DUMP_SRC=""
if (( USE_GUI == 1 )); then
  DUMP_SRC=$(zenity --file-selection --directory \
    --title="Select your console dump folder (contains game_scarlett_master.exe)" \
    --filename="/run/media/deck/" 2>/dev/null || true)
else
  read -r -p "Enter full path to your console dump folder: " DUMP_SRC
fi

if [ -z "$DUMP_SRC" ]; then
  err_box "No dump folder selected. Setup cancelled."
  exit 1
fi

DUMP_MODE="internal"
if (( USE_GUI == 1 )); then
  DUMP_MODE=$(zenity --list --radiolist --title="Choose Dump Storage Mode" --width=640 --height=280 \
    --text="How should SixDeck-VIctory store your dump?" \
    --column="Pick" --column="Mode" --column="Description" \
    TRUE  "internal" "100% Internal NVMe (Recommended — standalone, no USB needed later)" \
    FALSE "hybrid"   "Hybrid (Hot files on NVMe + large .rpf symlinked from USB/microSD)" \
    FALSE "external" "Direct External Path (Zero copy — reads directly from chosen drive)" \
    2>/dev/null || echo "")
else
  echo "Choose storage mode: [1] internal (recommended)  [2] hybrid  [3] external"
  read -r -p "Selection [1]: " m
  case "${m:-1}" in
    1) DUMP_MODE="internal";;
    2) DUMP_MODE="hybrid";;
    3) DUMP_MODE="external";;
    *) DUMP_MODE="internal";;
  esac
fi

if [ -z "$DUMP_MODE" ]; then
  err_box "No storage mode selected. Setup cancelled."
  exit 1
fi

run_in_terminal "SixDeck-VIctory — Preparing Dump" \
  "'$ROOT/scripts/prepare-dump.sh' --source '$DUMP_SRC' --mode '$DUMP_MODE'"

# -----------------------------------------------------------------------------
# 2. Select Calibrated Profile
# -----------------------------------------------------------------------------
PROFILE="balanced"
if (( USE_GUI == 1 )); then
  PROFILE=$(zenity --list --radiolist --title="Select Performance Profile" --width=680 --height=300 \
    --text="Pick a calibrated Steam Deck profile (changeable anytime in run.conf or via F1 menu):" \
    --column="Pick" --column="Profile" --column="Details" \
    TRUE  "balanced"             "Recommended: Blue sky, 512px textures, 640x360 -> 720p (~9-11 FPS native)" \
    FALSE "quality"              "Quality: Sharper 768x432 -> 720p, 512px textures (~8-9.5 FPS native)" \
    FALSE "low-ram-1g"           "Low-RAM: Stock BIOS UMA 1G safe preset (256px textures, 768 MiB pool)" \
    FALSE "fsr3-fg-experimental" "Experimental: AMD FSR 3.1.6 + FG x2 (downloads AMD SDK; black sky caveat)" \
    2>/dev/null || echo "balanced")
fi

if [ -f "$ROOT/profiles/${PROFILE}.conf" ]; then
  # Merge profile into run.conf while preserving GAME=
  game_line=$(grep '^GAME=' "$ROOT/run.conf" 2>/dev/null || true)
  {
    [ -n "$game_line" ] && printf '%s\n\n' "$game_line"
    cat "$ROOT/profiles/${PROFILE}.conf"
  } > "$ROOT/run.conf"
  echo "[install] Applied profile: $PROFILE"
fi

if [ "$PROFILE" = "fsr3-fg-experimental" ]; then
  run_in_terminal "Download AMD FidelityFX SDK v2.4.0" "'$ROOT/scripts/fetch-fidelityfx-sdk.sh'"
fi

# -----------------------------------------------------------------------------
# 3. Initialize Wine/Proton Prefix & Check Runtime
# -----------------------------------------------------------------------------
run_in_terminal "SixDeck-VIctory — Prefix & Check" \
  "'$ROOT/run-steamdeck.sh' prefix && '$ROOT/run-steamdeck.sh' check"

# -----------------------------------------------------------------------------
# 4. Reversible SteamOS Memory Tweaks (GTT 12 GiB + 16 GiB NVMe Swap)
# -----------------------------------------------------------------------------
if ask_yesno "Configure SteamOS 12 GiB GTT + 16 GiB NVMe Swapfile (Highly Recommended)?

- Expands GPU GTT from 8 GiB -> 12 GiB (16 GiB total with BIOS UMA 4G).
- Adds a 16 GiB NVMe swapfile (pri=200) ahead of ZRAM to free ~1.5 GiB RAM.
- NEVER disables steamos-readonly; creates .bak-sixdeck backups (100% reversible)."; then
  run_in_terminal "SixDeck-VIctory — SteamOS Memory Setup" \
    "'$ROOT/scripts/setup-steamos-memory.sh'"
fi

# -----------------------------------------------------------------------------
# 5. Add to Steam Gaming Mode
# -----------------------------------------------------------------------------
if command -v steamos-add-to-steam >/dev/null 2>&1; then
  steamos-add-to-steam "$ROOT/scripts/victory-gamemode.sh" 2>/dev/null || true
fi
if [ -x "$ROOT/scripts/install-steam-assets.sh" ]; then
  "$ROOT/scripts/install-steam-assets.sh" 2>/dev/null || true
fi

# -----------------------------------------------------------------------------
# 6. Optional Pipeline Pre-Warm or Personal Cache Import
# -----------------------------------------------------------------------------
WARM_CHOICE="skip"
if (( USE_GUI == 1 )); then
  WARM_CHOICE=$(zenity --list --radiolist --title="Shaders & Pipelines" --width=680 --height=280 \
    --text="Pre-compiling pipelines eliminates in-game shader stutter:" \
    --column="Pick" --column="Action" --column="Description" \
    TRUE  "quick"  "Quick Pre-Warm (~2-4 min): Extract shaders + compile 4,000 entry pipelines" \
    FALSE "full"   "Full Pre-Warm (Plug into power): Compile ALL pipelines (0 live stutter)" \
    FALSE "import" "Import Personal Cache (.tar.zst): Restore your own backed-up pipeline cache" \
    FALSE "skip"   "Skip for now (compile on the fly; you can run warm-pipelines.sh anytime)" \
    2>/dev/null || echo "skip")
fi

case "$WARM_CHOICE" in
  quick)
    run_in_terminal "SixDeck-VIctory — Quick Pre-Warm" "'$ROOT/scripts/warm-pipelines.sh' --quick"
    ;;
  full)
    run_in_terminal "SixDeck-VIctory — Full Pre-Warm" "'$ROOT/scripts/warm-pipelines.sh' --full"
    ;;
  import)
    if (( USE_GUI == 1 )); then
      arc=$(zenity --file-selection --title="Select your personal cache backup (.tar.zst)" 2>/dev/null || true)
    else
      read -r -p "Path to .tar.zst cache archive: " arc
    fi
    if [ -n "${arc:-}" ] && [ -f "$arc" ]; then
      run_in_terminal "SixDeck-VIctory — Import Cache" "'$ROOT/scripts/cache-backup.sh' import '$arc'"
    fi
    ;;
esac

# -----------------------------------------------------------------------------
# 7. Done!
# -----------------------------------------------------------------------------
info_box "SixDeck-VIctory installation complete!

Next steps:
1. If you haven't yet, set BIOS UMA Frame Buffer Size to 4G (Hold Vol+ and Power -> Setup Utility -> Advanced -> UMA Frame Buffer Size -> 4G).
2. Reboot once if you enabled the 12 GiB GTT kernel tweak.
3. Switch to Gaming Mode and launch SixDeck-VIctory from Non-Steam Games!

In-game hotkeys: F1 = Settings Menu | F3 = Toggle HUD | Shift+F3 = Cycle HUD mode."
