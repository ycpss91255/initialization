# Plugins. apt provides the first two; zsh-completions is on $fpath already
# (see .zshrc). Sourced at top level (not inside a function) as upstream
# expects. syntax-highlighting MUST be sourced last.
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
[[ -r /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]] \
    && source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
[[ -r /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]] \
    && source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
