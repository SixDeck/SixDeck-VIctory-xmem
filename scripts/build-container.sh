#!/bin/bash
# Construit VIctory-xmem (Mesa RADV patché, vkd3d-proton patché, DLLs DXC/DXVK,
# binaire victory.exe) à l'intérieur d'un conteneur Arch Linux (Podman, Docker
# ou Distrobox), puis génère un bundle userspace autonome dans local/.
#
# Respecte strictement l'immuabilité de SteamOS 3 : aucune commande pacman ni
# modification du système hôte.
set -euo pipefail

root=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)

ENGINE="${ENGINE:-auto}"
IMAGE="${IMAGE:-victory-xmem-steamdeck-builder:latest}"
DISTROBOX_NAME="${DISTROBOX_NAME:-victory-xmem-builder}"
ARCH_ARCHIVE_DATE="${ARCH_ARCHIVE_DATE:-}"
PROFILE="${PROFILE:-release}"
STEPS="${STEPS:-sdk dlls mesa vkd3d victory}"
BUILD_JOBS="${JOBS:-}"
NO_CACHE="${NO_CACHE:-0}"

usage() {
  cat <<'EOF'
Usage: steamdeck/build-container.sh [options]

Options:
  --engine podman|docker|distrobox|auto   Moteur de conteneur (défaut: auto)
  --archive-date YYYY/MM/DD               Épingle Arch Archive pour aligner glibc sur SteamOS
  --profile release|diag                  Profil Cargo (défaut: release)
  --jobs N                                Parallélisme de compilation (défaut: auto selon RAM)
  --steps "sdk dlls mesa vkd3d victory"   Étapes setup.sh à exécuter dans le conteneur
  --package-only                          Ré-assemble uniquement local/ (sans recompiler, ~3s)
  --no-cache                              Reconstruire l'image sans cache
  -h, --help                              Afficher cette aide

Exemples:
  # Sur Steam Deck (Podman ou Distrobox rootless) ou PC Linux x86_64 :
  ./steamdeck/build-container.sh
  ./steamdeck/build-container.sh --engine distrobox
  ./steamdeck/build-container.sh --engine podman --archive-date 2025/02/01 --jobs 4
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --engine) ENGINE=$2; shift 2;;
    --archive-date) ARCH_ARCHIVE_DATE=$2; shift 2;;
    --profile) PROFILE=$2; shift 2;;
    --jobs) BUILD_JOBS=$2; shift 2;;
    --steps) STEPS=$2; shift 2;;
    --package-only) STEPS=""; shift;;
    --no-cache) NO_CACHE=1; shift;;
    -h|--help) usage; exit 0;;
    *) echo "Option inconnue : $1" >&2; usage >&2; exit 1;;
  esac
done

# Détection automatique du moteur (priorité Podman -> Distrobox -> Docker)
if [ "$ENGINE" = auto ]; then
  if command -v podman >/dev/null 2>&1; then
    ENGINE=podman
  elif command -v distrobox >/dev/null 2>&1; then
    ENGINE=distrobox
  elif command -v docker >/dev/null 2>&1; then
    ENGINE=docker
  else
    cat >&2 <<'EOF'
Aucun moteur de conteneur trouvé (podman, distrobox ou docker).
Sur SteamOS 3 (sans désactiver steamos-readonly) :
  - Installez Distrobox en userspace (~/.local/bin) + Podman statique, ou
  - Compilez le bundle sur un PC Linux x86_64 puis copiez le dossier local/
    et les scripts sur le Steam Deck.
Voir STEAMDECK.md pour les commandes détaillées.
EOF
    exit 1
  fi
fi

# Calibrage prudent du parallélisme sur machine 16 Go (Steam Deck) pour éviter l'OOM
if [ -z "$BUILD_JOBS" ]; then
  total_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 16384)
  cpus=$(nproc 2>/dev/null || echo 4)
  if (( total_mb <= 18432 )); then
    BUILD_JOBS=$(( cpus < 4 ? cpus : 4 ))
  else
    BUILD_JOBS=$cpus
  fi
fi

# Détection informative de la glibc hôte pour alerter en cas de dérive ABI
# Journalisation persistante dans local/run/build-*.log
mkdir -p "$root/local/run"
BUILD_LOG="$root/local/run/build-$(date +%Y%m%d-%H%M%S).log"
ln -sfn "$BUILD_LOG" "$root/local/run/build-last.log"
if [ "${BUILD_LOG_ALREADY_TEE:-0}" != 1 ]; then
  exec > >(tee -a "$BUILD_LOG") 2>&1
fi

log() { printf '[%s] [steamdeck-build] %s\n' "$(date +%H:%M:%S)" "$*"; }

on_build_err() {
  local rc=$? line=$1
  log "[ERREUR] Échec à la ligne $line (code $rc). Journal : $BUILD_LOG"
  local dep_log
  dep_log=$(ls -1t "$root/deps/"*.log 2>/dev/null | head -n1 || true)
  if [ -n "$dep_log" ]; then
    log "[ERREUR] Extrait de $dep_log (35 dernières lignes) :"
    tail -n 35 "$dep_log" | sed 's/^/  | /'
  fi
  exit "$rc"
}
trap 'on_build_err $LINENO' ERR

host_glibc=$(ldd --version 2>/dev/null | head -n1 | grep -oE '[0-9]+\.[0-9]+$' || true)
log "Démarrage : $(date -Iseconds) | Journal : $BUILD_LOG"
log "Moteur : $ENGINE | Profil : $PROFILE | Jobs : $BUILD_JOBS | Étapes : $STEPS | glibc hôte : ${host_glibc:-inconnue}"
if [ -z "$ARCH_ARCHIVE_DATE" ] && [ -n "$host_glibc" ]; then
  log "Conseil : si libvulkan_radeon.so exige une glibc plus récente que $host_glibc sur SteamOS,"
  log "          relancez avec --archive-date YYYY/MM/DD aligné sur la glibc de SteamOS."
