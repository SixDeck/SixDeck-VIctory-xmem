#!/bin/bash
# Assemble un bundle userspace autonome dans local/ à partir des artefacts
# compilés dans deps/ et target/.
#
# Le contenu de local/ (bin/, lib/, vulkan/icd.d/, dlls/) est entièrement isolé
# du système SteamOS et chargé dynamiquement via VK_DRIVER_FILES / VK_ICD_FILENAMES
# et LD_LIBRARY_PATH par run-steamdeck.sh.
set -euo pipefail

root=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
deps=$root/deps
out=$root/local
PROFILE="${PROFILE:-release}"

while (( $# > 0 )); do
  case "$1" in
    --profile) PROFILE=$2; shift 2;;
    --out) out=$2; shift 2;;
    -h|--help)
      echo "Usage: scripts/package-local.sh [--profile release|diag] [--out DIR]"
      exit 0;;
    *) echo "Option inconnue : $1" >&2; exit 1;;
  esac
done

mkdir -p "$out/bin" "$out/lib" "$out/vulkan/icd.d" "$out/dlls/dxc" "$out/config"

# 1. Binaire Rust victory.exe
exe="$root/target/x86_64-pc-windows-msvc/$PROFILE/victory.exe"
if [ ! -f "$exe" ]; then
  echo "Erreur : binaire introuvable à $exe (lancez le build d'abord)." >&2
  exit 1
fi
install -m 755 "$exe" "$out/bin/victory.exe"

# 2. Pilote Mesa/RADV patché (libvulkan_radeon.so)
radv_so=""
for cand in \
  "$deps/mesa-inst/lib/libvulkan_radeon.so" \
  "$deps/mesa-inst/lib64/libvulkan_radeon.so" \
  "$deps/mesa-inst/lib/x86_64-linux-gnu/libvulkan_radeon.so"; do
  if [ -f "$cand" ]; then
    radv_so=$cand
    break
  fi
done
if [ -z "$radv_so" ]; then
  echo "Erreur : libvulkan_radeon.so introuvable sous $deps/mesa-inst." >&2
  exit 1
fi
install -m 755 "$radv_so" "$out/lib/libvulkan_radeon.so"

# 3. Bibliothèques dynamiques non-système requises par RADV (ex: libdrm >= 2.4.133,
# libwayland-client >= 1.24 pour wl_fixes_interface utilisé par Mesa 26.3.1).
# On embarque libdrm / libdrm_amdgpu / libelf / libzstd / libexpat / libwayland-client
# pour ne pas dépendre des versions plus anciennes présentes sur le rootfs immuable SteamOS.
# On exclut STRICTEMENT glibc, libstdc++, libgcc_s et libX11/libxcb afin de préserver
# la compatibilité ABI avec l'hôte. (libwayland-client est une pure lib C protocole filaire,
# 100 % rétrocompatible avec Gamescope/KWin sur SteamOS.)
bundle_libs=(
  "libdrm.so.2"
  "libdrm_amdgpu.so.1"
  "libelf.so.1"
  "libzstd.so.1"
  "libexpat.so.1"
  "libwayland-client.so.0"
)
for soname in "${bundle_libs[@]}"; do
  src=$(ldd "$out/lib/libvulkan_radeon.so" 2>/dev/null | awk -v s="$soname" '$1 == s && $3 ~ /^\// {print $3; exit}')
  if [ -n "$src" ] && [ -f "$src" ]; then
    cp -L "$src" "$out/lib/$soname"
    chmod 755 "$out/lib/$soname"
  fi
done

# Configure RPATH=$ORIGIN (--force-rpath => DT_RPATH prioritaire sur le système)
# sur libvulkan_radeon.so et les libs embarquées afin que libdrm_amdgpu / libdrm
# locales soient toujours résolues en priorité.
if command -v patchelf >/dev/null 2>&1; then
  patchelf --force-rpath --set-rpath '$ORIGIN' "$out/lib/libvulkan_radeon.so" || true
  for soname in "${bundle_libs[@]}"; do
    if [ -f "$out/lib/$soname" ]; then
      patchelf --force-rpath --set-rpath '$ORIGIN' "$out/lib/$soname" || true
    fi
  done
fi

# 4. Manifeste ICD Vulkan pointant vers le pilote isolé dans local/lib/
# Note : run-steamdeck.sh régénère ce chemin au lancement si le dossier est déplacé.
cat > "$out/vulkan/icd.d/radeon_icd.x86_64.json" <<EOF
{
    "ICD": {
        "api_version": "1.4.341",
        "library_arch": "64",
        "library_path": "$out/lib/libvulkan_radeon.so"
    },
    "file_format_version": "1.0.0"
}
EOF

