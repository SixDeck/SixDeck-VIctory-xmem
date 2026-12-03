# Credits & Attribution

**SixDeck-VIctory** stands on the shoulders of extraordinary open-source work.

## Upstream Projects
- **[lobomfz/VIctory-xmem](https://github.com/lobomfz/VIctory-xmem)** — The Linux/AMD unified-memory runtime, patched RADV/vkd3d-proton stack, ambient lighting stand-in, and loader patches that make this project possible.
- **[Marvisak/VIctory](https://github.com/Marvisak/VIctory)** — Original Xbox Series runtime and shader translator.
- **Mesa / RADV** — Open-source AMD Vulkan driver (including `VK_MESA_image_alignment_control`).
- **vkd3d-proton & DXVK** — Direct3D 12 / DXGI translation layers.
- **Valve / SteamOS / Proton / Gamescope** — Steam Deck OS, Wine/Proton runtime, and Wayland micro-compositor.

## Steam Deck Porting & Engineering
- **SixDeck-VIctory** Steam Deck optimizations, 4 KiB small texture alignment (`VICTORY_SMALL_TEX_ALIGN`), hard pool/staging caps (`VICTORY_TEX_POOL_MAX_MB` / `VICTORY_STAGING_MAX_MB`), FSR 3.1.6 fallback (`VICTORY_FSR3_FALLBACK`), SteamOS 12 GiB GTT / NVMe swap tooling, live telemetry benchmarking, and 1-click installer were engineered with **Gemini Antigravity IDE (model Neon 4)**.

## License Compliance
This repository inherits and complies with the **GNU General Public License v3.0** ([LICENSE](LICENSE)) of `VIctory-xmem`. All source modifications corresponding to distributed binaries are published in full in this repository.
