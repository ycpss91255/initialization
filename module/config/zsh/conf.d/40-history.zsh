# History (fish: built in + fish-history-merge + sponge).
: "${HISTFILE:=$HOME/.zsh_history}"
HISTSIZE=50000
SAVEHIST=50000
# HIST_IGNORE_ALL_DUPS (not just _DUPS): drops the in-memory copy that
# zshaddhistory keeps for failed-or-pending lines when the real entry arrives.
setopt SHARE_HISTORY HIST_IGNORE_ALL_DUPS HIST_IGNORE_SPACE HIST_REDUCE_BLANKS

# sponge: a failed command stays in this session's history (Up-arrow to fix and
# retry) but is never written to HISTFILE. zshaddhistory returning 2 keeps the
# line in memory only; the precmd hook below re-adds it once we know it exited
# 0 and appends it to HISTFILE immediately (fc -AI). Other sessions' lines are
# imported by SHARE_HISTORY itself before each prompt in zle: do NOT also call
# `fc -RI` here, it resets the history position and breaks Up / prefix search.
typeset -g _zsh_hist_pending=""
zshaddhistory() {
    _zsh_hist_pending="${1%%$'\n'}"
    return 2
}
_zsh_hist_commit() {
    local rc=$?                       # must be the first statement
    local line="$_zsh_hist_pending"
    _zsh_hist_pending=""
    if [[ -n "${line//[[:space:]]/}" && "$line" != ' '* ]]; then
        if (( rc == 0 )); then
            print -sr -- "$line"
            fc -AI
        fi
    fi
    return $rc                        # keep $? intact for the prompt
}
# First in the list so $? is still the command's status.
precmd_functions=(_zsh_hist_commit ${precmd_functions:#_zsh_hist_commit})
