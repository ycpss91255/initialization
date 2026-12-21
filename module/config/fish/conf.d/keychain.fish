if status is-interactive; and command -q keychain; and test -r ~/.ssh/config
    # ~/.ssh/config plus the config.d/*.conf drop-ins it includes (ssh-config
    # module); host entries and their IdentityFile lines usually live there.
    # `set` drops an unmatched glob instead of failing the command.
    set -l files ~/.ssh/config ~/.ssh/config.d/*.conf
    set -l keys (awk 'tolower($1) == "identityfile" {sub(/^~/, ENVIRON["HOME"], $2); print $2}' $files | sort -u)
    if test (count $keys) -gt 0
        set -l marker $XDG_RUNTIME_DIR/keychain.shown
        if test -n "$XDG_RUNTIME_DIR"; and not test -e $marker
            SHELL=fish keychain --eval $keys | source
            touch $marker 2>/dev/null
        else
            SHELL=fish keychain --quiet --eval $keys | source
        end
    end
end
