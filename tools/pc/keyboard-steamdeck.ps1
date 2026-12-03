$Host.UI.RawUI.WindowTitle = "SixDeck-VIctory — PC Keyboard Bridge -> Steam Deck"
$deckIp = $env:DECK_IP
if (-not $deckIp) {
    $deckIp = Read-Host "Enter your Steam Deck IP address (e.g. 192.168.1.50)"
}
if (-not $deckIp) { exit 1 }

$sshKey = if ($env:SSH_KEY) { $env:SSH_KEY } else { Join-Path $env:USERPROFILE ".ssh\id_ed25519_steamdeck" }
$deckHost = "deck@$deckIp"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  PC KEYBOARD -> STEAM DECK (direct uinput ~2 ms)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  F1          : Open / close in-game settings menu"
Write-Host "  Arrows      : Navigate (Up / Down / Left / Right)"
Write-Host "  Enter       : Confirm"
Write-Host "  Esc / Del   : Back / Close / Clear"
Write-Host "  F3          : Hide / show HUD (Shift+F3: cycle mode)"
Write-Host "  Ctrl+Q      : Quit keyboard bridge"
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Connecting to $deckHost..."

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = "ssh.exe"
$psi.Arguments = "-i `"$sshKey`" -o BatchMode=yes -T $deckHost ~/SixDeck-VIctory/local/deck-uinput-kbd.py"
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true

$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
[void]$proc.Start()

$ready = $proc.StandardOutput.ReadLine()
if ($ready -ne "READY") {
    Write-Host "Connection error: $ready" -ForegroundColor Red
    Write-Host ($proc.StandardError.ReadToEnd()) -ForegroundColor Red
    Read-Host "Press Enter to close"
    exit 1
}

Write-Host "CONNECTED! Keep this window focused and press keys (F1, arrows, Enter...)." -ForegroundColor Green

$keyMap = @{
    [ConsoleKey]::F1 = "F1"; [ConsoleKey]::F2 = "F2"; [ConsoleKey]::F3 = "F3"; [ConsoleKey]::F4 = "F4"
    [ConsoleKey]::F5 = "F5"; [ConsoleKey]::F6 = "F6"; [ConsoleKey]::F7 = "F7"; [ConsoleKey]::F8 = "F8"
    [ConsoleKey]::F9 = "F9"; [ConsoleKey]::F10 = "F10"; [ConsoleKey]::F11 = "F11"; [ConsoleKey]::F12 = "F12"
    [ConsoleKey]::UpArrow = "UP"; [ConsoleKey]::DownArrow = "DOWN"
    [ConsoleKey]::LeftArrow = "LEFT"; [ConsoleKey]::RightArrow = "RIGHT"
    [ConsoleKey]::Enter = "ENTER"; [ConsoleKey]::Escape = "ESC"
    [ConsoleKey]::Delete = "DEL"; [ConsoleKey]::Backspace = "BACKSPACE"
    [ConsoleKey]::Tab = "TAB"; [ConsoleKey]::Spacebar = "SPACE"
    [ConsoleKey]::PageUp = "PGUP"; [ConsoleKey]::PageDown = "PGDN"
    [ConsoleKey]::Home = "HOME"; [ConsoleKey]::End = "END"
    [ConsoleKey]::Add = "PLUS"; [ConsoleKey]::OemPlus = "PLUS"
    [ConsoleKey]::Subtract = "MINUS"; [ConsoleKey]::OemMinus = "MINUS"
    [ConsoleKey]::D0 = "0"; [ConsoleKey]::D1 = "1"; [ConsoleKey]::D2 = "2"; [ConsoleKey]::D3 = "3"; [ConsoleKey]::D4 = "4"
    [ConsoleKey]::D5 = "5"; [ConsoleKey]::D6 = "6"; [ConsoleKey]::D7 = "7"; [ConsoleKey]::D8 = "8"; [ConsoleKey]::D9 = "9"
}
foreach ($ch in [char]'A'..[char]'Z') {
    $keyMap[[ConsoleKey]::Parse([ConsoleKey], [string]$ch)] = [string]$ch
}

try {
    while (-not $proc.HasExited) {
        $k = [Console]::ReadKey($true)
        if (($k.Modifiers -band [ConsoleModifiers]::Control) -and $k.Key -eq [ConsoleKey]::Q) { break }
        $name = $keyMap[$k.Key]
        if (-not $name) { continue }
        $prefix = ""
        if ($k.Modifiers -band [ConsoleModifiers]::Control) { $prefix += "CTRL+" }
        if ($k.Modifiers -band [ConsoleModifiers]::Alt)     { $prefix += "ALT+" }
        if ($k.Modifiers -band [ConsoleModifiers]::Shift)   { $prefix += "SHIFT+" }
        $cmd = "$prefix$name"
        $proc.StandardInput.WriteLine($cmd)
        $proc.StandardInput.Flush()
        [void]$proc.StandardOutput.ReadLine()
        Write-Host ("  -> " + $cmd) -ForegroundColor Yellow
    }
} finally {
    try { $proc.StandardInput.WriteLine("QUIT"); $proc.StandardInput.Flush() } catch {}
    if (-not $proc.HasExited) { $proc.Kill() }
}
