#!/bin/bash
# Wrapper propre pour ajouter VIctory-xmem comme « Jeu non-Steam » dans Steam
# (Gaming Mode / Gamescope).
#
# Configuration dans Steam (Desktop Mode -> Steam -> Ajouter un jeu non-Steam) :
#   - Cible (Target) : /chemin/vers/VIctory-xmem/steamdeck/victory-gamemode.sh
#   - Démarrer dans  : /chemin/vers/VIctory-xmem
#   - Compatibilité  : NE PAS cocher "Forcer l'utilisation d'un outil de
#                      compatibilité Steam Play" (ce script sélectionne Proton
#                      et injecte le pilote RADV patché lui-même).
#   - Options de lancement (exemples — placez les variables après %command%) :
#       %command% GAME=/run/media/mmcblk0p1/Games/xbox-dump
#       %command% VICTORY_LOG=info VICTORY_PANEL=fps
set -euo pipefail

root=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
logdir="$root/local/run"
mkdir -p "$logdir"
ts=$(date +%Y%m%d-%H%M%S)
log="$logdir/gamemode-$ts.log"
ln -sfn "$log" "$logdir/gamemode-last.log"

# Copie automatique du log (+ résumé DirectStorage & wineserver) sur le SSD externe à la fermeture
dstorage_log="$logdir/dstorage-$ts.log"
_usb_synced=0
_mon_pid=""
_exit_reason="EXIT"
_card_dir=""
for _c in /sys/class/drm/card*/device; do
  if [ -r "$_c/vendor" ] && [ "$(cat "$_c/vendor" 2>/dev/null || true)" = "0x1002" ]; then
    _card_dir="$_c"
    break
  fi
done

log_sys_snapshot() {
  local tag="${1:-sys}" mem="" vu=0 gu=0 gpu="" psi=""
  mem=$(awk '/MemAvailable/{a=int($2/1024)} /SwapTotal/{st=int($2/1024)} /SwapFree/{sf=int($2/1024)} END{printf "avail=%dMiB swap_used=%d/%dMiB", a, st-sf, st}' /proc/meminfo 2>/dev/null) || true
  if [ -n "$_card_dir" ]; then
    read -r vu < "$_card_dir/mem_info_vram_used" 2>/dev/null || vu=0
    read -r gu < "$_card_dir/mem_info_gtt_used" 2>/dev/null || gu=0
    gpu=" vram_used=$((vu/1048576))MiB gtt_used=$((gu/1048576))MiB"
  fi
  if [ -r /proc/pressure/memory ]; then
    psi=$(awk '/^full/{printf " psi_full=%s", $2}' /proc/pressure/memory 2>/dev/null) || true
  fi
  printf '[%s %s] %s%s%s\n' "$tag" "$(date +%H:%M:%S)" "$mem" "$gpu" "$psi"
}

