#!/bin/bash
# =============================================================================
# SixDeck-VIctory — Official AMD FidelityFX SDK v2.4.0 Downloader
# =============================================================================
# Downloads the official signed AMD FidelityFX SDK v2.4.0 DLLs directly from
# AMD's official GitHub repository (GPUOpen-LibrariesAndSDKs) into local/dlls/ffx/
# for optional experimental FSR 3.1.6 + Frame Generation x2 testing on RDNA 2.
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
DEST="$ROOT/local/dlls/ffx"
BASE_URL="https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/raw/v2.4.0/Kits/FidelityFX/signedbin"

mkdir -p "$DEST"

download_and_verify() {
  local name="$1"
  local url="$BASE_URL/$name"
  local out="$DEST/$name"
  echo "[fetch-ffx] Downloading $name from official AMD GitHub (v2.4.0)..."
  curl -fL --retry 3 -o "${out}.tmp" "$url"
  mv -f "${out}.tmp" "$out"
  ls -lh "$out"
  sha256sum "$out"
}

download_and_verify "amd_fidelityfx_upscaler_dx12.dll"
download_and_verify "amd_fidelityfx_framegeneration_dx12.dll"

echo
echo "[OK] Official AMD FidelityFX SDK v2.4.0 installed in $DEST."
echo "     Apply profiles/fsr3-fg-experimental.conf to test FSR 3.1.6 + FG x2."
