# Changelog

## v1.0.0 — Initial Steam Deck Release (`SixDeck-VIctory`)

### Runtime & GPU Memory Patches (Rust)
- **`crates/victory-gpu/src/pool.rs` & `resource.rs`**:
  - Added `VICTORY_SMALL_TEX_ALIGN=1`: requests 4 KiB placement alignment (`D3D12_SMALL_RESOURCE_PLACEMENT_ALIGNMENT`) via `VK_MESA_image_alignment_control` for sub-64 KiB textures (automatic 64 KiB fallback otherwise). Reduced average texture memory footprint by **3.8×** (`64 KiB` -> `~16.8 KiB`), cutting refused textures from `397,338` to **`0`**.
  - Added `VICTORY_TEX_POOL_MAX_MB` and `VICTORY_STAGING_MAX_MB` hard caps with `texture_pool_at_cap()` to prevent unpooled `CreateCommittedResource` fallback spikes and OOM kills on 16 GiB UMA APUs.
  - Added `VICTORY_MAX_TEX_DIM` ceiling support for constrained APUs.
- **`crates/victory-gpu/src/um.rs`**:
  - APU unified-memory VRAM/GTT calibration (`VICTORY_APU_USE_VRAM`, `VICTORY_APU_VRAM_MB`).
- **`crates/victory-hle/src/modules/fidelityfx.rs` & `apps/victory/src/run.rs`**:
  - Added `VICTORY_FSR3_FALLBACK=1` allowing official AMD FidelityFX SDK v2.4.0 **FSR 3.1.6** on RDNA 2 GPUs (instead of aborting on missing FSR 4.1).
  - Wired `use_frame_generation` into the `VICTORY_FSR_HOST=1` path so FidelityFX Frame Generation x2 works on RDNA 2.

### SteamOS & Performance Tuning (Verified on Steam Deck OLED)
- **Balanced Default Profile (`profiles/balanced.conf`)**:
  - `VICTORY_UPSCALER=6` (`640×360 → 1280×720`): clean blue/dusk sky without BVH (`VICTORY_BVH_BUILDER=0`).
  - `VICTORY_MAX_TEX_DIM=512` + `VICTORY_VRAM_BUDGET_MB=6144` + `VICTORY_TEX_POOL_MAX_MB=1280` + `VICTORY_SMALL_TEX_ALIGN=1`: sharp `512×512` textures with `0` refused textures and ~1.0–1.2 GiB free RAM.
  - `VICTORY_AMBIENT=1.0` + `VICTORY_AMBIENT_AIR=1.2`: eliminated sky dithering speckles and lifted crushed shadows with 0 ms GPU penalty.
  - `WINE_CPU_TOPOLOGY=8:0,1,2,3,4,5,6,7` + `VICTORY_LOD_SCALE=0.25` + `VICTORY_SMALL_CULL=3.0` + `VICTORY_VEHICLE_LOD_BIAS=0.5`: **+64% FPS** over 4-thread cap (`9.0–11.0 FPS` native in-game, `G = 69–88 ms`).
  - `VICTORY_TEXTURE_ROOM_PERCENT=90`, `VICTORY_POOL_MOVE=0`, `VICTORY_FRAME_INTERVAL_MS=0`, `VICTORY_LOG=error`, `VICTORY_PANEL=fps`: eliminated background eviction stalls and log formatting overhead.

### User-Friendly Installer & Tools
- 1-click Zenity GUI installer (`SixDeck-Installer.desktop` / `scripts/install-sixdeck.sh`).
- Automatic dump validator & transformer (`scripts/prepare-dump.sh`: internal NVMe, hybrid NVMe+USB/microSD, direct external, and hybrid-to-internal migration).
- Safe, reversible SteamOS 12 GiB GTT + 16 GiB NVMe Swapfile (`pri=200`) setup (`scripts/setup-steamos-memory.sh`) and full uninstaller (`scripts/uninstall-sixdeck.sh`).
- Offline pipeline pre-warmer (`scripts/warm-pipelines.sh`) and personal cache backup/restore (`scripts/cache-backup.sh`).
- Official AMD FidelityFX SDK v2.4.0 downloader (`scripts/fetch-fidelityfx-sdk.sh`).
- 1-click diagnostic script (`scripts/diagnostic.sh`), reproducible release packager (`scripts/package-release.sh`), and optional generic Windows PC mirror & keyboard bridge tools (`tools/pc/`).
