#!/usr/bin/env bash
# shellcheck disable=SC2034  # module metadata vars (NAME / DESCRIPTION / CATEGORY / TAGS / ...) consumed by engine post-source — https://www.shellcheck.net/wiki/SC2034
# module/fish.module.sh — fish shell 4 + fisher plugins + user config

# ── Dual-mode header ────────────────────────────────────────────────────────
MODULE_STANDALONE="true"
[[ "${BASH_SOURCE[0]:-}" != "${0:-}" ]] && MODULE_STANDALONE="false"
if [[ "${MODULE_STANDALONE}" == "true" ]]; then
    # shellcheck source=../lib/module_bootstrap.sh
    source "${LIB_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../lib" && pwd -P)}/module_bootstrap.sh"
    module_bootstrap
fi
# Static-analysis hint (never executed: the guard is always false; wrapped in
# kcov-exclude so the dead line is not counted against coverage). module_bootstrap
# sources the lib helpers at runtime, but shellcheck cannot trace that 2-level
# dynamic source — this guarded line lets `shellcheck -x` follow module_helper.sh
# so it sees the metadata + archetype vars below are used externally (avoids SC2034).
# kcov-exclude-start
# shellcheck source=../lib/module_helper.sh
[[ -n "${__module_lint_hint:-}" ]] && source "${LIB_DIR}/module_helper.sh"
# kcov-exclude-end

# ── Metadata ────────────────────────────────────────────────────────────────
NAME="fish"
VERSION_PROVIDED="ppa-managed"
CATEGORY="recommended"
TAGS=("shell" "fish")
HOMEPAGE="https://fishshell.com/"
declare -gA DESCRIPTION=(
    [en]="fish shell 4 + fisher plugins + tide prompt + user config"
    [zh-TW]="fish shell 4 + fisher plugins + tide prompt + 個人設定"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Default shell switched to fish. Open a new terminal to start using it."
    [zh-TW]="預設 shell 已切換到 fish,請打開新終端機開始使用。"
)
declare -gA WARN_MESSAGE=(
    [en]="install runs 'chsh -s fish' for the current user."
    [zh-TW]="install 會執行 'chsh -s fish' 切換預設 shell。"
)
SUPPORTED_UBUNTU=("22.04" "24.04" "26.04")
SUPPORTED_PLATFORMS=("desktop" "server" "wsl")
DEPENDS_ON=("curl" "shell")
CONFLICTS_WITH=()
SUPPORTS_USER_HOME=false
RISK_LEVEL="medium"
REBOOT_REQUIRED=false
INSTALL_TARGET_DEFAULT="sudo"
TEST_VERIFY_CMD="command -v fish && fish --version"

APT_PKGS=("fish" "xclip")
APT_PPA="ppa:fish-shell/release-4"
CONFIG_PATHS=("${HOME}/.config/fish")

module_use_apt_archetype

# Override install: archetype adds PPA + installs pkgs, then drop config +
# install fisher plugins + chsh.
install() {
    module_default_apt_install || return $?
    module_dryrun_guard install "drop fish config + install fisher plugins + configure tide + chsh" && return 0
    _install_fish_config
    _install_fisher_plugins
    _configure_tide_prompt
    _switch_default_shell_to_fish
}

upgrade() {
    module_default_apt_upgrade || return $?
    module_dryrun_guard upgrade "re-install fisher plugins" && return 0
    _install_fisher_plugins
}

detect() {
    command -v apt-get >/dev/null 2>&1
}
is_recommended() {
    ! is_installed
}

# ── Private helpers ─────────────────────────────────────────────────────────
# Drops module/config/fish/ (config.fish, conf.d/, functions/, completions/)
# into ~/.config/fish. conf.d/tide_prune.fish erases the _tide_prompt_<pid>
# universal variables Tide leaks for killed shells (issue #490); it prunes
# only those variables and leaves Tide itself installed. Like every shipped
# file it stays on remove and goes with ~/.config/fish (CONFIG_PATHS) on purge.
_install_fish_config() {
    local _src="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/fish"
    [[ -d "${_src}" ]] || { log_warn "[${NAME}] fish config dir missing: ${_src}"; return 0; }
    if [[ -d "${HOME}/.config/fish" ]] && declare -F backup_file >/dev/null 2>&1; then
        backup_file "${HOME}/.config/fish" || true
    fi
    # Merge the contents into ~/.config/fish. `cp -r <src> <existing-dir>` would
    # nest the tree as ~/.config/fish/fish (fish itself or another tool, e.g.
    # herdr's conf.d snippet, usually creates the dir first), leaving
    # config.fish unloaded.
    mkdir -p "${HOME}/.config/fish"
    cp -a "${_src}/." "${HOME}/.config/fish/"
    log_info "[${NAME}] dropped fish config -> ${HOME}/.config/fish"
}

_install_fisher_plugins() {
    command -v fish >/dev/null 2>&1 || { log_warn "[${NAME}] fish not on PATH yet"; return 0; }
    local _fisher_url="https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish"
    fish -c "curl -fsSL --retry 3 '${_fisher_url}' | source && fisher install jorgebucaran/fisher" \
        || { log_warn "[${NAME}] fisher bootstrap failed"; return 0; }
    fish -c "fisher install \
        jorgebucaran/autopair.fish \
        markcial/upto \
        edc/bass \
        kidonng/zoxide.fish \
        PatrickF1/fzf.fish \
        IlanCosman/tide@v6 \
        meaningful-ooo/sponge \
        2m/fish-history-merge \
        oh-my-fish/plugin-pj" || log_warn "[${NAME}] fisher install plugins partial fail"
}

# Apply the Tide prompt look non-interactively. Tide keeps its look in fish
# universal variables (machine-local, not versioned), so it has to be
# regenerated on every fresh install. Install only: upgrade must not reset a
# prompt the user has since adjusted. Never fatal.
_configure_tide_prompt() {
    command -v fish >/dev/null 2>&1 || { log_warn "[${NAME}] fish not on PATH; skip tide configure"; return 0; }
    fish -c "fisher list 2>/dev/null | string match -qi 'IlanCosman/tide*'" \
        || { log_warn "[${NAME}] tide plugin not installed; skip tide configure"; return 0; }
    fish -c "tide configure --auto \
        --style=Classic \
        --prompt_colors='True color' \
        --classic_prompt_color=Light \
        --show_time='24-hour format' \
        --classic_prompt_separators=Angled \
        --powerline_prompt_heads=Sharp \
        --powerline_prompt_tails=Flat \
        --powerline_prompt_style='Two lines, character' \
        --prompt_connection=Solid \
        --powerline_right_prompt_frame=No \
        --prompt_connection_andor_frame_color=Light \
        --prompt_spacing=Sparse \
        --icons='Many icons' \
        --transient=Yes" >/dev/null 2>&1 \
        || log_warn "[${NAME}] tide configure failed; prompt keeps Tide defaults"
}

_switch_default_shell_to_fish() {
    local _fish_path
    _fish_path="$(command -v fish 2>/dev/null || true)"
    [[ -n "${_fish_path}" ]] || { log_warn "[${NAME}] fish missing — cannot chsh"; return 0; }
    if have_sudo_access 2>/dev/null; then
        sudo chsh -s "${_fish_path}" "${USER}" \
            || log_warn "[${NAME}] chsh failed; user must run it manually"
    else
        log_warn "[${NAME}] no sudo: cannot chsh; run 'chsh -s ${_fish_path}' manually"
    fi
}

# ── Standalone footer ───────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