fi

run_in_oci() {
  local cli=$1
  local build_args=(build -f "$root/scripts/Containerfile" -t "$IMAGE")
  if [ -n "$ARCH_ARCHIVE_DATE" ]; then
    build_args+=(--build-arg "ARCH_ARCHIVE_DATE=$ARCH_ARCHIVE_DATE")
  fi
  if [ "$NO_CACHE" = 1 ]; then
    build_args+=(--no-cache)
  fi
  build_args+=("$root/steamdeck")

  log "Construction de l'image $IMAGE..."
  "$cli" "${build_args[@]}"

  local mount_opt="$root:/src"
  local userns_args=()
  if [ "$cli" = podman ]; then
    # Préserve l'UID hôte sur les fichiers écrits dans deps/, target/ et local/
    userns_args=(--userns=keep-id)
    mount_opt="$root:/src:Z"
  elif [ "$cli" = docker ]; then
    userns_args=(--user "$(id -u):$(id -g)")
  fi

  # Cache Cargo persistant dans deps/.cargo-cache pour accélérer les rebuilds
  mkdir -p "$root/deps/.cargo-cache"

  local tty_flag=()
  [ -t 0 ] && [ -t 1 ] && tty_flag=(-it)

  log "Compilation des composants ($STEPS) dans le conteneur..."
  "$cli" run --rm "${tty_flag[@]}" \
    "${userns_args[@]}" \
    -v "$mount_opt" \
    -w /src \
    -e HOME=/src/deps/.container-home \
    -e CARGO_HOME=/src/deps/.cargo-cache \
    -e RUSTUP_HOME=/opt/rustup \
    -e NO_SYSTEMD_RUN=1 \
    -e MESA_COMPAT_TLS=1 \
    -e PROFILE="$PROFILE" \
    -e JOBS="$BUILD_JOBS" \
    -e CARGO_BUILD_JOBS="$BUILD_JOBS" \
    -e NINJAFLAGS="-j$BUILD_JOBS" \
    "$IMAGE" \
    bash -euo pipefail -c "
      mkdir -p \"\$HOME\" \"\$CARGO_HOME\"
      git config --global --add safe.directory /src
      for s in $STEPS; do
        printf '[%s] [container] >>> Étape setup.sh : %s\n' \"\$(date +%H:%M:%S)\" \"\$s\"
        ./setup.sh \"\$s\"
        printf '[%s] [container] <<< Étape %s terminée.\n' \"\$(date +%H:%M:%S)\" \"\$s\"
      done
      printf '[%s] [container] >>> Assemblage bundle local/...\n' \"\$(date +%H:%M:%S)\"
      ./scripts/package-local.sh --profile \"$PROFILE\"
    "
}

run_in_distrobox() {
  if ! distrobox list --no-color 2>/dev/null | awk -F'|' '{gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}' | grep -Fx "$DISTROBOX_NAME" >/dev/null; then
    echo "[steamdeck-build] Création de la Distrobox Arch Linux '$DISTROBOX_NAME'..."
    distrobox create --yes --name "$DISTROBOX_NAME" --image docker.io/library/archlinux:base-devel
  fi

  local archive_cmd=""
  if [ -n "$ARCH_ARCHIVE_DATE" ]; then
    archive_cmd="echo 'Server = https://archive.archlinux.org/repos/${ARCH_ARCHIVE_DATE}/\$repo/os/\$arch' | sudo tee /etc/pacman.d/mirrorlist >/dev/null;"
  fi

  echo "[steamdeck-build] Installation des dépendances et compilation dans Distrobox '$DISTROBOX_NAME'..."
  distrobox enter --no-workdir "$DISTROBOX_NAME" -- bash -euo pipefail -c "
    ${archive_cmd}
    sudo pacman -Syu --noconfirm --needed \
      git curl unzip tar xz rsync patchelf \
      python python-pip python-mako python-yaml python-packaging meson ninja \
      pkgconf make flex bison \
      clang lld llvm glslang \
      mingw-w64-gcc wine \
      rustup \
      libdrm libxcb libx11 libxrandr libxshmfence wayland wayland-protocols \
      libelf zstd expat zlib \
      vulkan-tools
    rustup toolchain install 1.98.1 --profile minimal --component rustfmt,clippy
    rustup default 1.98.1
    rustup target add x86_64-pc-windows-msvc
    cd \"$root\"
    if [ -n \"$STEPS\" ]; then
      NO_SYSTEMD_RUN=1 MESA_COMPAT_TLS=1 PROFILE=\"$PROFILE\" JOBS=\"$BUILD_JOBS\" CARGO_BUILD_JOBS=\"$BUILD_JOBS\" \
        ./setup.sh $STEPS
    fi
    ./scripts/package-local.sh --profile \"$PROFILE\"
  "
}

case "$ENGINE" in
  podman|docker) run_in_oci "$ENGINE";;
  distrobox) run_in_distrobox;;
  *) echo "Moteur non supporté : $ENGINE (attendu: podman, docker, distrobox)" >&2; exit 1;;
esac

echo
echo "[steamdeck-build] Terminé ! Bundle autonome disponible dans : $root/local"
echo "[steamdeck-build] Vérification sur SteamOS hôte : ./run-steamdeck.sh check"
