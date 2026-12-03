#!/bin/bash
# Script d'exécution VIctory-xmem dédié au Steam Deck (SteamOS 3).
#
# Garanties :
#   - 100 % userspace : ne touche jamais au système immuable SteamOS.
#   - Isolation complète : charge le pilote Mesa/RADV patché, vkd3d-proton et
#     victory.exe depuis local/ via VK_DRIVER_FILES, VK_ICD_FILENAMES et
#     LD_LIBRARY_PATH.
#   - Compatible Gaming Mode (Gamescope / Wayland) et Steam Input : n'utilise
#     pas `unshare -rnm` (qui coupe les sockets XWayland et udev).
set -euo pipefail

root=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
state=$root/local

usage() {
  cat <<'EOF'
Usage: ./run-steamdeck.sh <mode> [VAR=value ...]

Modes :
  check      Vérifie le bundle local/, le chargement RADV patché, Proton,
             l'espace disque et les limites mémoire/GTT du noyau amdgpu.
  prefix     Initialise/met à jour le préfixe Wine/Proton dans local/prefix
             avec les DLLs patchées de local/dlls/.
  shaders    Extrait/traduit shaders.rpf du dump.
  warm       Pré-compile les pipelines connus (parallélisme borné pour 16 Go).
  play       Lance le titre avec le profil Steam Deck (run.deck.conf).

Options par variables (CLI ou dans run.deck.conf / run.conf) :
  GAME=/chemin/vers/dump
  DECK_CACHE_ROOT=/run/media/mmcblk0p1/victory-cache
  PROTON="/home/deck/.local/share/Steam/steamapps/common/Proton - Experimental"
EOF
}

if (( $# < 1 )); then
  usage >&2
  exit 1
fi
mode=$1; shift
case "$mode" in
  check|prefix|shaders|warm|play) ;;
  -h|--help) usage; exit 0;;
  *) echo "Mode inconnu : $mode" >&2; usage >&2; exit 1;;
esac

# -----------------------------------------------------------------------------
# 1. Chargement des profils : run.deck.conf -> run.conf -> menu.conf -> CLI
# -----------------------------------------------------------------------------
# Préserve DECK_CACHE_ROOT et VICTORY_DSTORAGE_LOG si fournis dans l'environnement
# appelant avant de nettoyer les anciennes variables VICTORY_* pour repartir d'un état propre.
env_cache_root="${DECK_CACHE_ROOT:-}"
env_dstorage_log="${VICTORY_DSTORAGE_LOG:-}"
while IFS= read -r k; do
  [ -n "$k" ] && unset "$k"
done < <(env | grep -o '^VICTORY_[A-Z0-9_]*' || true)

if [ -f "$root/run.deck.conf" ]; then
  set -a
  # shellcheck disable=SC1091
  source "$root/run.deck.conf"
  set +a
fi

if [ -f "$root/run.conf" ]; then
  set -a
  # shellcheck disable=SC1091
  source "$root/run.conf"
  set +a
fi

if [ -n "$env_cache_root" ] && [ -z "${DECK_CACHE_ROOT:-}" ]; then
  export DECK_CACHE_ROOT="$env_cache_root"
fi
if [ -n "$env_dstorage_log" ] && [ -z "${VICTORY_DSTORAGE_LOG:-}" ]; then
  export VICTORY_DSTORAGE_LOG="$env_dstorage_log"
fi

if [ -f "$state/menu.conf" ]; then
  while IFS= read -r line; do
    [[ $line =~ ^[A-Za-z0-9_]+=[A-Za-z0-9._/-]+$ ]] && export "$line"
  done < "$state/menu.conf"
fi

for kv in "$@"; do
  case "$kv" in
    *=*) export "$kv";;
  esac
done

# -----------------------------------------------------------------------------
# 2. Résolution isolée du bundle userspace (local/ prioritaire, fallback deps/)
# -----------------------------------------------------------------------------
win() { printf 'Z:%s' "${1//\//\\}"; }

if [ -n "${EXE:-}" ]; then
  exe=$EXE
