# fzf key bindings, same set and behaviour as fzf.fish's defaults (the fish
# config installs PatrickF1/fzf.fish with no overrides):
#   Ctrl-Alt-F  files/dirs under the cwd (or the dir named by the token)  -> token
#   Ctrl-Alt-L  git log   (preview: git show)                             -> token
#   Ctrl-Alt-S  git status (preview: diff)                                -> token
#   Ctrl-R      history                                                   -> whole line
#   Ctrl-Alt-P  processes (preview: ps)                                   -> token
#   Ctrl-V      shell variables (preview: value/type)                     -> token
# Not installed: Ctrl-T / Alt-C / `**` completion (fzf's stock zsh script);
# fish has no such bindings either. Widgets: functions/fzf-search-*.
#
# Ctrl-Alt-<letter> arrives as ESC + control char (^[^F ...) in xterm-style
# terminals incl. Windows Terminal/WSL; the CSI-u form (^[[102;7u ...) is also
# bound for terminals running the kitty keyboard protocol.
# Ctrl-V no longer inserts the next key literally (quoted-insert); pasting is
# unaffected because terminals paste through bracketed paste (^[[200~ ... ^[[201~).
if [[ -o zle && -t 0 ]] && (( $+commands[fzf] )); then
    # ^S must reach zle for Ctrl-Alt-S (fish turns flow control off too).
    unsetopt FLOW_CONTROL
    () {
        local w k
        local -A keys=(
            fzf-search-directory  $'^[^F\n^[[102;7u'
            fzf-search-git-log    $'^[^L\n^[[108;7u'
            fzf-search-git-status $'^[^S\n^[[115;7u'
            fzf-search-history    $'^R'
            fzf-search-processes  $'^[^P\n^[[112;7u'
            fzf-search-variables  $'^V'
        )
        for w in ${(k)keys}; do
            autoload -Uz $w
            zle -N $w
            for k in ${(f)keys[$w]}; do
                bindkey -M emacs "$k" $w
                bindkey -M viins "$k" $w
            done
        done
    }
fi
