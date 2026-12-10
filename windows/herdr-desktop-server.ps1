# Started by the scheduled task "HerdrDesktopServer" (limited rights, interactive
# session): starts the herdr server hidden in the desktop session if none runs.
$herdr = Join-Path $env:USERPROFILE '.herdr\packages\standalone\current\herdr.exe'
if (-not (Test-Path $herdr)) { $herdr = (Get-Command herdr -ErrorAction SilentlyContinue).Source }
$running = Get-CimInstance Win32_Process -Filter "Name='herdr.exe'" | Where-Object { $_.CommandLine -match '\sserver\s*$' }
if (-not $running -and $herdr) {
    Start-Process -FilePath $herdr -ArgumentList 'server' -WindowStyle Hidden -ErrorAction Stop
    New-Item -ItemType Directory -Path (Join-Path $env:APPDATA 'herdr') -Force | Out-Null
    "$(Get-Date -Format o) desktop-server: started herdr server" |
        Add-Content -Path (Join-Path $env:APPDATA 'herdr\session-guard.log') -Encoding utf8
}
