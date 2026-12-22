# atuin: shared shell history, filtered to the current directory by default (initialization#481)
# Deployed by module/atuin.module.sh to ~/.config/fish/conf.d/zz-atuin.fish.
# Up / Ctrl+R: commands run in this directory. Alt+R: search all history.
# Inside the search, Ctrl+R cycles the filter (global / host / session / directory).
# Config: ~/.config/atuin/config.toml. Remove this file to go back to plain fish history.
# Named zz- so it loads after fzf.fish and takes Ctrl+R over from fzf history search.
if status is-interactive; and command -q atuin
    # atuin 18.8 still emits `bind -k`, which fish 4 rejects, so bind the keys here instead
    atuin init fish --disable-up-arrow --disable-ctrl-r | source
    bind ctrl-r _atuin_search
    bind alt-r '_atuin_search --filter-mode global'
    bind up _atuin_bind_up
    if bind -M insert >/dev/null 2>&1
        bind -M insert ctrl-r _atuin_search
        bind -M insert alt-r '_atuin_search --filter-mode global'
        bind -M insert up _atuin_bind_up
    end
end