elif [ -f "$state/bin/victory.exe" ]; then
  exe=$state/bin/victory.exe
elif [ -f "$root/target/x86_64-pc-windows-msvc/release/victory.exe" ]; then
  exe=$root/target/x86_64-pc-windows-msvc/release/victory.exe
else
  exe=$root/target/x86_64-pc-windows-msvc/diag/victory.exe
fi

radv_lib=""
for cand in \
  "$state/lib/libvulkan_radeon.so" \
  "$root/deps/mesa-inst/lib/libvulkan_radeon.so" \
  "$root/deps/mesa-inst/lib64/libvulkan_radeon.so"; do
  if [ -f "$cand" ]; then
    radv_lib=$cand
    break
  fi
done

if [ -d "$state/dlls" ] && [ -f "$state/dlls/d3d12.dll" ]; then
  dll_dir=$state/dlls
  dxc_dir=$state/dlls/dxc
else
  dll_dir=""
  dxc_dir=$root/deps/dxc
fi

# Régénère dynamiquement le manifeste ICD dans local/vulkan/icd.d/ avec le
# chemin absolu courant afin que le bundle reste déplaçable (SSD <-> microSD).
icd_dir="$state/vulkan/icd.d"
icd_file="$icd_dir/radeon_icd.x86_64.json"
if [ -n "$radv_lib" ]; then
  mkdir -p "$icd_dir"
  cat > "$icd_file" <<EOF
{
    "ICD": {
        "api_version": "1.4.341",
        "library_arch": "64",
        "library_path": "$radv_lib"
    },
    "file_format_version": "1.0.0"
}
EOF
fi

# Isolation Vulkan & bibliothèques userspace
export VK_DRIVER_FILES="$icd_file"
export VK_ICD_FILENAMES="$icd_file"
# Évite les couches Steam Fossilize sur un pilote RADV custom hors Steam Runtime
export DISABLE_VK_LAYER_VALVE_steam_fossilize_1=1
export MESA_SHADER_CACHE_MAX_SIZE="${MESA_SHADER_CACHE_MAX_SIZE:-8G}"
export GLIBC_TUNABLES="${GLIBC_TUNABLES:-glibc.pthread.rseq=0}"

# -----------------------------------------------------------------------------
# 3. Auto-détection Proton (SteamOS) ou Wine userspace
# -----------------------------------------------------------------------------
PROTON_DIR=""
if [ -n "${PROTON:-}" ]; then
  if [ ! -x "$PROTON/files/bin/wine" ]; then
    echo "Erreur : Proton introuvable à $PROTON" >&2
    exit 1
  fi
  PROTON_DIR="$PROTON"
elif [ "${USE_SYSTEM_WINE:-0}" != 1 ]; then
  steam_roots=(
    "$HOME/.local/share/Steam"
    "$HOME/.steam/steam"
  )
  for sroot in "${steam_roots[@]}"; do
    for cand in \
      "$sroot/compatibilitytools.d"/GE-Proton* \
      "$sroot/steamapps/common/Proton - Experimental" \
      "$sroot/steamapps/common"/Proton\ 10* \
      "$sroot/steamapps/common"/Proton\ 9* \
      "$sroot/steamapps/common"/Proton*; do
      if [ -x "$cand/files/bin/wine" ]; then
        PROTON_DIR="$cand"
        break 2
      fi
    done
  done
fi

if [ -n "$PROTON_DIR" ]; then
  export PROTON_DIR
  export WINE_BIN="$PROTON_DIR/files/bin/wine"
  export WINESERVER_BIN="${PATCHED_WINESERVER:-$PROTON_DIR/files/bin/wineserver}"
  for libdir in "$PROTON_DIR/files/lib/x86_64-linux-gnu" "$PROTON_DIR/files/lib64" "$PROTON_DIR/files/lib"; do
    if [ -d "$libdir" ]; then
      export LD_LIBRARY_PATH="$libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    fi
  done
