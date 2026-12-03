#!/usr/bin/env bash
# shellcheck disable=SC2034  # module metadata vars (NAME / DESCRIPTION / CATEGORY / TAGS / ...) consumed by engine post-source — https://www.shellcheck.net/wiki/SC2034
# module/ssh-config.module.sh — personal ~/.ssh/config drop + config.d/ drop-in layout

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
NAME="ssh-config"
VERSION_PROVIDED="1.0"
CATEGORY="optional"
TAGS=("config" "ssh" "dotfile")
HOMEPAGE=""
declare -gA DESCRIPTION=(
    [en]="Personal ~/.ssh/config bootstrap + config.d/*.conf drop-ins (per-site host alias and key map) + check_net helper"
    [zh-TW]="個人 ~/.ssh/config 起始檔 + config.d/*.conf 分檔(各場域 host alias 與金鑰對應)+ check_net 輔助工具"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Place private keys under ~/.ssh/ (modes 600) and put host entries in ~/.ssh/config.d/<NN>-<name>.conf."
    [zh-TW]="請將私鑰放入 ~/.ssh/(權限 600),host 設定請放在 ~/.ssh/config.d/<NN>-<name>.conf。"
)
declare -gA WARN_MESSAGE=(
    [en]="An existing ~/.ssh/config is treated as authoritative and left untouched (add 'Include config.d/*.conf' above your Host blocks yourself); the stub is dropped only when none exists."
    [zh-TW]="既有 ~/.ssh/config 視為權威來源、不會被覆寫(請自行在 Host 區塊上方加入 'Include config.d/*.conf');僅在不存在時才寫入範本。"
)
SUPPORTED_UBUNTU=("22.04" "24.04" "26.04")
SUPPORTED_PLATFORMS=("desktop" "server" "wsl" "container" "vm")
DEPENDS_ON=()
CONFLICTS_WITH=()
SUPPORTS_USER_HOME=true
RISK_LEVEL="low"
REBOOT_REQUIRED=false
INSTALL_TARGET_DEFAULT="user-home"
TEST_VERIFY_CMD="[ -r \"${HOME}/.ssh/config\" ]"

# ── Archetype C — config drop ────────────────────────────────────────────────
# Ships ONLY a safe placeholder stub (no real host data). The live
# ~/.ssh/config is host/person-specific and version-controlled nowhere — the
# real per-machine file used to be tracked in this public repo and leaked IPs,
# usernames, and a credential (issue #278). CONFIG_TEMPLATE_SRC points at the
# tracked stub; the real file stays gitignored.
CONFIG_TEMPLATE_SRC="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/ssh_config.template"
CONFIG_DEST="${HOME}/.ssh/config"
CONFIG_MARKER="# init_ubuntu managed"
CONFIG_MODE="600"
CONFIG_DIR_MODE="700"
module_use_config_archetype

# ── Drop-in layout + helper (config.d/*.conf, check_net) ─────────────────────
# Per-site host entries live in ~/.ssh/config.d/<NN>-<name>.conf, pulled in by
# an `Include config.d/*.conf` line in ~/.ssh/config. The module only creates the
# (empty, mode 700) directory and installs the generic check_net helper used by
# `Match ... exec` lines; it never writes host entries.
SSH_DROPIN_DIR="${HOME}/.ssh/config.d"
SSH_DROPIN_DIR_MODE="700"
SSH_HELPER_SRC="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/ssh/check_net"
SSH_HELPER_DIR="${HOME}/.ssh/script"
SSH_HELPER_LINK_DIR="${HOME}/.local/bin"

