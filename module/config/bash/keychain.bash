# ssh-agent via keychain (shared with fish — see ~/.config/fish/conf.d/keychain.fish)
if [[ $- == *i* ]] && command -v keychain >/dev/null && [[ -r ~/.ssh/config ]]; then
    # ~/.ssh/config plus the config.d/*.conf drop-ins it includes (ssh-config
    # module); host entries and their IdentityFile lines usually live there.
    _keychain_files=("${HOME}/.ssh/config")
    for _keychain_f in "${HOME}"/.ssh/config.d/*.conf; do
        [[ -f "${_keychain_f}" ]] && _keychain_files+=("${_keychain_f}")
    done
    mapfile -t _keychain_keys < <(awk 'tolower($1) == "identityfile" {sub(/^~/, ENVIRON["HOME"], $2); print $2}' "${_keychain_files[@]}" | sort -u)
    if [[ ${#_keychain_keys[@]} -gt 0 ]]; then
        if [[ -n "${XDG_RUNTIME_DIR:-}" && ! -e "$XDG_RUNTIME_DIR/keychain.shown" ]]; then
            eval "$(SHELL=/bin/bash keychain --eval "${_keychain_keys[@]}")"
            touch "$XDG_RUNTIME_DIR/keychain.shown" 2>/dev/null
        else
            eval "$(SHELL=/bin/bash keychain --quiet --eval "${_keychain_keys[@]}")"
        fi
    fi
    unset _keychain_keys _keychain_files _keychain_f
fi
