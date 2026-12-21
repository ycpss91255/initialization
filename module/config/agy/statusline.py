#!/usr/bin/env -S python3 -I
# Antigravity CLI (agy) statusline renderer, dropped by
# module/agy-config.module.sh. Reads the agy statusline JSON payload on stdin
# and prints the same two-row layout as the shipped ccstatusline config:
#   model (effort) | Ctx <pct> | Usage: 7d <pct> ↻ <reset>
#   cwd | git-branch | (+ins,-dels)
# Missing or malformed fields are skipped instead of failing the render.
import json
import os
import subprocess
import sys

CYAN, GREY, WHITE, YELLOW, BLUE, MAGENTA = 30, 59, 252, 178, 26, 133


def c(code, s):
    return f"\033[38;5;{code}m{s}\033[39m"


SEP = c(GREY, " | ")


def obj(v):
    return v if isinstance(v, dict) else {}


def num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def dur(sec):
    sec = int(sec)
    if sec >= 86400:
        return f"{sec // 86400}d"
    if sec >= 3600:
        return f"{sec // 3600}h"
    return f"{sec // 60}m"


def short_path(cwd):
    home = os.path.expanduser("~")
    if os.sep == "\\":  # Windows: C:\Users\me\x -> C:/Users/me/x
        home, cwd = home.replace("\\", "/"), cwd.replace("\\", "/")
    if cwd == home or cwd.startswith(home + "/"):
        cwd = "~" + cwd[len(home):]
    parts = cwd.split("/")
    # fish-style: abbreviate every directory except the last to one char.
    return "/".join(
        p[:1] if i < len(parts) - 1 and p not in ("", "~") and p[1:] != ":" else p
        for i, p in enumerate(parts)
    )


def git(cwd, *args):
    try:
        return subprocess.run(
            ["git", "-C", cwd, *args], capture_output=True, text=True, timeout=2
        ).stdout.strip()
    except Exception:
        return ""


def row1(d):
    out = [c(CYAN, obj(d.get("model")).get("display_name") or "?")]
    ctx = num(obj(d.get("context_window")).get("used_percentage"))
    if ctx is not None:
        out.append(c(GREY, "Ctx ") + c(WHITE, f"{int(ctx)}%"))
    wk = obj(obj(d.get("quota")).get("gemini-weekly"))
    rem = num(wk.get("remaining_fraction"))
    if rem is not None:
        s = c(GREY, "Usage: 7d ") + c(YELLOW, f"{round((1 - rem) * 100)}%")
        reset = num(wk.get("reset_in_seconds"))
        if reset:
            s += c(CYAN, " ↻ " + dur(reset))
        out.append(s)
    return SEP.join(out)


def row2(d):
    cwd = obj(d.get("workspace")).get("current_dir") or d.get("cwd") or os.getcwd()
    out = [c(BLUE, short_path(cwd))]
    branch = git(cwd, "symbolic-ref", "--short", "-q", "HEAD") or git(
        cwd, "rev-parse", "--short", "HEAD"
    )
    if branch:
        out.append(c(MAGENTA, "⎇ " + branch))
        ins = dels = 0
        for args in (("diff", "--numstat"), ("diff", "--cached", "--numstat")):
            for line in git(cwd, *args).splitlines():
                a, b = (line.split("\t") + ["", ""])[:2]
                ins += int(a) if a.isdigit() else 0
                dels += int(b) if b.isdigit() else 0
        out.append(c(YELLOW, f"(+{ins},-{dels})"))
    return SEP.join(out)


def main():
    try:
        d = obj(json.load(sys.stdin))
    except Exception:
        d = {}
    print(row1(d))
    print(row2(d))


if __name__ == "__main__":
    main()
