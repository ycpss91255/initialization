#!/usr/bin/env bash
# shellcheck disable=SC2034  # module metadata vars (NAME / DESCRIPTION / CATEGORY / TAGS / ...) consumed by engine post-source — https://www.shellcheck.net/wiki/SC2034
# module/zsh.module.sh — zsh + starship prompt + minimal plugins + user config  [archetype: apt, overridden]
#
# The zsh counterpart of fish.module.sh, installed ALONGSIDE fish (no
# CONFLICTS_WITH): minimal stack, no oh-my-zsh.
#   apt   zsh, zsh-autosuggestions, zsh-syntax-highlighting
#   git   zsh-completions -> ~/.local/share/zsh/zsh-completions
#   cfg   module/config/zsh -> ~/.config/zsh (merged with cp -a, never nested)
#   rc    one marker line appended to ~/.zshrc (existing content is kept)
# The default shell is NOT changed unless INIT_UBUNTU_ZSH_CHSH=1 is set.
#
# Standalone usage:
#   bash module/zsh.module.sh install [--dry-run]
#   INIT_UBUNTU_ZSH_CHSH=1 bash module/zsh.module.sh install
#
# Engine usage:
#   setup_ubuntu install zsh

# ── BEGIN: shared-bootstrap ─────────────────────────────────────────────────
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
# ── END: shared-bootstrap ───────────────────────────────────────────────────

# ── BEGIN: shared-metadata ──────────────────────────────────────────────────
NAME="zsh"
VERSION_PROVIDED="apt-managed"
CATEGORY="optional"
TAGS=("shell" "zsh")
HOMEPAGE="https://www.zsh.org/"
declare -gA DESCRIPTION=(
    [en]="zsh + starship prompt + autosuggestions/syntax-highlighting/completions + user config (fish stays; no chsh)"
    [zh-TW]="zsh + starship 提示列 + 自動建議/語法上色/補全 + 個人設定(與 fish 並存,不 chsh)"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Run 'zsh' to try it. The default shell was NOT changed; switch with: chsh -s \$(command -v zsh)"
    [zh-TW]="執行 'zsh' 即可試用。預設 shell 沒有改變;要切換請執行:chsh -s \$(command -v zsh)"
)
declare -gA WARN_MESSAGE=()
SUPPORTED_UBUNTU=("22.04" "24.04" "26.04")
SUPPORTED_PLATFORMS=("desktop" "server" "wsl")
DEPENDS_ON=("shell" "git" "starship")
CONFLICTS_WITH=()
SUPPORTS_USER_HOME=false
RISK_LEVEL="low"
REBOOT_REQUIRED=false
INSTALL_TARGET_DEFAULT="sudo"
TEST_VERIFY_CMD="command -v zsh && zsh --version"
# ── END: shared-metadata ────────────────────────────────────────────────────

# ── BEGIN: archetype-data ───────────────────────────────────────────────────
# zsh-completions is not packaged by Ubuntu; it is cloned (see below).
APT_PKGS=("zsh" "zsh-autosuggestions" "zsh-syntax-highlighting")
APT_PPA=""
CONFIG_PATHS=("${HOME}/.config/zsh" "${HOME}/.local/share/zsh" "${HOME}/.cache/zsh")
module_use_apt_archetype
# ── END: archetype-data ─────────────────────────────────────────────────────

# Marker appended to ~/.zshrc; purge removes exactly this line.
ZSH_RC_MARKER='# init_ubuntu:zsh'
ZSH_RC_LINE="[[ -r \"\${HOME}/.config/zsh/.zshrc\" ]] && source \"\${HOME}/.config/zsh/.zshrc\"  ${ZSH_RC_MARKER}"
ZSH_COMPLETIONS_REPO="https://github.com/zsh-users/zsh-completions"

# Override install: archetype installs the apt pkgs, then drop config, clone
# zsh-completions, wire ~/.zshrc, and (opt-in only) chsh.
install() {
    module_default_apt_install || return $?
    module_dryrun_guard install \
        "drop zsh config + clone zsh-completions + wire ~/.zshrc (chsh only if INIT_UBUNTU_ZSH_CHSH=1)" \
        && return 0
    _install_zsh_config
    _install_zsh_completions
    _wire_zshrc
    _warm_compdump
    _maybe_switch_default_shell_to_zsh
}

upgrade() {
    module_default_apt_upgrade || return $?
    module_dryrun_guard upgrade "update zsh-completions clone" && return 0
    _install_zsh_completions
    _warm_compdump
}

# purge: archetype purge (apt purge + CONFIG_PATHS), then drop the rc marker.
purge() {
    module_default_apt_purge || return $?
    module_dryrun_guard purge "remove the init_ubuntu marker line from ~/.zshrc" && return 0
    _unwire_zshrc
}

detect() {
    command -v apt-get >/dev/null 2>&1
}

# fish stays the recommended interactive shell; zsh is an opt-in alternative.
is_recommended() {
    return 1
}

