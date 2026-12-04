# Aliases (fish: conf.d/alias.fish). Same guards, same targets.
alias ll='ls -l'
alias la='ls -la'
alias l='ls -l'

(( $+commands[eza] ))      && alias ls='eza'
if (( $+commands[nvim] )); then
    alias vim='nvim -p'
    alias view='nvim -R'
    # EDITOR is set in 10-path-editor.zsh
fi
(( $+commands[xdg-open] )) && alias xopen='xdg-open'
(( $+commands[bat] ))      && alias cat='bat'
(( $+commands[tree] ))     && alias tree='tree -C'
(( $+commands[yazi] ))     && alias yz='yazi'