else
  export WINE_BIN="$(command -v wine 2>/dev/null || echo wine)"
  if [ -x "$state/bin/wineserver" ] && [ -z "${PATCHED_WINESERVER:-}" ]; then
    export WINESERVER_BIN="$state/bin/wineserver"
  else
    export WINESERVER_BIN="${PATCHED_WINESERVER:-$(command -v wineserver 2>/dev/null || echo wineserver)}"
  fi
fi

# local/lib toujours en tête de LD_LIBRARY_PATH pour garantir la priorité de
# notre libdrm / libdrm_amdgpu / libvulkan_radeon sur celles de Proton/hôte.
if [ -d "$state/lib" ]; then
  export LD_LIBRARY_PATH="$state/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

# -----------------------------------------------------------------------------
# 4. Caches (local/ par défaut, ou déportés sur microSD via DECK_CACHE_ROOT)
# -----------------------------------------------------------------------------
cache_root="${DECK_CACHE_ROOT:-$state}"
export WINEPREFIX="${WINEPREFIX:-$state/prefix}"
export MESA_SHADER_CACHE_DIR="${MESA_SHADER_CACHE_DIR:-$cache_root/mesa-cache}"
export VKD3D_SHADER_CACHE_PATH="${VKD3D_SHADER_CACHE_PATH:-$cache_root/vkd3d-cache}"
victory_cache_dir="$cache_root/cache"
victory_data_dir="$state/data"

mkdir -p "$state/run" "$victory_data_dir" "$victory_cache_dir" "$MESA_SHADER_CACHE_DIR" "$VKD3D_SHADER_CACHE_PATH"

export VICTORY_CACHE_DIR=$(win "$victory_cache_dir")
export VICTORY_DATA_DIR=$(win "$victory_data_dir")
export VICTORY_DXC=$(win "$dxc_dir")
export VICTORY_DXIL=$(win "$dxc_dir/dxil.dll")
export VICTORY_MENU_FILE=$(win "$state/menu.conf")
export VICTORY_MENU_DEFS=$(win "$root/run.conf.default")

# Topologie CPU 4c/8t Zen 2 + Wine sync
export WINE_CPU_TOPOLOGY="${WINE_CPU_TOPOLOGY:-8:0,1,2,3,4,5,6,7}"
export WINEFSYNC="${WINEFSYNC:-1}"
export WINEDLLOVERRIDES='mmdevapi=b;d3d12,d3d12core,dxgi=n;d3dcompiler_47=n,b;winemenubuilder.exe=d'

if [ "${VERBOSE:-0}" != 1 ]; then
  export WINEDEBUG=-all VKD3D_DEBUG=none VKD3D_SHADER_DEBUG=none DXVK_LOG_LEVEL=none
fi

if [ "${DECK_RADV_NOSAM:-0}" = 1 ]; then
  export RADV_PERFTEST="${RADV_PERFTEST:+$RADV_PERFTEST,}nosam"
fi

# Auto-calibrage VRAM/GTT selon le carve-out BIOS Steam Deck (1G vs 4G) :
# - Avec BIOS UMA 4G (>= 3072 Mo) : VICTORY_APU_USE_VRAM=1 décharge ~1,8-2 Go de
#   pools titre hors du GTT noyau (8 Go max) vers la VRAM dédiée, et garde 2 Go de
#   VRAM pour les render targets / textures hôtes.
# - Avec BIOS UMA 1G (< 3072 Mo) : VICTORY_APU_USE_VRAM=0 et budget 1024 Mo.
deck_vram_mb=0
for card_vram in /sys/class/drm/card*/device/mem_info_vram_total; do
  if [ -r "$card_vram" ]; then
    v=$(cat "$card_vram" 2>/dev/null || echo 0)
    v_mb=$((v / 1024 / 1024))
    if (( v_mb > deck_vram_mb )); then deck_vram_mb=$v_mb; fi
  fi
done
if [ -z "${VICTORY_APU_USE_VRAM:-}" ] || [ "${VICTORY_APU_USE_VRAM:-}" = auto ]; then
  if (( deck_vram_mb >= 3072 )); then
    export VICTORY_APU_USE_VRAM=1
  else
    export VICTORY_APU_USE_VRAM=0
  fi
