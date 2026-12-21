# Started by the scheduled task "HerdrDesktopServer" (limited rights, interactive
# session): starts the herdr server hidden in the desktop session if none runs.
$herdr = Join-Path $env:USERPROFILE '.herdr\packages\standalone\current\herdr.exe'
if (-not (Test-Path $herdr)) { $herdr = (Get-Command herdr -ErrorAction SilentlyContinue).Source }
$running = Get-CimInstance Win32_Process -Filter "Name='herdr.exe'" | Where-Object { $_.CommandLine -match '\sserver\s*$' }
if (-not $running -and $herdr) {
    # A headless console host: commands the server runs (status bar, hooks) inherit
    # it instead of each opening a console window that flashes.
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\conhost.exe') -ArgumentList '--headless', "`"$herdr`"", 'server' -WindowStyle Hidden -ErrorAction Stop
    New-Item -ItemType Directory -Path (Join-Path $env:APPDATA 'herdr') -Force | Out-Null
    "$(Get-Date -Format o) desktop-server: started herdr server" |
        Add-Content -Path (Join-Path $env:APPDATA 'herdr\session-guard.log') -Encoding utf8
}
