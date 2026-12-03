# SixDeck-VIctory

**User-friendly Steam Deck (SteamOS 3 / AMD Van Gogh RDNA 2) port and tuning suite for [VIctory-xmem](https://github.com/lobomfz/VIctory-xmem).**

Run your own console dump directly in **Steam Gaming Mode** (Gamescope / Wayland) — 100% userspace, never disables `steamos-readonly`, never runs `pacman` on the SteamOS host, and includes a 1-click graphical installer.

---

> ### Legal Notice & Disclaimer
> - **NO game files, dumps, binaries, shaders, compiled pipelines, saves, cryptographic keys, or proprietary Microsoft/Xbox/Rockstar/AMD DLLs are distributed in this repository or its Releases.**
> - **You MUST supply your own legally obtained dump.**
> - This project is an independent, community-maintained open-source port licensed under **GNU GPLv3** (matching upstream `VIctory-xmem`).
> - Not affiliated with, endorsed by, or associated with Rockstar Games, Take-Two Interactive, Microsoft / Xbox, Valve, or AMD.

---

## Verified In-Game Performance (Steam Deck OLED)

Tested live on **Steam Deck OLED** (AMD Van Gogh APU: Zen 2 4c/8t, RDNA 2 8 CUs @ 1600 MHz, 16 GiB LPDDR5 UMA, **BIOS UMA 4G**, **GTT 12 GiB**, **16 GiB NVMe Swapfile `pri=200`**, SteamOS 3 / Linux 6.11 Neptune, 100% internal NVMe, `series-s` profile, `99,322` pre-warmed native RADV pipelines):

| Configuration | Internal -> Output | Native FPS | 1% Low | GPU Time (`G`) | Free RAM | Sky & Visuals |
|---|---|---:|---:|---:|---:|---|
| **Balanced *(Default)*** (`Upscaler 6`, `512px`, `LOD 0.25`, `8 threads`) | `640×360 → 1280×720` | **9.0 – 11.0 FPS** *(sprint -> open street)* | **4.4 – 5.1 FPS** | **69 – 88 ms** | **~1.0 – 1.2 GiB** | **Clean blue/dusk sky**, `512×512` textures (`0` refused), `0` live shader compiles |
| **Quality** (`Upscaler 6`, `0.6` scale, `512px`) | `768×432 → 1280×720` | **~8.0 – 9.5 FPS** | **~4.0 FPS** | **~85 – 100 ms** | **~1.0 GiB** | Sharper near-camera foliage dithering & edges |
| **FSR 3.1.6 + FG x2 *(Experimental)*** (`Upscaler 7`, `0.55` scale) | `704×396 → 1280×720` | `4.9 – 7.2 FPS` *(~10–14 FPS displayed)* | `1.8 – 3.9 FPS` | `130 – 196 ms` | `~1.1 – 1.3 GiB` | **Known issue:** black sky + HUD smearing on generated frames |

### Key Steam Deck Engineering Breakthroughs Included
1. **4 KiB Small Texture Placement Alignment (`VICTORY_SMALL_TEX_ALIGN=1`)**: Uses `VK_MESA_image_alignment_control` (`D3D12_SMALL_RESOURCE_PLACEMENT_ALIGNMENT`) in `victory-gpu`, reducing average texture footprint from `64 KiB` to `~16.8 KiB` (**3.8× denser**). Eliminated **397,338 refused textures down to `0`**, enabling **`512×512` textures** inside a `1,280 MiB` hard-capped pool with **340–678 MiB of free headroom**.
2. **Hard Texture & Staging Memory Caps (`VICTORY_TEX_POOL_MAX_MB`, `VICTORY_STAGING_MAX_MB`)**: Prevents unpooled `CreateCommittedResource` overflows and OOM kills on 16 GiB UMA.
3. **12 GiB GTT + NVMe Swapfile (`pri=200`) Setup**: Safely expands `amdgpu` GTT from 8 GiB -> 12 GiB (`4 GiB VRAM + 12 GiB GTT = 16 GiB`) and routes swap ahead of ZRAM to free ~1.5 GiB of physical RAM — fully reversible and **never disables `steamos-readonly`**.
4. **Full 8-Thread Zen 2 Unlock + Zero-Stall Eviction Tuning**: Unlocks all 8 threads once pipelines are warmed (`S` dropped from `50 ms` to `36 ms`, **+64% FPS**), and removes aggressive `50%` pool eviction scans (`15–94 ms` stalls).
5. **Blue Sky & Crisp Lighting Without Ray Tracing (`BVH=0`)**: Uses the built-in upscaler (`VICTORY_UPSCALER=6`) + `VICTORY_AMBIENT=1.0` + `VICTORY_AMBIENT_AIR=1.2` for a clean, speckle-free blue sky and natural daylight shadows with zero BVH overhead.
6. **Optional FSR 3.1.6 Fallback (`VICTORY_FSR3_FALLBACK=1`)**: Patches `fidelityfx.rs` and `run.rs` so RDNA 2 can run AMD FidelityFX SDK v2.4.0 FSR 3.1.6 + Frame Generation x2 (experimental; downloaded officially from AMD GitHub, never redistributed).

---

## Quick Start (1-Click Steam Deck Installation)

### Prerequisites
- **Steam Deck LCD or OLED** running **SteamOS 3.6+**
- **Proton Experimental** installed in Steam (Library -> search *Proton Experimental* -> Install)
- **Your own console dump** containing `game_scarlett_master.exe`, `shaders.rpf`, and `.rpf` archives (~209 GiB)
- **Recommended BIOS setting (1 minute, huge stability boost):**
  1. Power off Steam Deck completely.
  2. Hold **`Volume +`** and press **`Power`** until the chime.
  3. Go to **Setup Utility -> Advanced -> UMA Frame Buffer Size -> `4G`**.
  4. Press **Save & Exit**.

### Step 1 — Download & Extract the Release
In **SteamOS Desktop Mode**:
1. Download the latest `SixDeck-VIctory-vX.Y.Z-steamdeck.tar.zst` from [Releases](../../releases) (includes the prebuilt userspace runtime — **no compilation needed**).
2. Extract it into `/home/deck/SixDeck-VIctory`:
   ```bash
   mkdir -p ~/SixDeck-VIctory
   tar --zstd -xf ~/Downloads/SixDeck-VIctory-*.tar.zst -C ~/SixDeck-VIctory
   ```

### Step 2 — Double-Click `SixDeck-Installer.desktop`
Double-click **`SixDeck-Installer.desktop`** inside `/home/deck/SixDeck-VIctory` (or run `bash ~/SixDeck-VIctory/scripts/install-sixdeck.sh`).

The graphical Zenity wizard walks you through every step:
1. **Locate & Prepare Your Dump (`scripts/prepare-dump.sh`)**:
   - Automatically detects nested dump folders (e.g., raw extracted dumps) and verifies `game_scarlett_master.exe` + `shaders.rpf`.
   - Choose your storage layout:
     - **100% Internal NVMe (Recommended)** — copies your dump atomically into `local/game/` so you never need an external drive plugged in.
     - **Hybrid Mode (NVMe + External USB / microSD)** — puts hot executable/small files on internal NVMe and symlinks large `.rpf` archives from USB/microSD (can be migrated to 100% internal later with one command).
     - **Direct External Path** — leaves your dump where it is with zero copying.
2. **Select a Performance Profile** (`Balanced`, `Quality`, `Low-RAM 1G`, or `FSR 3.1 Experimental`).
3. **Apply Reversible SteamOS Memory Tweaks** (`GTT 12 GiB` in GRUB + `16 GiB NVMe Swapfile pri=200` in `/etc/fstab` — backups created automatically, `steamos-readonly` stays `enabled`).
4. **Add to Steam Gaming Mode** automatically (with Non-Steam shortcut & optional artwork).
5. **Pre-Warm Shaders & Pipelines (Recommended, 1 time)** — extracts `shaders.rpf` and compiles native RADV pipelines offline with `systemd-inhibit` so the Deck never sleeps mid-compile.

### Step 3 — Play in Gaming Mode!
Switch back to **Gaming Mode**, open **Non-Steam -> SixDeck-VIctory**, and launch!

> **Tip (Steam Deck `...` Quick Access Menu -> Performance):**
> - Leave **TDP Limit OFF** (full 15 W shared between CPU & GPU) and **Manual GPU Clock OFF** (Auto).
> - Optional: set **Scaling Filter -> Sharp (level 2–3)** for crisper `640×360 → 720p` edges at 0 ms in-game cost.
> - In-game hotkeys: **`F1`** opens the live settings menu, **`F3`** toggles the HUD, **`Shift+F3`** cycles HUD modes (`fps` / `compact` / `full` / `off`).

---

## About Pre-Compiled Pipelines & Shader Caches

**Why aren't compiled pipelines hosted in GitHub Releases?**
- Compiled pipelines (`~99,322` files, `4.5 GiB` compressed) and extracted DXIL (`shaders.rpf`) are derived directly from copyrighted game assets and cannot legally be distributed on GitHub.
- Pipelines are also tied to the exact Mesa/RADV build and Van Gogh GPU revision.

**What SixDeck-VIctory gives you instead:**
- **1-Click Offline Pre-Warm (`scripts/warm-pipelines.sh`)**: Run once (e.g., plugged in overnight or just the `~3,700` early-entry pipelines in ~2 minutes) to achieve **`made=0` live shader compilations** in gameplay.
- **Personal Cache Backup & Restore (`scripts/cache-backup.sh`)**: Export your own compiled `local/cache` to a `.tar.zst` archive (on USB, microSD, or PC) and restore it in seconds after any reinstall:
  ```bash
  ./scripts/cache-backup.sh export /run/media/deck/MYDRIVE/sixdeck-cache.tar.zst
  ./scripts/cache-backup.sh import /run/media/deck/MYDRIVE/sixdeck-cache.tar.zst
  ```

---

## Profiles Overview (`profiles/`)

| Profile | File | Resolution | Texture Cap | Best For |
|---|---|---|---|---|
| **Balanced *(Default)*** | `profiles/balanced.conf` | `640×360 → 720p` (`Upscaler 6`) | `512×512` (`1280 MiB` pool) | **Best all-around**: Blue sky, ~9–11 FPS native, 0 refused textures |
| **Quality** | `profiles/quality.conf` | `768×432 → 720p` (`Upscaler 6`) | `512×512` (`1280 MiB` pool) | Sharper close-up foliage & edges (~8–9.5 FPS) |
| **Low-RAM (BIOS 1G)** | `profiles/low-ram-1g.conf` | `640×360 → 720p` (`Upscaler 6`) | `256×256` (`768 MiB` pool) | Stock BIOS UMA 1G without changing BIOS settings |
| **FSR 3.1 + FG x2 *(Exp.)*** | `profiles/fsr3-fg-experimental.conf` | `704×396 → 720p` (`Upscaler 7`) | `512×512` (`1280 MiB` pool) | Testing AMD FSR 3.1.6 + FG x2 (requires `./scripts/fetch-fidelityfx-sdk.sh`; black sky caveat) |

### Optional: Doubling FPS with Blue Sky via `lsfg-vk`
If you legally own **Lossless Scaling** on Steam and have [`lsfg-vk`](https://lsfg-vk.dev) installed on SteamOS, you can enable Vulkan-layer Frame Generation **on top of `Upscaler 6` (keeping the blue sky!)** by adding your profile name to `run.conf`:
```bash
LSFGVK_PROFILE=sixdeck
```

---

## Dump Transformation & Storage Migration

If you start with a raw/nested dump or Hybrid USB setup and later want to move 100% onto your internal NVMe SSD (zero external drive required):
```bash
# Inspect and prepare any raw/nested dump:
./scripts/prepare-dump.sh --source /path/to/your/dump --mode internal

# Or migrate an existing Hybrid symlinked dump into 100% standalone internal NVMe:
./scripts/prepare-dump.sh --migrate-hybrid
```

---

## Building from Source (GPLv3 Reproducible Build)

You do **not** need to build from source if you download the prebuilt Release tarball. To rebuild everything from source on Steam Deck or any Linux PC with Podman/Distrobox:
```bash
./scripts/build-container.sh --profile release
./scripts/package-release.sh v1.0.0
```
The container (`scripts/Containerfile`) compiles:
- Patched `victory.exe` (`x86_64-pc-windows-msvc` via `cargo-xwin`)
- Patched Mesa/RADV (`libvulkan_radeon.so` with `MESA_COMPAT_TLS=1` for SteamOS glibc compatibility)
- Patched `vkd3d-proton` (`d3d12.dll` / `d3d12core.dll`)
- Self-contained `local/` userspace bundle + `BUNDLE_MANIFEST.txt` (with SHA-256 checksums)

---

## Optional PC Helper Tools (`tools/pc/`)

Included in [`tools/pc/`](tools/pc/README.md) for Windows PC users on the same Wi-Fi network:
- **Live Screen Mirror (`mirror-steamdeck.cmd`)**: Low-latency PipeWire `gamescope` -> VAAPI H.264 stream to your PC monitor (`1280×800`).
- **PC Keyboard Bridge (`keyboard-steamdeck.cmd`)**: Direct `/dev/uinput` (~2 ms latency, no `sudo`) to control the in-game `F1` menu and `F3` HUD from your PC keyboard.

---

## Uninstalling Cleanly

To completely remove SixDeck-VIctory and **restore your original SteamOS `/etc/default/grub` and `/etc/fstab`** from automatic backups:
```bash
./scripts/uninstall-sixdeck.sh
```

---

## Troubleshooting & Diagnostics

Before opening an Issue, generate a clean diagnostic report on your Steam Deck:
```bash
./scripts/diagnostic.sh
```
This writes `local/run/diagnostic-report.txt` (BIOS UMA size, VRAM/GTT limits, swap status, `steamos-readonly` status, binary SHA-256, and recent errors) — attach it to your GitHub Bug Report!

---

## Credits & Attribution

See [CREDITS.md](CREDITS.md) for the full attribution list:
- **Upstream Runtime**: [VIctory-xmem](https://github.com/lobomfz/VIctory-xmem) by **lobomfz** (and original **VIctory** by **Marvisak**).
- **Steam Deck Porting, Tuning & Automation**: Developed with **Gemini Antigravity IDE (model Neon 4)**.
- **Open-Source Stack**: Mesa / RADV, vkd3d-proton, DXVK, Wine / Proton, Zenity.

## License

Licensed under the **GNU General Public License v3.0** — see [LICENSE](LICENSE).
