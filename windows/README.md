# Windows herdr watchdog

I use this watchdog to keep the herdr server in my Windows desktop session at
normal integrity. An SSH attach with `herdr --remote` can start the server
through WMI in session 0, where desktop terminals cannot attach.

## Install

I run the installer from Windows PowerShell opened as Administrator under
the same account that runs herdr. I install herdr first. The scripts look
for the standalone executable under
`%USERPROFILE%\.herdr\packages\standalone\current` and then on `PATH`.

From this directory, I run:

```powershell
.\install.ps1
```

I install two hidden PowerShell actions for my interactive logon. The installer
copies their scripts to `%USERPROFILE%` and removes the legacy
`HerdrSessionGuard` value from my HKCU Run key.

| Task | Run level | Schedule |
| --- | --- | --- |
| `HerdrDesktopServer` | Limited | At logon |
| `HerdrWatchdog` | Highest | At logon with a one-minute delay, then every minute |

At logon the desktop task starts `herdr server` hidden if no server is running.
The watchdog starts it if it is missing. If the server is outside the desktop
session, the watchdog waits until the agent query reports zero working agents.
It stops the server, terminates any remaining off-desktop server processes, and
runs the desktop task. The SSH client can then reconnect.

After 10 consecutive healthy checks the watchdog remains idle for the rest
of the boot. I can inspect its boot-keyed counter in
`%APPDATA%\herdr\watchdog-state.json` and its log in
`%APPDATA%\herdr\session-guard.log`.

## Verify

I can validate the task definitions and inspect what the watchdog would do
from elevated Windows PowerShell on my desktop. These commands leave the
registered tasks and watchdog state intact:

```powershell
.\install.ps1 -ValidateOnly
.\herdr-watchdog.ps1 -DryRun
```

## Uninstall

I run `.\install.ps1 -Uninstall` from elevated Windows PowerShell. This removes
both tasks, the installed script copies, and the watchdog state. It leaves my
herdr installation, running server, and log available.

See the [layout decision](ADR-0030.md) and [changelog](CHANGELOG.md).