fi
if [ -z "${VICTORY_VRAM_BUDGET_MB:-}" ] || [ "${VICTORY_VRAM_BUDGET_MB:-}" = auto ]; then
  if (( deck_vram_mb >= 3072 )); then
    # En BIOS UMA 4G, le plafond matériel combiné amdgpu est 4 Go VRAM + 8 Go GTT = 12 Go.
    # Budgéter vkd3d à 512 Mo (plancher textures 128 Mo, staging 32 Mo, 1 bloc spare) +
    # VICTORY_MAX_TEX_DIM=256 + VICTORY_APU_VRAM_MB=2048 garde ~1,5 Go sous le plafond 12 Go
    # afin d'éviter `amdgpu_cs_ioctl: Not enough memory for command submission`.
    export VICTORY_VRAM_BUDGET_MB=512
  else
    export VICTORY_VRAM_BUDGET_MB=512
  fi
fi

# AMD FidelityFX SDK (FSR 3.1 + Frame Generation x2 sur RDNA 2, sans FSR4_UPGRADE)
if [ -z "${VICTORY_FIDELITYFX_DIR:-}" ]; then
  if [ -f "$state/dlls/ffx/amd_fidelityfx_upscaler_dx12.dll" ]; then
    export VICTORY_FIDELITYFX_DIR=$(win "$state/dlls/ffx")
  elif [ -f "$root/deps/fsr4/amd_fidelityfx_upscaler_dx12.dll" ]; then
    export VICTORY_FIDELITYFX_DIR=$(win "$root/deps/fsr4")
  fi
fi

# lsfg-vk uniquement sur demande explicite
if [ -n "${LSFGVK_PROFILE:-}" ]; then unset DISABLE_LSFGVK; else export DISABLE_LSFGVK=1; fi
if [ -n "${LSFG_PROCESS:-}" ]; then unset DISABLE_LSFG; else export DISABLE_LSFG=1; fi

if [ "${VICTORY_NATIVE_COMPUTE:-0}" = 1 ] && [ -z "${VICTORY_NATIVE_COMPUTE_ONLY:-}" ]; then
  if [ -f "$state/config/native-compute.txt" ]; then
    export VICTORY_NATIVE_COMPUTE_ONLY=$(win "$state/config/native-compute.txt")
  elif [ -f "$root/config/native-compute.txt" ]; then
    export VICTORY_NATIVE_COMPUTE_ONLY=$(win "$root/config/native-compute.txt")
  fi
fi

# -----------------------------------------------------------------------------
# 5. Sous-commandes : check & prefix
# -----------------------------------------------------------------------------
sync_prefix() {
  local sys="$WINEPREFIX/drive_c/windows/system32"
  if [ ! -x "$WINE_BIN" ] && ! command -v "$WINE_BIN" >/dev/null 2>&1; then
    echo "Erreur : aucun binaire Proton/Wine trouvé. Installez 'Proton - Experimental' dans Steam ou définissez PROTON=..." >&2
    exit 1
  fi
  if [ ! -f "$WINEPREFIX/system.reg" ]; then
    echo "[steamdeck] Initialisation du préfixe Wine dans $WINEPREFIX (runtime: ${PROTON_DIR:-$WINE_BIN})..."
    WINEDLLOVERRIDES='mscoree,mshtml=d;winemenubuilder.exe=d' WINESERVER="$WINESERVER_BIN" "$WINE_BIN" wineboot -u
    "$WINESERVER_BIN" -w || true
  fi
  mkdir -p "$sys"
  if [ -n "$dll_dir" ]; then
    install -m 644 "$dll_dir/d3d12.dll" "$dll_dir/d3d12core.dll" "$dll_dir/dxgi.dll" "$dll_dir/d3dcompiler_47.dll" "$sys/"
  elif [ -f "$root/deps/vkd3d/build/libs/d3d12/d3d12.dll" ]; then
    install -m 644 \
      "$root/deps/vkd3d/build/libs/d3d12/d3d12.dll" \
      "$root/deps/vkd3d/build/libs/d3d12core/d3d12core.dll" \
      "$root/deps/dxgi.dll" \
      "$root/deps/d3dcompiler_47.dll" \
      "$sys/"
  else
    echo "Erreur : DLLs vkd3d-proton introuvables (ni dans local/dlls/ ni dans deps/)." >&2
    exit 1
  fi
}

