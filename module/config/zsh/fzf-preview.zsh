#!/usr/bin/env zsh
# Preview helpers for the fzf widgets (fish: fzf.fish _fzf_preview_* functions).
# fzf runs preview commands in a subshell where autoloaded functions do not
# exist, so they live in this standalone script:
#   fzf-preview.zsh file <path...>      file / directory / symlink preview
#   fzf-preview.zsh changed '<git status --short line>'
#   fzf-preview.zsh var <name> <dumpfile>
#   fzf-preview.zsh hist '<NUM<TAB>time │ command>'
emulate -L zsh
setopt EXTENDED_GLOB

_color() { print -n -- $'\e['"$1"m; }

_report_type() {
    _color 31; print -r -- "Cannot preview '$1': it is a $2."; _color 0
}

_preview_file() {
    local p="$*"
    if [[ -L "$p" ]]; then
        local target; target="$(realpath -- "$p" 2>/dev/null)"
        _color 33; print -r -- "'$p' is a symlink to '$target'."; _color 0
        _preview_file "$target"
    elif [[ -f "$p" ]]; then
        if (( $+commands[bat] )); then
            command bat --style=numbers --color=always -- "$p"
        elif (( $+commands[batcat] )); then
            command batcat --style=numbers --color=always -- "$p"
        else
            command cat -- "$p"
        fi
    elif [[ -d "$p" ]]; then
        command ls -A -F -- "$p"
    elif [[ -c "$p" ]]; then _report_type "$p" "character device file"
    elif [[ -b "$p" ]]; then _report_type "$p" "block device file"
    elif [[ -S "$p" ]]; then _report_type "$p" socket
    elif [[ -p "$p" ]]; then _report_type "$p" "named pipe"
    else print -u2 -r -- "$p doesn't exist."
    fi
}

_diff_header() {
    local bar="${(l:$(( ${#1} + 2 ))::─:)}"
    _color 33
    print -r -- "╭${bar}╮"
    print -r -- "│ $1 │"
    print -r -- "╰${bar}╯"
    _color 0
}

_preview_changed() {
    local line="$1" p idx wt
    p="${(Q)line[4,-1]}"
    idx="${line[1]}"; wt="${line[2]}"
    if [[ "$idx" == '?' ]]; then
        _diff_header Untracked
        _preview_file "$p"
    elif [[ "$idx$wt" == (DD|AU|UD|UA|DU|AA|UU) ]]; then
        _diff_header Unmerged
        git diff --color=always -- "$p"
    else
        if [[ "$idx" != ' ' ]]; then
            _diff_header Staged
            if [[ "$idx" == R ]]; then
                local orig="${p%% -> *}" new="${p##* -> }"
                git diff --staged --color=always -- "$orig" "$new"
                p="$new"
            else
                git diff --staged --color=always -- "$p"
            fi
        fi
        if [[ "$wt" != ' ' ]]; then
            _diff_header Unstaged
            git diff --color=always -- "$p"
        fi
    fi
}

# dump format written by the fzf-search-variables widget: "@@name" then the
# `typeset -p` output for that name.
_preview_var() {
    command awk -v n="@@$1" '$0 == n { on = 1; next } /^@@/ { on = 0 } on' "$2"
}

_preview_hist() {
    print -r -- "${${1#*$'\t'}#*│ }"
}

case "$1" in
    file)    shift; _preview_file "$@" ;;
    changed) _preview_changed "$2" ;;
    var)     _preview_var "$2" "$3" ;;
    hist)    _preview_hist "$2" ;;
    *)       print -u2 -r -- "usage: fzf-preview.zsh file|changed|var|hist ..."; exit 2 ;;
esac
