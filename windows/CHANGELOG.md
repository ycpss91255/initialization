# Changelog

## [Unreleased]

### Added

- I can install two interactive scheduled tasks to start herdr at logon
  and recover an idle server from session 0. The watchdog runs once per
  logon, checks every minute, and exits after 10 healthy checks in a row.
  Both tasks start without a console window.
- I can install a Windows-only Claude Code status line that starts one bash
  and one Node process per refresh, with no timer. See
  [claude-statusline](claude-statusline/README.md).
