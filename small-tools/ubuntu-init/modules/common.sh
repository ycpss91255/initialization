#!/bin/bash
#
# modules/common.sh
# Shared start of every ubuntu-init script (create/delete/rename and the
# modules/*.sh helpers). Sourced right after `set -euo pipefail`, never run
# directly:
#
#   source "$(dirname "${BASH_SOURCE[0]}")/modules/common.sh"   # top-level scripts
#   source "$(dirname "${BASH_SOURCE[0]}")/common.sh"           # modules/*.sh
#
# Provides:
#   - terminal focus reporting turned off (tmux + fish focus events)
#   - flush_stdin, sanitize, NAME_RE
#   - self_elevate ARGS...      re-exec the calling script via sudo if not root
#   - read_password_starred     '*' per character, backspace support
#   - ask_new_password USER     password + confirmation -> NEW_PASSWORD
#   - choose_target             "which machine?" prompt for the account scripts

[[ -n "${_UI_COMMON_LOADED:-}" ]] && return 0
_UI_COMMON_LOADED=1

# Disable terminal "focus reporting" (DECSET 1004) before doing anything else.
# Otherwise, under tmux (focus-events on) + fish, focus-in/out sequences like
# ESC[I leak into our interactive reads (and show up around the sudo password
# prompt). This runs BEFORE self-elevation so focus events are already off
# while sudo asks for the password. Terminal modes survive exec, so the
# re-exec'd copy inherits it. The interactive shell re-enables it on its next
# prompt.
if [[ -t 1 ]]; then
    printf '\e[?1004l'
fi

# Username rule: lowercase letter or underscore first; then lowercase letters /
# digits / underscore / hyphen.
# shellcheck disable=SC2034  # used by the scripts that source this file
NAME_RE='^[a-z_][a-z0-9_-]*$'

# Drain any input already buffered on the terminal (e.g. a focus-event sequence
# queued before we could disable focus reporting) so it can't pollute a read.
flush_stdin() {
    [[ -t 0 ]] || return 0
    local _trash
    while read -r -t 0.05 -n 4096 _trash 2>/dev/null; do :; done
    return 0
}

# Strip terminal escape sequences (e.g. focus-event sequences like ESC[I that a
# terminal can inject into an interactive read), stray control chars and
# whitespace.
sanitize() {
    printf '%s' "$1" | sed -E $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g' | tr -d '[:cntrl:][:space:]'
}

# self_elevate ARGS...: if not root, re-exec the calling script via sudo with
# ARGS, so the user can simply run ./script.sh without typing sudo.
self_elevate() {
    [[ "$(id -u)" -ne 0 ]] || return 0
    if ! command -v sudo &>/dev/null; then
        echo "錯誤:需要 root 權限,但系統沒有安裝 sudo。請改用 root 執行。" >&2
        exit 1
    fi
    echo "==> 需要 root 權限,將透過 sudo 重新執行(可能會要求輸入密碼)"
    exec sudo -- "$0" "$@"
}

# read_password_starred PROMPT: read a password one character at a time,
# echoing '*' per character typed (like the Ubuntu installer), with backspace
# support. Sets PASSWORD_INPUT; never echoes the real characters.
# Returns 1 if input ended (EOF) before Enter was pressed.
read_password_starred() {
    local prompt="$1" pw="" char
    printf '%s' "$prompt"
    while :; do
        if ! IFS= read -r -s -n 1 char; then
            printf '\n'; PASSWORD_INPUT="$pw"; return 1
        fi
        # Enter -> read hands back an empty char; stop.
        [[ -n "$char" ]] || break
        # Backspace / Delete
        if [[ "$char" == $'\x7f' || "$char" == $'\x08' ]]; then
            if [[ -n "$pw" ]]; then
                pw="${pw%?}"
                printf '\b \b'
            fi
            continue
        fi
        pw+="$char"
        printf '*'
    done
    printf '\n'
    PASSWORD_INPUT="$pw"
}

# ask_new_password USERNAME [retry]: ask for USERNAME's new password twice.
# Sets NEW_PASSWORD. Without retry a mismatch / empty password exits 1; with
# retry=1 it asks again until valid. Running out of input (EOF) always exits 1.
ask_new_password() {
    local user="$1" retry="${2:-0}" pw1 pw2
    while :; do
        flush_stdin
        read_password_starred "請輸入 '$user' 的密碼: " || { echo "錯誤:沒有輸入密碼(EOF),已中止" >&2; exit 1; }
        pw1="$PASSWORD_INPUT"
        if [[ -z "$pw1" ]]; then
            echo "錯誤:密碼不可為空白" >&2
            [[ "$retry" -eq 1 ]] && continue
            exit 1
        fi
        read_password_starred "請再次確認密碼: " || { echo "錯誤:沒有輸入密碼(EOF),已中止" >&2; exit 1; }
        pw2="$PASSWORD_INPUT"
        PASSWORD_INPUT=""
        if [[ "$pw1" == "$pw2" ]]; then
            # shellcheck disable=SC2034  # read by the caller
            NEW_PASSWORD="$pw1"
            return 0
        fi
        echo "錯誤:兩次輸入的密碼不一致" >&2
        [[ "$retry" -eq 1 ]] || exit 1
        echo "請重新輸入。" >&2
    done
}

# choose_target: for create/delete/rename. Uses the caller's HOSTS, LOCAL,
# SURVEY, ORIG_ARGS and SCRIPT_DIR; sets REMOTE=1 for remote mode.
# No --host / --local on an interactive terminal -> ask where to run (like the
# ldap scripts). Enter = this machine; the sudo re-exec then gets --local so it
# doesn't ask again. Piped / non-interactive runs stay local without asking.
choose_target() {
    if [[ ${#HOSTS[@]} -gt 0 && "$LOCAL" -eq 1 ]]; then
        echo "錯誤:--host 和 --local 不能同時使用" >&2; exit 2
    fi
    REMOTE=0
    [[ ${#HOSTS[@]} -eq 0 ]] || REMOTE=1
    if [[ "$REMOTE" -eq 0 && "$LOCAL" -eq 0 && "$SURVEY" -eq 0 && -t 0 && -f "$SCRIPT_DIR/modules/remote.sh" ]]; then
        # shellcheck source-path=SCRIPTDIR source=remote.sh
        source "$SCRIPT_DIR/modules/remote.sh"
        if r_pick_target; then REMOTE=1; else ORIG_ARGS+=(--local); fi
    fi
    if [[ "$REMOTE" -eq 1 && ! -f "$SCRIPT_DIR/modules/remote.sh" ]]; then
        echo "錯誤:遠端模式需要同目錄下的 modules/remote.sh(請使用完整的 ubuntu-init 目錄)" >&2; exit 1
    fi
    return 0
}
