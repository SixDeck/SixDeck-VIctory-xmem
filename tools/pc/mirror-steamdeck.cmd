@echo off
title SixDeck-VIctory — Steam Deck Live Screen Mirror
if "%DECK_IP%"=="" set /p "DECK_IP=Enter your Steam Deck IP address (e.g. 192.168.1.50): "
if "%DECK_IP%"=="" exit /b 1
if "%SSH_KEY%"=="" set "SSH_KEY=%USERPROFILE%\.ssh\id_ed25519_steamdeck"
if "%FFPLAY%"=="" set "FFPLAY=ffplay"

taskkill /F /IM ffplay.exe >nul 2>&1
echo Connecting to Steam Deck PipeWire gamescope stream (1280x800 VAAPI H.264)...
echo (Press F in the video window for fullscreen, Q or close window to quit)
ssh -i "%SSH_KEY%" -o BatchMode=yes -T deck@%DECK_IP% ~/SixDeck-VIctory/local/deck-stream-screen.sh | "%FFPLAY%" -hide_banner -loglevel warning -fflags nobuffer -flags low_delay -framedrop -f h264 -window_title "Steam Deck (Live 1280x800)" -x 960 -y 600 -
if errorlevel 1 (
  echo.
  echo Stream ended. Check your Deck IP, SSH key, and ffplay installation.
  pause
)
