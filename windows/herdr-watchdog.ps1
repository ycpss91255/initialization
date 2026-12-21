# herdr watchdog: keeps the herdr server in the interactive desktop session at
# normal (unelevated) integrity, without changing how herdr is used.
#
# Started once at logon by the scheduled task "HerdrWatchdog" (highest
# privileges, interactive). It checks every minute; after N healthy checks in a
# row it exits and nothing runs again until the next logon.
#
# An SSH `herdr --remote` attach spawns the server itself through WMI: that
# server lands in session 0 and, over SSH, is elevated, so desktop applications
# are unavailable and normal terminals cannot attach. When that happens and no
# agent is working, this script stops it and starts the desktop server through
# the "HerdrDesktopServer" task (limited rights, interactive session).
param([switch]$DryRun, [int]$HealthyChecksToStop = 10, [int]$IntervalSeconds = 60,
      [int]$MaxHours = 12)

$ErrorActionPreference = 'Continue'
$log = Join-Path $env:APPDATA 'herdr\session-guard.log'
New-Item -ItemType Directory -Path (Split-Path -Parent $log) -Force | Out-Null
function Write-WatchLog($m) { "$(Get-Date -Format o) watchdog: $m" | Add-Content -Path $log -Encoding utf8 }

$herdr = Join-Path $env:USERPROFILE '.herdr\packages\standalone\current\herdr.exe'
if (-not (Test-Path $herdr)) { $herdr = (Get-Command herdr -ErrorAction SilentlyContinue).Source }
if (-not $herdr) { Write-WatchLog 'herdr.exe not found'; exit 1 }

$desktopSession = (Get-Process -Id $PID).SessionId
if ($desktopSession -eq 0) { Write-WatchLog 'not in a desktop session; exiting'; exit 0 }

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
        $n = @($j.result.agents | Where-Object { $_.agent_status -eq 'working' }).Count
        # An agent that is "done"/"idle" can still run background jobs (tests over
        # ssh, python, node). Count those as busy so a restart never kills them.
        $n + (Get-BackgroundJobCount)
    } catch { -1 }
}

function Get-BackgroundJobCount {
    $all = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $srv = @($all | Where-Object { $_.Name -eq 'herdr.exe' -and $_.CommandLine -match '\sserver(\s|$)' })
    if ($srv.Count -eq 0) { return 0 }
    $byParent = $all | Group-Object ParentProcessId -AsHashTable -AsString
    $queue = [System.Collections.Generic.Queue[int]]::new()
    foreach ($s in $srv) { $queue.Enqueue([int]$s.ProcessId) }
    $busy = 0
    while ($queue.Count -gt 0) {
        $id = $queue.Dequeue()
        if (-not $byParent -or -not $byParent.ContainsKey("$id")) { continue }
        foreach ($c in $byParent["$id"]) {
            # MCP helpers (node/python) stay up all the time, so match on the job itself
            if ($c.Name -eq 'ssh.exe' -or
                ($c.Name -in 'python.exe', 'py.exe', 'uv.exe', 'pytest.exe' -and $c.CommandLine -match 'pytest|nuc\.py|pytest_gate') -or
                ($c.Name -eq 'node.exe' -and $c.CommandLine -match 'e2e|puppeteer|playwright')) { $busy++ }
            $queue.Enqueue([int]$c.ProcessId)
        }
    }
    $busy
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

# One check. Returns $true when the server is healthy (in the desktop session).
function Invoke-Check {
    $srv = Get-HerdrServer
    if ($srv.Count -eq 0) {
        if ($DryRun) { Write-Host 'no server: would start the desktop server'; return $false }
        $s = Start-DesktopServer
        Write-WatchLog "no server; started desktop server -> PID $($s.ProcessId) session $($s.SessionId)"
        return $false
    }
    # Healthy = in the desktop session AND started under a (headless) console host.
    # A server without a console makes every command it runs (status bar, hooks)
    # open its own console window, which flashes on the desktop.
    $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$($srv[0].ParentProcessId)" -ErrorAction SilentlyContinue
    $hasConsole = $parent -and $parent.Name -eq 'conhost.exe'
    if ($srv[0].SessionId -eq $desktopSession -and $hasConsole) { return $true }

    $working = Get-WorkingAgentCount
    if ($DryRun) { Write-Host "server PID $($srv[0].ProcessId) in session $($srv[0].SessionId), console host: $hasConsole; working agents: $working; would restart when 0"; return $false }
    if ($working -ne 0) { return $false }   # busy or unreachable: try again next round

    Write-WatchLog "server PID $($srv[0].ProcessId) in session $($srv[0].SessionId) (console host: $hasConsole); restarting it in the desktop session"
    & $herdr server stop 2>$null | Out-Null
    $t = (Get-Date).AddSeconds(20)
    while ((Get-HerdrServer).Count -gt 0 -and (Get-Date) -lt $t) { Start-Sleep -Milliseconds 300 }
    Get-HerdrServer | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    $s = Start-DesktopServer
    Write-WatchLog "restarted -> PID $($s.ProcessId) session $($s.SessionId)"
    return $false
}

if ($DryRun) {
    if (Invoke-Check) { Write-Output "server in desktop session $desktopSession (healthy)" }
    exit 0
}

$healthy = 0
$deadline = (Get-Date).AddHours($MaxHours)
while ((Get-Date) -lt $deadline) {
    if (Invoke-Check) { $healthy++ } else { $healthy = 0 }
    if ($healthy -ge $HealthyChecksToStop) {
        Write-WatchLog "$HealthyChecksToStop healthy checks in a row; exiting until next logon"
        exit 0
    }
    Start-Sleep -Seconds $IntervalSeconds
}
Write-WatchLog "gave up after $MaxHours h without $HealthyChecksToStop healthy checks in a row"