sync_log_to_usb() {
  [ "$_usb_synced" = 1 ] && return 0
  _usb_synced=1
  if [ -n "${_mon_pid:-}" ]; then
    kill "$_mon_pid" 2>/dev/null || true
    _mon_pid=""
  fi
  if [ "$_exit_reason" != "EXIT_OK" ]; then
    echo "[victory-gamemode] Arrêt anormal détecté ($_exit_reason) à $(date -Iseconds)"
    log_sys_snapshot "sys-end" || true
    if command -v journalctl >/dev/null 2>&1; then
      echo "[victory-gamemode] --- Derniers événements journalctl (oom/kill/amdgpu/gamescope) ---"
      journalctl --no-pager -n 200 --since "3 minutes ago" 2>/dev/null \
        | grep -iE 'oom|killed|sigterm|sigkill|amdgpu|gpu reset|ring .* timeout|segfault|gamescope|reaper|victory' \
        | tail -n 20 || true
      journalctl --user --no-pager -n 100 --since "3 minutes ago" 2>/dev/null \
        | grep -iE 'oom|killed|sigterm|sigkill|gamescope|reaper|victory' \
        | tail -n 15 || true
    fi
  fi
  local usb_logs="" d
  for d in /run/media/deck/*/VIctory-SteamDeck /run/media/*/VIctory-SteamDeck; do
    if [ -d "$d" ] && [ -w "$d" ]; then
      usb_logs="$d/logs"
      break
    fi
  done
  if [ -n "$usb_logs" ]; then
    mkdir -p "$usb_logs" 2>/dev/null || true
    if [ -s "$dstorage_log" ] && command -v python3 >/dev/null 2>&1; then
      python3 - "$dstorage_log" "$usb_logs/dstorage-summary.log" <<'PY' 2>>"$log" || true
import sys, collections
src, dst = sys.argv[1], sys.argv[2]
reqs, fails, total_src, total_dst = 0, 0, 0, 0
first_ms, last_ms = None, None
by_min_r = collections.defaultdict(lambda: [0, 0, 0, 0])  # reqs, src, dst, fails
by_min_m = collections.defaultdict(lambda: [0, 0, 0, 0])  # calls, pages, total_ms, max_ms
m_tot_calls = m_tot_pages = m_tot_ms = m_max_ms = m_tot_wait = 0
last_r, last_m, last_f = [], [], []
with open(src, "r", errors="ignore") as f:
    for line in f:
        s = line.rstrip("\n")
        if s.startswith("R\t"):
            reqs += 1
            parts = s.split("\t")
            try:
                ss, ds, t_done = int(parts[5]), int(parts[6]), int(parts[11])
                total_src += ss
                total_dst += ds
                if first_ms is None: first_ms = t_done
                last_ms = t_done
                bad = len(parts) > 12 and parts[12] not in ("0", "0x0", "0x00000000", "ok", "S_OK")
                if bad: fails += 1
                mn = int((t_done - first_ms) // 60000)
                b = by_min_r[mn]
                b[0] += 1; b[1] += ss; b[2] += ds; b[3] += (1 if bad else 0)
            except Exception:
                pass
            last_r.append(s)
            if len(last_r) > 25: last_r.pop(0)
        elif s.startswith("M\t"):
            parts = s.split("\t")
            try:
                t_m = int(parts[1])
                if first_ms is None: first_ms = t_m
                c, pg, tms, mx, wms = int(parts[2]), int(parts[3]), int(parts[4]), int(parts[5]), int(parts[6])
                m_tot_calls += c; m_tot_pages += pg; m_tot_ms += tms; m_tot_wait += wms
                if mx > m_max_ms: m_max_ms = mx
                mn = max(0, int((t_m - first_ms) // 60000))
                b = by_min_m[mn]
                b[0] += c; b[1] += pg; b[2] += tms
                if mx > b[3]: b[3] = mx
            except Exception:
                pass
            last_m.append(s)
            if len(last_m) > 20: last_m.pop(0)
        elif s.startswith("F\t"):
            last_f.append(s)
            if len(last_f) > 20: last_f.pop(0)
dur_s = max(0.001, ((last_ms or 0) - (first_ms or 0)) / 1000.0) if first_ms and last_ms else 0.0
with open(dst, "w") as out:
    out.write(f"requests={reqs} failed={fails} src_mb={total_src/1e6:.1f} dst_mb={total_dst/1e6:.1f} span_s={dur_s:.1f} avg_dst_mb_s={(total_dst/1e6/dur_s if dur_s>0 else 0):.1f}\n")
    out.write(f"map_costs: calls={m_tot_calls} pages={m_tot_pages} total_ms={m_tot_ms} max_ms={m_max_ms} lock_wait_ms={m_tot_wait}\n")
    out.write("\n=== PER MINUTE (dstorage + MapViewOfFile) ===\n")
    for mn in sorted(set(by_min_r.keys()) | set(by_min_m.keys())):
        r = by_min_r[mn]
        m = by_min_m[mn]
        out.write(f"min {mn:2d}: reqs={r[0]:6d} fail={r[3]:3d} src={r[1]/1e6:6.1f}MB dst={r[2]/1e6:6.1f}MB ({r[2]/60e6:5.1f} MB/s) | map_calls={m[0]:5d} pages={m[1]:6d} map_ms={m[2]:6d} max_ms={m[3]:5d}\n")
    out.write("\n=== LAST 20 FILES (F) ===\n" + "\n".join(last_f) + "\n")
    out.write("\n=== LAST 20 MAP COSTS (M) ===\n" + "\n".join(last_m) + "\n")
    out.write("\n=== LAST 25 REQUESTS (R) ===\n" + "\n".join(last_r) + "\n")
PY
      rm -f "$dstorage_log" 2>/dev/null || true
    fi
    cp -f "$log" "$usb_logs/gamemode-$ts.log" 2>/dev/null || true
    cp -f "$log" "$usb_logs/gamemode-last.log" 2>/dev/null || true
    sync 2>/dev/null || true
  fi
}
trap sync_log_to_usb EXIT
trap '_exit_reason="SIGNAL_TERM"; sync_log_to_usb; exit 143' TERM
trap '_exit_reason="SIGNAL_INT"; sync_log_to_usb; exit 130' INT

# Trace DirectStorage désactivée par défaut (105 Mo/s validé ; DECK_DSTORAGE_TRACE=1 pour réactiver)
if [ "${DECK_DSTORAGE_TRACE:-0}" = 1 ]; then
  export VICTORY_DSTORAGE_LOG="${VICTORY_DSTORAGE_LOG:-Z:${dstorage_log//\//\\}}"
fi

# Redirige stdout/stderr vers un fichier persistant (Gaming Mode masque le terminal)
exec >>"$log" 2>&1

# Nettoie LD_PRELOAD tôt (évite le spam gameoverlayrenderer.so dans les sous-processus et Proton).
# Définissez DECK_KEEP_STEAM_OVERLAY=1 pour le garder.
if [ "${DECK_KEEP_STEAM_OVERLAY:-0}" != 1 ]; then
  unset LD_PRELOAD || true
fi

echo "[victory-gamemode] Démarrage : $(date -Iseconds)"
echo "[victory-gamemode] DISPLAY=${DISPLAY:-<unset>} WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-<unset>} GAMESCOPE_WAYLAND_DISPLAY=${GAMESCOPE_WAYLAND_DISPLAY:-<unset>}"
[ -n "${VICTORY_DSTORAGE_LOG:-}" ] && echo "[victory-gamemode] VICTORY_DSTORAGE_LOG=${VICTORY_DSTORAGE_LOG}"
if command -v lsusb >/dev/null 2>&1; then
  lsusb -t 2>/dev/null | grep -iE 'storage|uas' | sed 's/^/[victory-gamemode] [usb] /' || true
fi

# Moniteur système ultra-léger (1 ligne toutes les 5 s) : RAM, ZRAM, VRAM/GTT, PSI mémoire
(
  while sleep 5; do
    log_sys_snapshot "sys"
  done
) &
_mon_pid=$!

# Préserve Steam Input (SDL_GAMECONTROLLERCONFIG / SteamAppId) et l'accès udev.
unset SDL_JOYSTICK_DISABLE_UDEV || true
# Affiche toute erreur du loader Vulkan directement dans gamemode-last.log (zéro surcoût si OK).
export VK_LOADER_DEBUG="${VK_LOADER_DEBUG:-error}"

# En Gaming Mode, utilise un sous-processus (sans exec) afin que le trap EXIT
# copie toujours le log sur le SSD externe même en cas de crash immédiat.
set +e
if [ -z "${GAMESCOPE_WAYLAND_DISPLAY:-}" ] \
   && [ "${DECK_USE_GAMESCOPE:-1}" = 1 ] \
   && command -v gamescope >/dev/null 2>&1; then
  echo "[victory-gamemode] Hors Gaming Mode : encapsulation via gamescope 1280x800 (rendu 1280x720)."
  gamescope -W 1280 -H 800 -w 1280 -h 720 -f -- \
    "$root/run-steamdeck.sh" play "$@"
  rc=$?
else
  "$root/run-steamdeck.sh" play "$@"
  rc=$?
fi
if (( rc == 0 )); then
  _exit_reason="EXIT_OK"
else
  _exit_reason="EXIT_CODE_${rc}"
fi
echo "[victory-gamemode] Fin : $(date -Iseconds) (code=$rc)"
exit "$rc"