# ── Private helpers ─────────────────────────────────────────────────────────
_install_zsh_config() {
    local _src="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/zsh"
    local _dst="${HOME}/.config/zsh"
    [[ -d "${_src}" ]] || { log_warn "[${NAME}] zsh config dir missing: ${_src}"; return 0; }
    if [[ -d "${_dst}" ]] && declare -F backup_file >/dev/null 2>&1; then
        backup_file "${_dst}" || true
    fi
    # Merge the contents into ~/.config/zsh. `cp -r <src> <existing-dir>` would
    # nest the tree as ~/.config/zsh/zsh and leave .zshrc unloaded (same
    # failure fish hit; see fish.module.sh).
    mkdir -p "${_dst}"
    cp -a "${_src}/." "${_dst}/"
    # The Claude session helper is shared with fish: one copy in the repo.
    local _helper="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/fish/_claude_sessions.py"
    if [[ -f "${_helper}" ]]; then
        cp -a "${_helper}" "${_dst}/_claude_sessions.py"
    else
        log_warn "[${NAME}] claude session helper missing: ${_helper} (claude-ls / claude-rm disabled)"
    fi
    log_info "[${NAME}] dropped zsh config -> ${_dst}"
}

# Rebuild the compdump now (inside ~/.cache/zsh only) so the first interactive
# shell does not pay the ~1s cold compinit. A fresh dump is trusted for 24h
# (compinit -C), so drop the old one first: completions shipped by this
# (re)install must register. Needs the wired ~/.zshrc; never fatal.
_warm_compdump() {
    rm -f "${HOME}"/.cache/zsh/zcompdump-*
    command -v zsh >/dev/null 2>&1 || return 0
    zsh -i -c 'exit' </dev/null >/dev/null 2>&1 \
        || log_warn "[${NAME}] compdump pre-warm failed (first shell will build it)"
    return 0
}

_install_zsh_completions() {
    command -v git >/dev/null 2>&1 || { log_warn "[${NAME}] git not on PATH; skipping zsh-completions"; return 0; }
    local _dir="${HOME}/.local/share/zsh/zsh-completions"
    if [[ -d "${_dir}/.git" ]]; then
        git -C "${_dir}" pull --ff-only --quiet \
            || log_warn "[${NAME}] zsh-completions update failed (kept the existing clone)"
        return 0
    fi
    mkdir -p "${HOME}/.local/share/zsh"
    git clone --depth 1 --quiet "${ZSH_COMPLETIONS_REPO}" "${_dir}" \
        || log_warn "[${NAME}] zsh-completions clone failed; completions still work without it"
    return 0
}

# Append the marker line to ~/.zshrc (create it if absent). Existing content is
# kept; running twice adds the line once.
_wire_zshrc() {
    local _rc="${HOME}/.zshrc"
    if [[ -f "${_rc}" ]] && grep -qF "${ZSH_RC_MARKER}" "${_rc}"; then
        return 0
    fi
    if [[ -f "${_rc}" ]] && declare -F backup_file >/dev/null 2>&1; then
        backup_file "${_rc}" || true
    fi
    printf '%s\n' "${ZSH_RC_LINE}" >> "${_rc}"
    log_info "[${NAME}] wired ${_rc} -> ~/.config/zsh/.zshrc"
}

_unwire_zshrc() {
    local _rc="${HOME}/.zshrc" _tmp
    [[ -f "${_rc}" ]] && grep -qF "${ZSH_RC_MARKER}" "${_rc}" || return 0
    _tmp="$(mktemp)"
    grep -vF "${ZSH_RC_MARKER}" "${_rc}" > "${_tmp}" || true
    cat "${_tmp}" > "${_rc}"   # cat-over keeps perms + inode
    rm -f "${_tmp}"
    log_info "[${NAME}] removed the init_ubuntu marker from ${_rc}"
}

# chsh is opt-in: fish and zsh coexist, and the default shell is the user's call.
_maybe_switch_default_shell_to_zsh() {
    if [[ "${INIT_UBUNTU_ZSH_CHSH:-}" != "1" ]]; then
        log_info "[${NAME}] default shell unchanged (set INIT_UBUNTU_ZSH_CHSH=1 or run: chsh -s \$(command -v zsh))"
        return 0
    fi
    local _zsh_path
    _zsh_path="$(command -v zsh 2>/dev/null || true)"
    [[ -n "${_zsh_path}" ]] || { log_warn "[${NAME}] zsh missing — cannot chsh"; return 0; }
    if have_sudo_access 2>/dev/null; then
        sudo chsh -s "${_zsh_path}" "${USER}" \
            || log_warn "[${NAME}] chsh failed; user must run it manually"
    else
        log_warn "[${NAME}] no sudo: cannot chsh; run 'chsh -s ${_zsh_path}' manually"
    fi
}

# ── BEGIN: shared-footer ────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
# ── END: shared-footer ──────────────────────────────────────────────────────
