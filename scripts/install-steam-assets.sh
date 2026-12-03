#!/bin/bash
# =============================================================================
# Intègre automatiquement les visuels Steam Deck (Capsule, Header, Hero, Logo)
# pour le jeu non-Steam « VIctory-xmem » dans Steam (Gaming Mode).
# =============================================================================
# Correspondance Steam (~/.local/share/Steam/userdata/<uid>/config/grid/) :
#   - 600x900.png   -> <appid>p.png     (Vignette / Capsule verticale grille 2:3)
#   - 920x430.png   -> <appid>.png      (Bannière / Header 92:43)
#   - 3840x1240.png -> <appid>_hero.png (Hero en haut de la fiche 96:31)
#   - 1280x720.png  -> <appid>_logo.png (Logo transparent 16:9)
# =============================================================================
set -euo pipefail

APP_DIR="${1:-/home/deck/VIctory-xmem}"
ASSETS_SRC="${2:-}"

# Recherche le dossier assets (argument, local/assets, ou SSD externe monté)
if [ -z "$ASSETS_SRC" ] || [ ! -d "$ASSETS_SRC" ]; then
  for cand in \
    "$APP_DIR/local/assets" \
    /run/media/deck/*/VIctory-SteamDeck/assets \
    /run/media/*/VIctory-SteamDeck/assets; do
    if [ -d "$cand" ]; then
      ASSETS_SRC="$cand"
      break
    fi
  done
fi

if [ -z "$ASSETS_SRC" ] || [ ! -d "$ASSETS_SRC" ]; then
  echo "[steam-assets] Aucun dossier assets trouvé — intégration des jaquettes ignorée."
  exit 0
fi

# Copie locale persistante sur ext4 ($APP_DIR/local/assets)
LOCAL_ASSETS="$APP_DIR/local/assets"
mkdir -p "$LOCAL_ASSETS"
if [ "$(readlink -f "$ASSETS_SRC")" != "$(readlink -f "$LOCAL_ASSETS")" ]; then
  for f in 600x900.png 920x430.png 3840x1240.png 1280x720.png 1230x720.svg; do
    if [ -f "$ASSETS_SRC/$f" ]; then
      cp -f "$ASSETS_SRC/$f" "$LOCAL_ASSETS/$f"
    fi
  done
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "[steam-assets] python3 introuvable — impossible de lire l'appid dans shortcuts.vdf."
  exit 0
fi

# Collecte les fichiers shortcuts.vdf réels (dédupliqués si ~/.steam/steam est un lien)
vdf_files=()
declare -A seen_vdf=()
for cand in \
  "$HOME/.local/share/Steam/userdata"/*/config/shortcuts.vdf \
  "$HOME/.steam/steam/userdata"/*/config/shortcuts.vdf; do
  [ -f "$cand" ] || continue
  real=$(readlink -f "$cand" 2>/dev/null || echo "$cand")
  if [ -z "${seen_vdf[$real]:-}" ]; then
    seen_vdf[$real]=1
    vdf_files+=("$real")
  fi
done

