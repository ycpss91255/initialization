# fzf / zoxide / starship (fish: fzf.fish, zoxide.fish, tide).

# zoxide works without a line editor.
(( $+commands[zoxide] )) && eval "$(zoxide init zsh)"

# The prompt and the fzf bindings need zle, which only starts on a tty. Without one
# (`zsh -ic cmd` over ssh, editors, CI) `-o zle` is still true but both would
# print "can't change option: zle", so they are skipped there.
if [[ -o zle && -t 0 ]]; then
    # fzf key bindings live in 65-fzf.zsh (fzf.fish parity; fzf's stock zsh script is not used).

    # Prompt: one config file kept next to the rest of the zsh config.
    if (( $+commands[starship] )); then
        export STARSHIP_CONFIG="${STARSHIP_CONFIG:-$ZSH_CONFIG_DIR/starship.toml}"
        eval "$(starship init zsh)"
    fi
fi
