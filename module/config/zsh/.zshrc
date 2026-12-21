# ~/.config/zsh/.zshrc — init_ubuntu zsh module (minimal: no oh-my-zsh)
#
# Loaded from ~/.zshrc through a one-line marker the module appends. Layout:
#   .zshrc            options, fpath, compinit (cached), then conf.d/*.zsh
#   conf.d/NN-*.zsh   loaded in numeric order (plugins last, 90-*)
#   functions/        autoloaded, one function per file (file body = function)
#   completions/      #compdef files, put on $fpath before compinit
#   starship.toml     prompt (STARSHIP_CONFIG), replaces fish's tide

[[ -o interactive ]] || return 0

typeset -g ZSH_CONFIG_DIR="${${(%):-%x}:A:h}"
typeset -g ZSH_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/zsh"
typeset -g ZSH_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/zsh"
[[ -d "$ZSH_CACHE_DIR" ]] || mkdir -p "$ZSH_CACHE_DIR"

# ── Options (fish does these out of the box) ────────────────────────────────
setopt INTERACTIVE_COMMENTS   # pasted "cmd  # note" lines must not fail
setopt AUTO_CD                # typing a directory cd's into it, like fish
setopt NO_BEEP

# ── fpath: own completions + functions, zsh-completions (git clone) ─────────
fpath=("$ZSH_CONFIG_DIR/completions" "$ZSH_CONFIG_DIR/functions" $fpath)
[[ -d "$ZSH_DATA_DIR/zsh-completions/src" ]] && fpath=("$ZSH_DATA_DIR/zsh-completions/src" $fpath)

# ── compinit with a compdump cache ──────────────────────────────────────────
# EXTENDED_GLOB is required by the (#q...) glob qualifier below; without it the
# test is always true and every start pays a full compinit (~0.8s measured).
# It is scoped to this function on purpose: enabled globally it turns
# `git show HEAD^` into "no matches found".
_zsh_init_compinit() {
    setopt LOCAL_OPTIONS EXTENDED_GLOB
    local dump="$ZSH_CACHE_DIR/zcompdump-$ZSH_VERSION"
    autoload -Uz compinit
    if [[ -n "$dump"(#qN.mh+24) ]]; then
        compinit -d "$dump"          # missing or older than 24h: rebuild
    else
        compinit -C -d "$dump"       # fresh: skip the security/fpath scan
    fi
}
_zsh_init_compinit
unfunction _zsh_init_compinit

zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'   # case-insensitive
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"

# ── Autoload every function file ────────────────────────────────────────────
# Plain top-level loops (not anonymous functions): conf.d files run `typeset`
# and `source` plugins, which would otherwise become function-local and leave
# PATH/plugin state reset when the loop ends.
for _zsh_f in "$ZSH_CONFIG_DIR"/functions/*(N.:t); do
    autoload -Uz "$_zsh_f"
done

# ── conf.d/*.zsh in numeric order ───────────────────────────────────────────
for _zsh_f in "$ZSH_CONFIG_DIR"/conf.d/*.zsh(N); do
    source "$_zsh_f"
done
unset _zsh_f