if (( ${#vdf_files[@]} == 0 )); then
  echo "[steam-assets] Aucun shortcuts.vdf Steam trouvé (lancez Steam une fois puis relancez)."
  exit 0
fi

python3 - "$LOCAL_ASSETS" "${vdf_files[@]}" <<'PY'
import os
import shutil
import struct
import sys
import zlib


def read_cstring(data: bytes, pos: int):
    end = data.index(b"\x00", pos)
    return data[pos:end], end + 1


def parse_map(data: bytes, pos: int):
    items = []
    n = len(data)
    while pos < n:
        t = data[pos]
        pos += 1
        if t == 0x08:
            return items, pos
        key, pos = read_cstring(data, pos)
        if t == 0x00:
            sub, pos = parse_map(data, pos)
            items.append((t, key, sub))
        elif t == 0x01:
            val, pos = read_cstring(data, pos)
            items.append((t, key, val))
        elif t in (0x02, 0x03, 0x04, 0x06):
            val = data[pos : pos + 4]
            if len(val) != 4:
                raise ValueError(f"truncated 4-byte field for key {key!r}")
            pos += 4
            items.append((t, key, val))
        elif t == 0x07:
            val = data[pos : pos + 8]
            if len(val) != 8:
                raise ValueError(f"truncated 8-byte field for key {key!r}")
            pos += 8
            items.append((t, key, val))
        elif t == 0x05:
            start = pos
            while pos + 1 < n and not (data[pos] == 0 and data[pos + 1] == 0):
                pos += 2
            val = data[start:pos]
            pos += 2
            items.append((t, key, val))
        else:
            raise ValueError(f"unknown binary VDF type 0x{t:02x} at offset {pos - 1}")
    raise ValueError("unexpected EOF inside binary VDF map")


def get_str(entry_items, key_lower: str) -> str:
    for t, k, v in entry_items:
        if t == 0x01 and k.decode("utf-8", "ignore").lower() == key_lower:
            return v.decode("utf-8", "ignore")
    return ""


def get_appid(entry_items) -> int:
    for t, k, v in entry_items:
        if t == 0x02 and k.decode("utf-8", "ignore").lower() == "appid" and len(v) == 4:
            appid = struct.unpack("<I", v)[0]
            if appid != 0:
                return appid
    exe = get_str(entry_items, "exe")
    name = get_str(entry_items, "appname")
    return (zlib.crc32((exe + name).encode("utf-8")) | 0x80000000) & 0xFFFFFFFF


def is_victory(entry_items) -> bool:
    name = get_str(entry_items, "appname").strip().lower()
    exe = get_str(entry_items, "exe").strip().strip('"').lower()
    sdir = get_str(entry_items, "startdir").strip().strip('"').lower()
    if "victory-xmem" in name or name == "victory":
        return True
    if "victory-gamemode.sh" in exe or "victory-xmem" in exe or "victory-xmem" in sdir:
        return True
    return False


assets_dir = sys.argv[1]
vdf_paths = sys.argv[2:]

# Mapping exact des visuels Steam Deck (Gaming Mode)
asset_map = [
    ("600x900.png",   "{appid}p",     "Capsule verticale 600x900 (grille)"),
    ("920x430.png",   "{appid}",      "Bannière / Header 920x430"),
    ("3840x1240.png", "{appid}_hero", "Hero 3840x1240"),
    ("1280x720.png",  "{appid}_logo", "Logo 1280x720"),
]

installed_total = 0

for vdf_path in vdf_paths:
    raw = open(vdf_path, "rb").read()
    if not raw:
        continue
    try:
        root_items, _ = parse_map(raw, 0)
    except Exception as exc:
        print(f"[steam-assets] Ignoré ({vdf_path}) : parse VDF impossible ({exc})")
        continue

    entries = None
    for t, k, v in root_items:
        if t == 0x00 and k.decode("utf-8", "ignore").lower() == "shortcuts":
            entries = v
            break
    if not entries:
        continue

    appids = []
    for t, k, val in entries:
        if t == 0x00 and is_victory(val):
            aid = get_appid(val)
            if aid not in appids:
                appids.append(aid)

    if not appids:
        print(f"[steam-assets] Aucune entrée VIctory-xmem trouvée dans {vdf_path}.")
        continue

    grid_dir = os.path.join(os.path.dirname(vdf_path), "grid")
    os.makedirs(grid_dir, exist_ok=True)

    for aid in appids:
        print(f"[steam-assets] Installation des visuels pour AppID {aid} dans {grid_dir} :")
        for src_name, stem_tpl, label in asset_map:
            src = os.path.join(assets_dir, src_name)
            if not os.path.isfile(src):
                print(f"  [WARN] Absent : {src_name} ({label})")
                continue
            stem = stem_tpl.format(appid=aid)
            # Supprime d'éventuelles anciennes variantes (.jpg/.jpeg/.webp) pour éviter tout conflit Steam
            for old_ext in (".jpg", ".jpeg", ".webp", ".svg"):
                old_p = os.path.join(grid_dir, stem + old_ext)
                if os.path.exists(old_p):
                    try:
                        os.remove(old_p)
                    except OSError:
                        pass
            dst = os.path.join(grid_dir, stem + ".png")
            shutil.copy2(src, dst)
            sz_kb = os.path.getsize(dst) / 1024.0
            print(f"  [OK] {stem}.png ({sz_kb:.1f} Ko) <- {src_name} ({label})")
            installed_total += 1

if installed_total > 0:
    print(f"[steam-assets] [OK] {installed_total} visuel(s) intégré(s) pour Steam Gaming Mode.")
else:
    print("[steam-assets] Aucun visuel installé.")
PY
