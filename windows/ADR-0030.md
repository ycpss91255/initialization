# ADR-0030: Keep the Windows herdr watchdog outside the Ubuntu engine

- **Status:** Accepted
- **Date:** 2026-12-10

## Context

I run herdr on Windows and attach over SSH. Windows Task Scheduler can start
the server at normal integrity in my interactive desktop session and run a
separate elevated watchdog to recover an idle server started in session 0.

## Decision

I keep the watchdog, desktop launcher, and installer together in the
platform-named `windows/` directory. PowerShell gives these scripts direct
access to Windows Task Scheduler and process session IDs. I install them
explicitly from Windows PowerShell. The Bash engine, module lifecycle, and
Docker test workflow in ADR-0003 and ADR-0004 remain scoped to Ubuntu.

## Consequences

I document installation and removal in `windows/README.md`. The Windows
verification runs include PowerShell parsing, scheduler XML validation,
and a watchdog dry run from the desktop session.