# Create ~/.ssh/config.d, deploy check_net to ~/.ssh/script and link it into
# ~/.local/bin (a pre-existing non-symlink there is left alone), and warn when
# an existing ~/.ssh/config has no Include for the drop-ins (it is authoritative
# and never edited here, issue #278).
_ssh_config_dropin_setup() {
    mkdir -p "${SSH_DROPIN_DIR}" "${SSH_HELPER_DIR}" "${SSH_HELPER_LINK_DIR}"
    chmod "${SSH_DROPIN_DIR_MODE}" "${SSH_DROPIN_DIR}"
    if [[ -f "${SSH_HELPER_SRC}" ]]; then
        cp "${SSH_HELPER_SRC}" "${SSH_HELPER_DIR}/check_net"
        chmod 755 "${SSH_HELPER_DIR}/check_net"
        if [[ -e "${SSH_HELPER_LINK_DIR}/check_net" && ! -L "${SSH_HELPER_LINK_DIR}/check_net" ]]; then
            log_warn "[${NAME}] ${SSH_HELPER_LINK_DIR}/check_net exists and is not a symlink; leaving it"
        else
            ln -sfn "${SSH_HELPER_DIR}/check_net" "${SSH_HELPER_LINK_DIR}/check_net"
        fi
    fi
    if [[ -f "${CONFIG_DEST}" ]] && ! grep -qE '^[[:space:]]*Include[[:space:]]+(~/\.ssh/)?config\.d/\*\.conf' "${CONFIG_DEST}"; then
        log_warn "[${NAME}] ${CONFIG_DEST} has no 'Include config.d/*.conf'; add it above your Host blocks to load ${SSH_DROPIN_DIR}/*.conf"
    fi
    return 0
}

# ── Non-clobbering overrides (issue #278) ────────────────────────────────────
# Flip the sync direction for ~/.ssh/config: the local file is authoritative.
# It accumulates real per-host entries over a machine's life, so neither
# install() nor upgrade() may overwrite an existing one. Both bootstrap the
# safe stub ONLY when ~/.ssh/config is absent (fresh machine); otherwise they
# are a no-op for that file and local edits always survive. This overrides the
# generic archetype's repo-wins-on-upgrade semantics without touching
# lib/module_helper.sh (so git-config's behavior is unchanged). The config.d
# directory and check_net helper are (re)deployed either way.
install() {
    : "${CONFIG_DEST:?[${NAME}] CONFIG_DEST required}"
    module_dryrun_guard install "bootstrap ${CONFIG_DEST} (only if absent) + ${SSH_DROPIN_DIR} + check_net" && return 0
    if [[ -e "${CONFIG_DEST}" ]]; then
        log_info "[${NAME}] ${CONFIG_DEST} already exists; leaving it untouched (authoritative)"
    else
        _module_config_drop || return $?
    fi
    _ssh_config_dropin_setup
}
upgrade() {
    : "${CONFIG_DEST:?[${NAME}] CONFIG_DEST required}"
    module_dryrun_guard upgrade "bootstrap ${CONFIG_DEST} (only if absent; never overwrite) + ${SSH_DROPIN_DIR} + check_net" && return 0
    if [[ -e "${CONFIG_DEST}" ]]; then
        log_info "[${NAME}] ${CONFIG_DEST} present; treating as authoritative, not overwriting"
    else
        _module_config_drop || return $?
    fi
    _ssh_config_dropin_setup
}

# remove/purge: drop the managed config and the deployed helper, but never the
# user's drop-in fragments or keys (config.d/*.conf is user data).
remove() {
    : "${CONFIG_DEST:?[${NAME}] CONFIG_DEST required}"
    module_dryrun_guard remove "rm ${CONFIG_DEST} + check_net helper (keeps ${SSH_DROPIN_DIR})" && return 0
    rm -f "${CONFIG_DEST}" "${SSH_HELPER_DIR}/check_net"
    [[ -L "${SSH_HELPER_LINK_DIR}/check_net" ]] && rm -f "${SSH_HELPER_LINK_DIR}/check_net"
    return 0
}
purge() {
    remove
}

# ── Required hooks ───────────────────────────────────────────────────────────
detect() {
    return 0
}
is_recommended() {
    ! is_installed
}

# ── Standalone footer ───────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