run_check() {
  local ok=1
  echo "=== Diagnostic VIctory-xmem Steam Deck ==="
  echo "Dépôt           : $root"
  echo "Bundle local    : $state"
  echo "Cache racine    : $cache_root"
  echo "Profil console  : ${CONSOLE:-series-s}"
  echo "Résolution      : ${VICTORY_OUTPUT:-1280x720} (fullscreen=${VICTORY_FULLSCREEN:-1}, res=${VICTORY_FULLSCREEN_RES:-1280x720})"
  echo "Topologie CPU   : $WINE_CPU_TOPOLOGY"
  echo "Runtime Proton  : ${PROTON_DIR:-AUCUN (fallback: $WINE_BIN)}"
  echo

  echo "--- 1. Artefacts du bundle ---"
  for item in "$exe" "$radv_lib" "$icd_file" "$dxc_dir/dxil.dll"; do
    if [ -n "$item" ] && [ -f "$item" ]; then
      echo "  [OK] $item"
    else
      echo "  [MANQUANT] ${item:-non résolu}"
      ok=0
    fi
  done

  echo
  echo "--- 2. Résolution dynamique RADV (ldd -r / glibc / symboles) ---"
  if [ -n "$radv_lib" ] && [ -f "$radv_lib" ]; then
    host_glibc=$(ldd --version 2>/dev/null | head -n1 || true)
    echo "  glibc hôte : $host_glibc"
    ldd_r_out=$(ldd -r "$radv_lib" 2>&1 || true)
    if printf '%s\n' "$ldd_r_out" | grep -E 'not found|GLIBC_|GLIBCXX_|undefined symbol:' >/tmp/victory-ldd-check.$$ 2>/dev/null; then
      echo "  [ALERTE] Problèmes détectés par ldd -r :"
      sed 's/^/    /' /tmp/victory-ldd-check.$$
      ok=0
    else
      echo "  [OK] Toutes les bibliothèques et symboles de libvulkan_radeon.so sont résolus."
    fi
    rm -f /tmp/victory-ldd-check.$$
    printf '%s\n' "$ldd_r_out" | grep -E 'libdrm|libelf|libzstd|libexpat|libwayland-client|libSPIRV-Tools' | sed 's/^/    /' || true
  fi

  echo
  echo "--- 3. Vérification Vulkan (chargement effectif du RADV local) ---"
  echo "  VK_DRIVER_FILES=$VK_DRIVER_FILES"
  echo "  VK_ICD_FILENAMES=$VK_ICD_FILENAMES"
  if command -v vulkaninfo >/dev/null 2>&1; then
    if vk_out=$(vulkaninfo --summary 2>&1); then
      echo "$vk_out" | grep -E 'deviceName|deviceType|driverName|driverInfo|apiVersion' | sed 's/^/    /'
      if echo "$vk_out" | grep -q 'radv'; then
        echo "  [OK] RADV chargé via le manifeste ICD local."
      fi
    else
      echo "  [ERREUR] vulkaninfo a échoué :"
      echo "$vk_out" | tail -n 15 | sed 's/^/    /'
      ok=0
    fi
  else
    echo "  [INFO] vulkaninfo absent sur SteamOS hôte (normal sur rootfs immuable)."
    echo "         Vérifiez le chargement réel au lancement avec : VK_LOADER_DEBUG=driver ./run-steamdeck.sh play"
  fi

  echo
  echo "--- 4. Mémoire & limites noyau amdgpu (VRAM / GTT / RAM / ZRAM) ---"
  awk '/MemTotal|MemAvailable|SwapTotal|SwapFree/{printf "  %-14s : %6d MiB\n", $1, int($2/1024)}' /proc/meminfo
  for card in /sys/class/drm/card*/device; do
    [ -f "$card/vendor" ] || continue
    if [ "$(cat "$card/vendor" 2>/dev/null)" = "0x1002" ]; then
      vram_b=$(cat "$card/mem_info_vram_total" 2>/dev/null || echo 0)
      gtt_b=$(cat "$card/mem_info_gtt_total" 2>/dev/null || echo 0)
      echo "  amdgpu VRAM    : $((vram_b / 1048576)) MiB (carve-out BIOS)"
      echo "  amdgpu GTT max : $((gtt_b / 1048576)) MiB (limite noyau TTM)"
      if (( gtt_b > 0 && (vram_b + gtt_b) < 9000 * 1048576 )); then
        echo "  [NOTE] Total VRAM+GTT = $(((vram_b + gtt_b) / 1048576)) MiB : profil Series S + VICTORY_VRAM_BUDGET_MB=${VICTORY_VRAM_BUDGET_MB:-4096} requis."
      fi
    fi
  done

  echo
  echo "--- 5. Stockage disponible ---"
  df -h "$state" "$cache_root" 2>/dev/null | sed 's/^/  /'

  if (( ok == 0 )); then
    echo
    echo "Diagnostic terminé avec des éléments manquants ou alertes (voir ci-dessus)." >&2
    exit 1
  fi
  echo
  echo "Diagnostic OK."
}

