# History (fish: built in + fish-history-merge + sponge).
: "${HISTFILE:=$HOME/.zsh_history}"
HISTSIZE=50000
SAVEHIST=50000
setopt SHARE_HISTORY          # merge sessions (fish-history-merge)
setopt HIST_IGNORE_DUPS HIST_IGNORE_SPACE HIST_REDUCE_BLANKS

# sponge with SHELL_SPOKE_PURGE_ONLY_ON_EXIT=true: a failed command stays in
# this session's history (Up-arrow to fix and retry) but is never written to
# HISTFILE. zshaddhistory returning 2 keeps the line in memory only; the
# precmd hook below re-adds it for real once we know it exited 0.
typeset -g _zsh_hist_pending=""
zshaddhistory() {
    _zsh_hist_pending="${1%%$'\n'}"
    return 2
}
_zsh_hist_commit() {
    local rc=$?                       # must be the first statement
    local line="$_zsh_hist_pending"
    _zsh_hist_pending=""
    [[ -n "${line//[[:space:]]/}" ]] || return $rc
    [[ "$line" == ' '* ]] && return $rc          # HIST_IGNORE_SPACE
    (( rc == 0 )) && print -sr -- "$line"
    return $rc                        # keep $? intact for the prompt
}
# First in the list so $? is still the command's status.
precmd_functions=(_zsh_hist_commit ${precmd_functions:#_zsh_hist_commit})
