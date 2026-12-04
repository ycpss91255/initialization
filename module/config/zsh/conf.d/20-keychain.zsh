# ssh-agent via keychain, keys taken from ~/.ssh/config IdentityFile lines
# (fish: conf.d/keychain.fish; bash: module/config/bash/keychain.bash).
_zsh_keychain_init() {
    (( $+commands[keychain] )) && [[ -r "$HOME/.ssh/config" ]] || return 0
    local -a keys
    keys=(${(f)"$(awk 'tolower($1) == "identityfile" {sub(/^~/, ENVIRON["HOME"], $2); print $2}' "$HOME/.ssh/config" | sort -u)"})
    (( ${#keys} )) || return 0
    # SHELL is forced: keychain picks the eval syntax from $SHELL, which is
    # still fish/bash when zsh runs alongside (not as the login shell).
    local marker="${XDG_RUNTIME_DIR:-}/keychain.shown"
    if [[ -n "${XDG_RUNTIME_DIR:-}" && ! -e "$marker" ]]; then
        eval "$(SHELL=/bin/zsh keychain --eval "${keys[@]}")"
        touch "$marker" 2>/dev/null
    else
        eval "$(SHELL=/bin/zsh keychain --quiet --eval "${keys[@]}")"
    fi
}
_zsh_keychain_init
unfunction _zsh_keychain_init