if [ "$mode" = check ]; then
  run_check
  exit 0
fi

if [ "$mode" = prefix ]; then
  sync_prefix
  echo "[steamdeck] Préfixe prêt dans $WINEPREFIX."
  exit 0
fi

# -----------------------------------------------------------------------------
# 6. Validation pré-lancement pour shaders / warm / play
# -----------------------------------------------------------------------------
if [ ! -f "$exe" ] || [ -z "$radv_lib" ] || [ ! -f "$icd_file" ]; then
  echo "Incomplete bundle in $state: extract the GitHub Release archive or run ./scripts/build-container.sh." >&2
  exit 1
fi

if [ ! -d "${GAME:-}" ] || [ ! -f "${GAME:-}/game_scarlett_master.exe" ]; then
  echo "Erreur : GAME non configuré ou game_scarlett_master.exe introuvable." >&2
  echo "Définissez GAME=/chemin/vers/dump dans $root/run.conf ou $root/run.deck.conf." >&2
  exit 1
fi
export VICTORY_GAME_DIR=$(win "$GAME")

# S'assure que le préfixe contient les DLLs vkd3d-proton patchées
if [ ! -f "$WINEPREFIX/system.reg" ] || [ ! -f "$WINEPREFIX/drive_c/windows/system32/d3d12core.dll" ]; then
  sync_prefix
fi

# En mode play, extrait automatiquement shaders.rpf au premier lancement
# (désactivable via DECK_AUTO_SHADERS=0) afin d'éviter une étape manuelle.
if [ "$mode" = play ] && [ "${DECK_AUTO_SHADERS:-1}" = 1 ] && [ -f "$GAME/shaders.rpf" ]; then
  shaders_stamp_file="$victory_cache_dir/.shaders-stamp"
  shaders_sig=$(stat -Lc '%s:%Y' "$GAME/shaders.rpf" 2>/dev/null || echo "present")
  if [ "$(cat "$shaders_stamp_file" 2>/dev/null || true)" != "$shaders_sig" ]; then
    echo "[steamdeck] Premier lancement : extraction/traduction automatique de shaders.rpf..."
    (
      export WINESERVER="$WINESERVER_BIN"
      "$WINE_BIN" "$exe" shaders "$(win "$GAME/shaders.rpf")"
      "$WINESERVER_BIN" -w >/dev/null 2>&1 || true
    )
    echo "$shaders_sig" > "$shaders_stamp_file"
    echo "[steamdeck] Extraction shaders.rpf terminée."
  fi
fi

if [ "${MUTE:-0}" = 1 ] && [ -f "$root/tools/mute.sh" ]; then
  # shellcheck disable=SC1091
  source "$root/tools/mute.sh"
  mute
fi

