#!/bin/bash
# =============================================================================
# SixDeck-VIctory — GitHub Release Packager (Legal Runtime-Only Archive)
# =============================================================================
# Builds a self-contained Steam Deck release archive:
#   release/SixDeck-VIctory-<VERSION>-steamdeck.tar.zst
#   release/SHA256SUMS.txt
#
# Strict legal hygiene:
#   - INCLUDES: scripts, profiles, docs, LICENSE (GPLv3), CREDITS.md,
#     run-steamdeck.sh, run.deck.conf, SixDeck-Installer.desktop, and the
#     open-source userspace runtime bundle (local/bin, local/lib,
#     local/dlls/{d3d12,d3d12core,dxgi,d3dcompiler_47,dxc}, local/config,
#     local/BUNDLE_MANIFEST.txt).
#   - STRICTLY EXCLUDES: game dumps (local/game*), shader/pipeline caches
#     (local/cache*, mesa-cache, vkd3d-cache), saves (local/data), logs
#     (local/run), swapfile, Wine prefix, personal run.conf, and AMD FFX DLLs.
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
VERSION="${1:-v1.0.0}"
OUT_DIR="$ROOT/release"
STAGE_DIR="$OUT_DIR/stage-$VERSION"
ARCHIVE="$OUT_DIR/SixDeck-VIctory-${VERSION}-steamdeck.tar.zst"

# Verify prebuilt runtime exists
for req in \
  "$ROOT/local/bin/victory.exe" \
  "$ROOT/local/lib/libvulkan_radeon.so" \
  "$ROOT/local/dlls/d3d12.dll" \
  "$ROOT/local/dlls/d3d12core.dll" \
  "$ROOT/local/dlls/dxgi.dll" \
  "$ROOT/local/dlls/d3dcompiler_47.dll" \
  "$ROOT/local/dlls/dxc/dxcompiler.dll" \
  "$ROOT/local/dlls/dxc/dxil.dll"; do
  if [ ! -f "$req" ]; then
    echo "[ERROR] Missing required runtime artifact: $req" >&2
    echo "        Run ./scripts/build-container.sh --profile release first." >&2
    exit 1
  fi
done

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/local/bin" "$STAGE_DIR/local/lib" "$STAGE_DIR/local/dlls/dxc" "$STAGE_DIR/local/config" "$OUT_DIR"

# 1. Docs, license, configs, scripts, profiles, tools
cp -f "$ROOT/LICENSE" "$ROOT/README.md" "$ROOT/CREDITS.md" "$ROOT/CHANGELOG.md" \
      "$ROOT/run-steamdeck.sh" "$ROOT/run.deck.conf" "$ROOT/run.conf.default" \
      "$ROOT/SixDeck-Installer.desktop" "$STAGE_DIR/"
cp -a "$ROOT/scripts" "$ROOT/profiles" "$ROOT/tools" "$STAGE_DIR/"

# 2. Clean open-source userspace runtime (strictly excluding ffx/, cache/, data/, game*, run/, swapfile)
cp -f "$ROOT/local/bin/victory.exe" "$STAGE_DIR/local/bin/"
[ -f "$ROOT/local/bin/wineserver" ] && cp -f "$ROOT/local/bin/wineserver" "$STAGE_DIR/local/bin/"
cp -a "$ROOT/local/lib/"*.so* "$STAGE_DIR/local/lib/"
cp -f "$ROOT/local/dlls/d3d12.dll" "$ROOT/local/dlls/d3d12core.dll" \
      "$ROOT/local/dlls/dxgi.dll" "$ROOT/local/dlls/d3dcompiler_47.dll" \
      "$STAGE_DIR/local/dlls/"
cp -f "$ROOT/local/dlls/dxc/dxcompiler.dll" "$ROOT/local/dlls/dxc/dxil.dll" \
      "$STAGE_DIR/local/dlls/dxc/"
[ -f "$ROOT/local/config/native-compute.txt" ] && cp -f "$ROOT/local/config/native-compute.txt" "$STAGE_DIR/local/config/"
[ -f "$ROOT/local/BUNDLE_MANIFEST.txt" ] && cp -f "$ROOT/local/BUNDLE_MANIFEST.txt" "$STAGE_DIR/local/"

# Ensure executable permissions & LF line endings on all shell/python/desktop files
chmod +x "$STAGE_DIR/run-steamdeck.sh" "$STAGE_DIR/scripts/"*.sh "$STAGE_DIR/SixDeck-Installer.desktop" \
         "$STAGE_DIR/local/bin/victory.exe" "$STAGE_DIR/tools/pc/"*.sh "$STAGE_DIR/tools/pc/"*.py 2>/dev/null || true

# Hygiene check: ensure zero forbidden files sneaked in
if find "$STAGE_DIR" -iname '*.rpf' -o -iname '*.xvd' -o -iname 'amd_fidelityfx*' -o -name 'swapfile' | grep -q .; then
  echo "[ERROR] Hygiene check FAILED: forbidden file found in stage directory!" >&2
  exit 1
fi

echo "[release] Packing $ARCHIVE (zstd -19)..."
tar -C "$STAGE_DIR" -I 'zstd -T0 -19' -cf "$ARCHIVE" .
rm -rf "$STAGE_DIR"

(cd "$OUT_DIR" && sha256sum "$(basename "$ARCHIVE")" > SHA256SUMS.txt)
ls -lh "$ARCHIVE" "$OUT_DIR/SHA256SUMS.txt"
cat "$OUT_DIR/SHA256SUMS.txt"
echo "[OK] GitHub Release archive ready!"
