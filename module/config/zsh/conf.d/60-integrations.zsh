# fzf / zoxide / starship (fish: fzf.fish, zoxide.fish, tide).

# zoxide works without a line editor.
(( $+commands[zoxide] )) && eval "$(zoxide init zsh)"

# fzf bindings and the prompt need zle, which only starts on a tty. Without one
# (`zsh -ic cmd` over ssh, editors, CI) `-o zle` is still true but both would
# print "can't change option: zle", so they are skipped there.
if [[ -o zle && -t 0 ]]; then
    # fzf >= 0.48 prints its own zsh integration (Ctrl-T files, Ctrl-R history,
    # Alt-C cd). Older builds lack --zsh: skip with a hint instead of erroring.
    if (( $+commands[fzf] )); then
        if fzf --zsh >/dev/null 2>&1; then
            source <(fzf --zsh)
        elif [[ -z "${ZSH_QUIET_START:-}" ]]; then
            print -u2 -- "zsh: fzf too old for --zsh (need >= 0.48); key bindings skipped"
        fi
    fi

    # Prompt: one config file kept next to the rest of the zsh config.
    if (( $+commands[starship] )); then
        export STARSHIP_CONFIG="${STARSHIP_CONFIG:-$ZSH_CONFIG_DIR/starship.toml}"
        eval "$(starship init zsh)"
    fi
fi