# -----------------------------------------------------------------------------
# 7. Calcul du budget RAM 16 Go UMA & journalisation
# -----------------------------------------------------------------------------
avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
keep_free="${KEEP_FREE:-1536}"
cap=$((avail - keep_free))
if (( cap < 2048 )); then
  if [ "$mode" != play ]; then
    echo "Mémoire disponible insuffisante : $avail MiB (KEEP_FREE=$keep_free MiB)." >&2
    exit 1
  fi
  cap=2048
fi

if [ ! -f /proc/self/fd/1 ]; then
  log="$state/run/deck-$mode-$(date +%Y%m%d-%H%M%S).log"
  ln -sfn "$log" "$state/run/last.log"
  exec > >(tee "$log") 2>&1
fi

echo "=== VIctory-xmem Steam Deck ($mode) ==="
echo "Runtime  : ${PROTON_DIR:-$WINE_BIN}"
echo "Binaire  : $exe"
echo "RADV ICD : $VK_DRIVER_FILES -> $radv_lib"
echo "Profil   : ${CONSOLE:-series-s} | Output : ${VICTORY_OUTPUT:-1280x720} | RAM cap : ${cap} MiB (avail=${avail} MiB, keep_free=${keep_free} MiB)"
echo "APU UMA  : BIOS VRAM=${deck_vram_mb} MiB | VICTORY_APU_USE_VRAM=${VICTORY_APU_USE_VRAM} | VICTORY_VRAM_BUDGET_MB=${VICTORY_VRAM_BUDGET_MB} MiB"
echo "Caches   : $cache_root"

if [ "$mode" = play ] && (( cap < ${WANT_RAM:-8192} )); then
  echo "Attention : budget RAM estimé ${cap} MiB (< ${WANT_RAM:-8192} MiB). Fermez les applications en arrière-plan."
fi

# -----------------------------------------------------------------------------
# 8. Lancement direct (sans unshare -n pour préserver Gamescope & Steam Input)
# -----------------------------------------------------------------------------
cd "$root"
case "$mode" in
  shaders) args=(shaders "$(win "$GAME/shaders.rpf")");;
  warm)
    args=(warm --used --jobs "${DECK_WARM_JOBS:-3}")
    if [ "${DECK_WARM_LIMIT:-1500}" -gt 0 ] 2>/dev/null; then
      args+=(--limit "${DECK_WARM_LIMIT:-1500}")
    fi
    ;;
  play)    args=(run "$(win "$GAME/game_scarlett_master.exe")" --execute --console "${CONSOLE:-series-s}");;
esac

rm -f "$state/restart"

launch_wine() {
  export WINESERVER="$WINESERVER_BIN"
  trap 'timeout -k 1s 4s "$WINESERVER_BIN" -k >/dev/null 2>&1 || true' EXIT
  "$WINE_BIN" "$exe" "${args[@]}"
}

set +e
if [ "${DECK_USE_CGROUP:-1}" = 1 ] \
   && command -v systemd-run >/dev/null 2>&1 \
   && systemd-run --user --scope --collect -q -- true >/dev/null 2>&1; then
  systemd-run --user --scope --collect -q --unit "victory-deck-$mode-$$" \
    -p "MemoryMax=${cap}M" -p "MemorySwapMax=${DECK_MEMORY_SWAP_MAX:-8G}" -- \
    bash -c 'export WINESERVER="$1"; shift; wine_bin="$1"; shift; trap "timeout -k 1s 4s \"$WINESERVER\" -k >/dev/null 2>&1 || true" EXIT; "$wine_bin" "$@"' \
    _ "$WINESERVER_BIN" "$WINE_BIN" "$exe" "${args[@]}"
  code=$?
else
  launch_wine
  code=$?
fi
set -e

# Gestion propre du redémarrage demandé depuis le menu F1
if [ -f "$state/restart" ]; then
  rm -f "$state/restart"
  echo "Redémarrage avec les paramètres enregistrés par le menu..."
  for _ in $(seq 30); do
    systemctl --user is-active -q "victory-deck-$mode-$$.scope" 2>/dev/null || break
    sleep 1
  done
  sync
  sleep 2
  exec "$0" "$mode" "$@"
fi

exit "$code"
