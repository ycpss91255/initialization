# herdr watchdog: keeps the herdr server in the interactive desktop session at
# normal (unelevated) integrity, without changing how herdr is used.
#
# Runs every minute from the scheduled task "HerdrWatchdog" (highest privileges,
# interactive, only while the user is logged on). An SSH `herdr --remote` attach
# spawns the server itself through WMI: that server lands in session 0 and, over
# SSH, is elevated, so desktop applications are unavailable and normal
# terminals cannot attach. When that happens and no agent is working, this script
# stops it and starts the desktop server through the "HerdrDesktopServer" task
# (limited rights, interactive session). The SSH client just reconnects.
param([switch]$DryRun, [int]$HealthyChecksToStop = 10)

$ErrorActionPreference = 'Continue'
$log = Join-Path $env:APPDATA 'herdr\session-guard.log'
function Write-WatchLog($m) { "$(Get-Date -Format o) watchdog: $m" | Add-Content -Path $log -Encoding utf8 }

$herdr = Join-Path $env:USERPROFILE '.herdr\packages\standalone\current\herdr.exe'
if (-not (Test-Path $herdr)) { $herdr = (Get-Command herdr -ErrorAction SilentlyContinue).Source }
if (-not $herdr) { throw 'herdr.exe not found.' }

$desktopSession = (Get-Process -Id $PID).SessionId
if ($desktopSession -eq 0) {
    if ($DryRun) { Write-Output 'Run from the interactive desktop session.' }
    exit 0
}
if (-not $DryRun) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $log) -Force | Out-Null
}

# After N consecutive healthy checks in this boot, stay quiet until the next boot.
$stateFile = Join-Path $env:APPDATA 'herdr\watchdog-state.json'
$boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('o')
$state = $null
try { $state = Get-Content $stateFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch {}
if (-not $state -or $state.boot -ne $boot) { $state = [pscustomobject]@{ boot = $boot; healthy = 0 } }
function Save-State { $state | ConvertTo-Json | Set-Content -Path $stateFile -Encoding utf8 }
if (-not $DryRun -and $state.healthy -ge $HealthyChecksToStop) { exit 0 }

function Get-HerdrServer {
    @(Get-CimInstance Win32_Process -Filter "Name='herdr.exe'" |
        Where-Object { $_.CommandLine -match '\sserver\s*$' })
}
function Get-WorkingAgentCount {
    try {
        $json = & $herdr agent list 2>$null
        if ($LASTEXITCODE -ne 0) { return -1 }
        $j = $json | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $j.result.agents) { return -1 }
        @($j.result.agents | Where-Object { $_.agent_status -eq 'working' }).Count
    } catch { -1 }
}
function Start-DesktopServer {
    & schtasks.exe /Run /TN 'HerdrDesktopServer' | Out-Null
    $t = (Get-Date).AddSeconds(40)
    while ((Get-Date) -lt $t) {
        $s = @(Get-HerdrServer | Where-Object { $_.SessionId -eq $desktopSession })
        if ($s.Count -gt 0) { return $s[0] }
        Start-Sleep -Milliseconds 300
    }
    return $null
}

$srv = Get-HerdrServer
if ($srv.Count -eq 0) {
    if ($DryRun) { Write-Output 'no server: would start the desktop server'; exit 0 }
    $state.healthy = 0
    Save-State
    $s = Start-DesktopServer
    if (-not $s) { Write-WatchLog "desktop server did not start"; exit 1 }
    Write-WatchLog "no server; started desktop server -> PID $($s.ProcessId) session $($s.SessionId)"
    exit 0
}
if ($srv[0].SessionId -eq $desktopSession) {   # healthy
    if ($DryRun) { Write-Output "server is in the desktop session"; exit 0 }
    if (-not $DryRun) {
        $state.healthy++
        Save-State
        if ($state.healthy -eq $HealthyChecksToStop) { Write-WatchLog "$HealthyChecksToStop healthy checks in a row; idle until next boot" }
    }
    exit 0
}
if (-not $DryRun) { $state.healthy = 0; Save-State }

$working = Get-WorkingAgentCount
if ($DryRun) { Write-Output "server PID $($srv[0].ProcessId) in session $($srv[0].SessionId); working agents: $working"; exit 0 }
if ($working -ne 0) { exit 0 }   # busy (or unreachable): try again next minute

Write-WatchLog "server PID $($srv[0].ProcessId) in session $($srv[0].SessionId); moving it to the desktop"
& $herdr server stop 2>$null | Out-Null
$t = (Get-Date).AddSeconds(20)
while ((Get-HerdrServer).Count -gt 0 -and (Get-Date) -lt $t) { Start-Sleep -Milliseconds 300 }
Get-HerdrServer | Where-Object { $_.SessionId -ne $desktopSession } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
$s = Start-DesktopServer
if (-not $s) { Write-WatchLog "desktop server did not restart"; exit 1 }
Write-WatchLog "restarted -> PID $($s.ProcessId) session $($s.SessionId)"
