# Optional Windows PC Helper Tools

These optional scripts let you monitor and control your Steam Deck from a Windows PC on the same Wi-Fi network (useful for tuning settings, opening the in-game `F1` menu, or recording gameplay).

## Prerequisites
1. Enable SSH on your Steam Deck (Desktop Mode -> Konsole):
   ```bash
   sudo systemctl enable --now sshd
   ```
2. Set up an SSH key from Windows PowerShell (one-time):
   ```powershell
   ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\id_ed25519_steamdeck"
   type "$env:USERPROFILE\.ssh\id_ed25519_steamdeck.pub" | ssh deck@<YOUR_DECK_IP> "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"
   ```
3. Copy the two helper scripts to your Steam Deck once:
   ```powershell
   scp -i "$env:USERPROFILE\.ssh\id_ed25519_steamdeck" deck-stream-screen.sh deck-uinput-kbd.py deck@<YOUR_DECK_IP>:~/SixDeck-VIctory/local/
   ssh -i "$env:USERPROFILE\.ssh\id_ed25519_steamdeck" deck@<YOUR_DECK_IP> "chmod +x ~/SixDeck-VIctory/local/deck-stream-screen.sh ~/SixDeck-VIctory/local/deck-uinput-kbd.py"
   ```

## Tools
- **`mirror-steamdeck.cmd`**: Streams the live Gaming Mode `gamescope` PipeWire video feed (`1280×800` VAAPI H.264) to `ffplay` on Windows. Requires `ffplay.exe` in your `PATH` (or set `FFPLAY=...`).
- **`keyboard-steamdeck.cmd`**: Low-latency (~2 ms) `/dev/uinput` keyboard bridge from Windows to Steam Deck (`F1` menu, arrows, Enter, Esc, `F3` HUD). Requires no `sudo` if user `deck` is in the `input` group (default on SteamOS).
