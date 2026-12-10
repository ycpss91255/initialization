# Install or remove the herdr tasks from an elevated Windows PowerShell.
[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Uninstall')]
    [switch]$Uninstall,

    [Parameter(Mandatory, ParameterSetName = 'Validate')]
    [switch]$ValidateOnly
)

$ErrorActionPreference = 'Stop'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $ValidateOnly -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Open Windows PowerShell as Administrator using the account that runs herdr.'
}

$taskScripts = [ordered]@{
    HerdrDesktopServer = '.herdr-desktop-server.ps1'
    HerdrWatchdog = '.herdr-watchdog.ps1'
}

if ($Uninstall) {
    foreach ($name in 'HerdrWatchdog', 'HerdrDesktopServer') {
        if (Get-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $name -TaskPath '\' -Confirm:$false
        }
    }

    $paths = foreach ($name in $taskScripts.Values) { Join-Path $env:USERPROFILE $name }
    $paths += Join-Path $env:APPDATA 'herdr\watchdog-state.json'
    foreach ($path in $paths) {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    }
    return
}

# conhost --headless starts PowerShell without creating a console window;
# -WindowStyle Hidden alone still flashes a window on every run.
$conhost = [Security.SecurityElement]::Escape((Join-Path $env:SystemRoot 'System32\conhost.exe'))
$powerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$sid = $identity.User.Value
$definitions = [ordered]@{}
foreach ($name in $taskScripts.Keys) {
    $destination = Join-Path $env:USERPROFILE $taskScripts[$name]
    $arguments = [Security.SecurityElement]::Escape(
        ('--headless "{0}" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{1}"' -f $powerShellPath, $destination)
    )
    $runLevel = 'LeastPrivilege'
    $repetition = ''
    $delay = ''
    if ($name -eq 'HerdrWatchdog') {
        $runLevel = 'HighestAvailable'
        $repetition = '<Repetition><Interval>PT1M</Interval></Repetition>'
        $delay = '<Delay>PT1M</Delay>'
    }

    $definitions[$name] = @"
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Triggers>
    <LogonTrigger>
      $repetition
      <UserId>$sid</UserId>
      $delay
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="HerdrUser">
      <UserId>$sid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>$runLevel</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <Priority>5</Priority>
  </Settings>
  <Actions Context="HerdrUser">
    <Exec>
      <Command>$conhost</Command>
      <Arguments>$arguments</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

if ($ValidateOnly) {
    $scheduler = New-Object -ComObject 'Schedule.Service'
    $scheduler.Connect()
    $folder = $scheduler.GetFolder('\')
    foreach ($name in $definitions.Keys) {
        # TASK_VALIDATE_ONLY (1), TASK_LOGON_INTERACTIVE_TOKEN (3).
        $folder.RegisterTask($name, $definitions[$name], 1, $null, $null, 3, $null) | Out-Null
        Write-Output "Validated $name."
    }
    return
}

foreach ($file in $taskScripts.Values) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file.TrimStart('.')) -Destination (Join-Path $env:USERPROFILE $file) -Force
}

foreach ($name in $definitions.Keys) {
    Register-ScheduledTask -TaskName $name -TaskPath '\' -Xml $definitions[$name] -Force | Out-Null
}

$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if ((Test-Path -LiteralPath $runKey) -and (Get-Item -LiteralPath $runKey).GetValueNames() -contains 'HerdrSessionGuard') {
    Remove-ItemProperty -LiteralPath $runKey -Name 'HerdrSessionGuard'
}
Write-Output 'Installed the herdr tasks. They start at the next interactive logon.'