# 5. DLLs vkd3d-proton patchées, DXVK dxgi, d3dcompiler_47, DXC
if [ -f "$deps/vkd3d/build/libs/d3d12/d3d12.dll" ]; then
  if command -v x86_64-w64-mingw32-strip >/dev/null 2>&1; then
    x86_64-w64-mingw32-strip -o "$out/dlls/d3d12.dll" "$deps/vkd3d/build/libs/d3d12/d3d12.dll"
    x86_64-w64-mingw32-strip -o "$out/dlls/d3d12core.dll" "$deps/vkd3d/build/libs/d3d12core/d3d12core.dll"
  else
    install -m 644 "$deps/vkd3d/build/libs/d3d12/d3d12.dll" "$out/dlls/d3d12.dll"
    install -m 644 "$deps/vkd3d/build/libs/d3d12core/d3d12core.dll" "$out/dlls/d3d12core.dll"
  fi
else
  echo "Erreur : DLLs vkd3d-proton introuvables sous $deps/vkd3d/build." >&2
  exit 1
fi

for f in "$deps/dxgi.dll" "$deps/d3dcompiler_47.dll"; do
  [ -f "$f" ] || { echo "Erreur : $f introuvable." >&2; exit 1; }
  install -m 644 "$f" "$out/dlls/"
done

for f in "$deps/dxc/dxcompiler.dll" "$deps/dxc/dxil.dll"; do
  [ -f "$f" ] || { echo "Erreur : $f introuvable." >&2; exit 1; }
  install -m 644 "$f" "$out/dlls/dxc/"
done

# 6. Wineserver patché optionnel (si compilé pour un Wine vanilla hors Proton)
if [ -x "$deps/wineserver/server/wineserver" ]; then
  install -m 755 "$deps/wineserver/server/wineserver" "$out/bin/wineserver"
  [ -f "$deps/wineserver/version" ] && install -m 644 "$deps/wineserver/version" "$out/bin/wineserver.version"
fi

# 7. Configuration auxiliaire (native-compute.txt si présent)
if [ -f "$root/config/native-compute.txt" ]; then
  install -m 644 "$root/config/native-compute.txt" "$out/config/native-compute.txt"
fi

# 8. Audit ABI ELF (refus strict de GLIBC_ABI_GNU2_TLS incompatible SteamOS 3 glibc 2.41)
gnu2_tls_bad=""
for so_check in "$out/lib/libvulkan_radeon.so" "$out/lib"/*.so*; do
  [ -f "$so_check" ] || continue
  elf_ver_dump=""
  if command -v readelf >/dev/null 2>&1; then
    elf_ver_dump=$(readelf -V "$so_check" 2>/dev/null || true)
  else
    elf_ver_dump=$(objdump -p "$so_check" 2>/dev/null || true)
  fi
  if printf '%s\n' "$elf_ver_dump" | grep -F 'GLIBC_ABI_GNU2_TLS' >/dev/null; then
    gnu2_tls_bad="$so_check"
    break
  fi
done
if [ -n "$gnu2_tls_bad" ]; then
  echo "Erreur : $gnu2_tls_bad exige encore GLIBC_ABI_GNU2_TLS (incompatible avec SteamOS glibc 2.41) !" >&2
  echo "         Supprimez deps/mesa/build et recompilez Mesa avec MESA_COMPAT_TLS=1." >&2
  exit 1
fi

# 9. Manifeste d'audit du bundle (versions, glibc min requise, SHA-256)
min_glibc=$(objdump -T "$out/lib/libvulkan_radeon.so" 2>/dev/null \
  | grep -oE 'GLIBC_[0-9]+\.[0-9]+' | sort -Vu | tail -n1 || echo "inconnue")
mesa_rev=$(git -C "$deps/mesa" describe --tags --always 2>/dev/null || echo "inconnue")
vkd3d_rev=$(git -C "$deps/vkd3d" rev-parse --short HEAD 2>/dev/null || echo "inconnue")
victory_rev=$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo "inconnue")

{
  echo "# VIctory-xmem Steam Deck Userspace Bundle Manifest"
  echo "built_at_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "profile=$PROFILE"
  echo "victory_rev=$victory_rev"
  echo "mesa_rev=$mesa_rev"
  echo "vkd3d_rev=$vkd3d_rev"
  echo "radv_min_glibc=$min_glibc"
  echo "radv_gnu2_tls=no"
  echo
  echo "# SHA-256"
  (cd "$out" && sha256sum \
    bin/victory.exe \
    lib/libvulkan_radeon.so \
    dlls/d3d12.dll \
    dlls/d3d12core.dll \
    dlls/dxgi.dll \
    dlls/d3dcompiler_47.dll \
    dlls/dxc/dxcompiler.dll \
    dlls/dxc/dxil.dll)
} > "$out/BUNDLE_MANIFEST.txt"

echo "[package-local] Bundle autonome assemblé dans $out"
echo "[package-local] glibc minimale requise par libvulkan_radeon.so : $min_glibc (GLIBC_ABI_GNU2_TLS : absent [OK])"
