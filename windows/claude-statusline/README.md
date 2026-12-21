# Claude Code status line on Windows

I use this instead of `module/config/claude/run-ccstatusline.sh`, which stays
the Ubuntu version. The output is the same.

## Why Windows needs its own version

Claude Code runs the status line through Git Bash on Windows. The Ubuntu
launcher then starts bash again, plus `sed`, every 30 seconds in every open
session.

Git Bash has a bug where its shared memory can be left half initialized
([git-for-windows/git#6368](https://github.com/git-for-windows/git/issues/6368)).
After that, every new bash waits 15 seconds and fails with
`add_item (...) failed, errno 1`. It clears only when no Git Bash process is
running, and the 30-second timer kept that from happening.

This version starts one bash, which runs one Node process, and has no timer.
Claude Code still refreshes it when the conversation changes. This makes the
bug less likely; it does not fix it.

## Install

I need Node.js and `npm install -g ccstatusline`. From this directory, I run:

```powershell
node install.mjs
```

It copies `statusline-windows.mjs` to `%USERPROFILE%\.claude` and sets only the
`statusLine` key in `settings.json`. It adds the ccstatusline layout from
`module/config/claude` if I have none.

## Recover from the error

1. Remove `statusLine` from `%USERPROFILE%\.claude\settings.json`.
2. Wait until no process under `C:\Program Files\Git` is running.
3. Start Git Bash to check it, then run the installer again.

## Hooks

Command hooks in `settings.json` also go through Git Bash unless they have
`args`. With `args`, Claude Code starts `command` directly, so I give the full
path of the `.exe` there.
