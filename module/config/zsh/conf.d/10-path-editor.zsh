# PATH + EDITOR (fish: config.fish _user_bin_path / _setup_editor)
typeset -U path PATH
path=("$HOME/.local/bin" "$HOME/bin" $path)

# Legacy git-clone fzf install (fish: fisher_plugins.fish adds ~/.fzf/bin).
[[ -d "$HOME/.fzf/bin" ]] && path=("$HOME/.fzf/bin" $path)

# Candidate editors, first one found wins; nvim opens files in tabs.
() {
    local _cmd
    for _cmd in nvim vim nano; do
        if (( $+commands[$_cmd] )); then
            if [[ "$_cmd" == nvim ]]; then
                export EDITOR="nvim -p"
            else
                export EDITOR="$_cmd"
            fi
            break
        fi
    done
}

# plugin-pj: directories that hold projects (existing ones only, deduped).
() {
    local _d
    local -a _targets=()
    for _d in ${(z)PROJECT_PATHS} "$HOME/Desktop" "$HOME/src"; do
        [[ -d "$_d" && ${_targets[(Ie)$_d]} -eq 0 ]] && _targets+=("$_d")
    done
    export PROJECT_PATHS="${(j: :)_targets}"
}
