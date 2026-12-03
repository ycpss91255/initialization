#!/usr/bin/env bash
# shellcheck disable=SC2034  # module metadata vars (NAME / DESCRIPTION / CATEGORY / TAGS / ...) consumed by engine post-source — https://www.shellcheck.net/wiki/SC2034
# module/custom-hosts-sync.module.sh — keep custom /etc/hosts entries from being
# reverted by the F5 BIG-IP Edge VPN client (svpn)  [archetype: custom]
#
# svpn snapshots /etc/hosts on connect and restores it wholesale on
# disconnect/reboot, silently reverting any name->IP mapping you added after
# the snapshot. A systemd .path unit watches /etc/hosts (and the user hosts.d
# directory) and re-merges the user-maintained list into a managed block whenever
# either changes. The per-site fragments (~/.config/hosts/hosts.d/*.hosts,
# merged in lexical order) live in the user's home; the sync script
# and systemd units are deployed to system paths with the user's home
# substituted into the __USER_HOME__ placeholder at install time.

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

# ── Metadata (doc/module-spec.md §3) ────────────────────────────────────────
NAME="custom-hosts-sync"
VERSION_PROVIDED="1.0"
CATEGORY="optional"
TAGS=("network" "vpn" "hosts")
HOMEPAGE=""
declare -gA DESCRIPTION=(
    [en]="Keep custom /etc/hosts entries from being reverted by the F5 VPN (svpn)"
    [zh-TW]="避免自訂 /etc/hosts 條目被 F5 VPN(svpn)還原"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Edit ONLY ~/.config/hosts/hosts.d/*.hosts (one file per site, e.g. 10-office.hosts); changes sync into /etc/hosts on save."
    [zh-TW]="只需編輯 ~/.config/hosts/hosts.d/*.hosts(每個場域一個檔,如 10-office.hosts);存檔即同步進 /etc/hosts。"
)
declare -gA WARN_MESSAGE=(
    [en]="Installs a systemd path unit and manages a block inside /etc/hosts."
    [zh-TW]="會安裝 systemd path 單元,並管理 /etc/hosts 內的一段區塊。"
)
SUPPORTED_UBUNTU=("22.04" "24.04" "26.04")
SUPPORTED_PLATFORMS=("desktop" "server" "vm")
DEPENDS_ON=()
CONFLICTS_WITH=()
SUPPORTS_USER_HOME=false
RISK_LEVEL="medium"
REBOOT_REQUIRED=false
INSTALL_TARGET_DEFAULT="sudo"
TEST_VERIFY_CMD="[ -x /usr/local/bin/sync-custom-hosts ]"

# ── Archetype D data — deployed paths ───────────────────────────────────────
CHS_SRC_DIR="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/custom-hosts-sync"
CHS_SCRIPT="/usr/local/bin/sync-custom-hosts"
CHS_SERVICE="/etc/systemd/system/custom-hosts-sync.service"
CHS_PATH_UNIT="/etc/systemd/system/custom-hosts-sync.path"

# ── Lifecycle ───────────────────────────────────────────────────────────────
is_installed() {
    [[ -x "${CHS_SCRIPT}" ]] \
        && [[ -f "${CHS_SERVICE}" ]] \
        && [[ -f "${CHS_PATH_UNIT}" ]]
}

detect() {
    # systemd path units are the whole mechanism; skip hosts without systemctl.
    command -v systemctl >/dev/null 2>&1
}

is_recommended() {
    is_installed && return 1
    # Niche: only relevant when the F5 BIG-IP Edge client (svpn) is present.
    command -v svpn >/dev/null 2>&1
}

_chs_deploy_files() {
    # Substitute the real home into the __USER_HOME__ placeholders (systemd does
    # not expand env vars in PathChanged=, and a system unit's %h is /root), then
    # deploy the sync script + both units. Shared by install() and upgrade().
    local _home="${HOME}"
    log_info "[${NAME}] installing ${CHS_SCRIPT}"
    sed "s#__USER_HOME__#${_home}#g" "${CHS_SRC_DIR}/sync-custom-hosts" \
        | sudo tee "${CHS_SCRIPT}" >/dev/null
    sudo chmod 0755 "${CHS_SCRIPT}"

    log_info "[${NAME}] installing systemd units"
    sudo cp "${CHS_SRC_DIR}/custom-hosts-sync.service" "${CHS_SERVICE}"
    sudo chmod 0644 "${CHS_SERVICE}"
    sed "s#__USER_HOME__#${_home}#g" "${CHS_SRC_DIR}/custom-hosts-sync.path" \
        | sudo tee "${CHS_PATH_UNIT}" >/dev/null
    sudo chmod 0644 "${CHS_PATH_UNIT}"

    log_info "[${NAME}] enabling custom-hosts-sync.service + .path"
    sudo systemctl daemon-reload
    sudo systemctl enable --now custom-hosts-sync.service
    sudo systemctl enable --now custom-hosts-sync.path
}

# Seed the user fragment directory (the only place the user edits). One file
# per site / purpose, merged in lexical order. Never clobbers: if any *.hosts
# already exists the directory is left alone. A pre-hosts.d single-file master
# list (hosts-custom/hosts.custom) is migrated by copy, the old file is kept.
# User-owned (no sudo).
_chs_seed_fragments() {
    local _dir="${HOME}/.config/hosts/hosts.d"
    local _legacy="${HOME}/.config/hosts-custom/hosts.custom"
    local _existing=""
    mkdir -p "${_dir}"
    chmod 0700 "${HOME}/.config/hosts" "${_dir}" 2>/dev/null || true
    _existing="$(find "${_dir}" -maxdepth 1 -name '*.hosts' -print -quit 2>/dev/null)"
    [[ -n "${_existing}" ]] && return 0
    if [[ -f "${_legacy}" ]]; then
        log_info "[${NAME}] migrating ${_legacy} -> ${_dir}/50-custom.hosts (original kept)"
        cp "${_legacy}" "${_dir}/50-custom.hosts"
    else
        log_info "[${NAME}] seeding ${_dir}/50-custom.hosts"
        cp "${CHS_SRC_DIR}/50-custom.hosts.example" "${_dir}/50-custom.hosts"
    fi
    chmod 0644 "${_dir}/50-custom.hosts"
}

install() {
    module_dryrun_guard install "seed ~/.config/hosts/hosts.d/50-custom.hosts + deploy ${CHS_SCRIPT} + custom-hosts-sync.{service,path} + enable path unit" && return 0
    module_skip_if_installed && return 0

    have_sudo_access 2>/dev/null \
        || { log_error "[${NAME}] sudo required to install systemd units"; return 1; }

    _chs_seed_fragments
    _chs_deploy_files
}

upgrade() {
    module_dryrun_guard upgrade "re-deploy ${CHS_SCRIPT} + systemd units" && return 0
    have_sudo_access 2>/dev/null \
        || { log_error "[${NAME}] sudo required to upgrade"; return 1; }
    log_info "[${NAME}] re-deploying tracked files"
    _chs_deploy_files
}

remove() {
    module_dryrun_guard remove "disable + remove systemd units + ${CHS_SCRIPT} (keeps hosts.d fragments)" && return 0
    module_skip_if_not_installed && return 0

    have_sudo_access 2>/dev/null \
        || { log_error "[${NAME}] sudo required to remove systemd units"; return 1; }

    log_info "[${NAME}] disabling custom-hosts-sync.path + .service"
    sudo systemctl disable --now custom-hosts-sync.path 2>/dev/null || true
    sudo systemctl disable --now custom-hosts-sync.service 2>/dev/null || true
    sudo rm -f "${CHS_PATH_UNIT}" "${CHS_SERVICE}" "${CHS_SCRIPT}"
    sudo systemctl daemon-reload 2>/dev/null || true
}

purge() {
    module_dryrun_guard purge "remove units/script + wipe ${HOME}/.config/hosts (and legacy hosts-custom)" && return 0
    remove
    log_info "[${NAME}] removing ${HOME}/.config/hosts and ${HOME}/.config/hosts-custom"
    rm -rf "${HOME}/.config/hosts" "${HOME}/.config/hosts-custom"
}

verify() {
    module_default_verify
}

# is_outdated: any deployed file drifted from its repo template. The script and
# path unit carry the __USER_HOME__ substitution applied at install time, so
# compare against the same localized rendering; the service unit is verbatim.
is_outdated() {
    is_installed || return 1
    local _home="${HOME}"
    diff -q <(sed "s#__USER_HOME__#${_home}#g" "${CHS_SRC_DIR}/sync-custom-hosts") \
            "${CHS_SCRIPT}" >/dev/null 2>&1 || return 0
    diff -q "${CHS_SRC_DIR}/custom-hosts-sync.service" \
            "${CHS_SERVICE}" >/dev/null 2>&1 || return 0
    diff -q <(sed "s#__USER_HOME__#${_home}#g" "${CHS_SRC_DIR}/custom-hosts-sync.path") \
            "${CHS_PATH_UNIT}" >/dev/null 2>&1 || return 0
    return 1
}

# doctor: runtime health — installed, sync script executable + syntactically
# valid, and (best-effort) the systemd path unit is active. Read-only advisory:
# doctor never mutates, so a stopped path unit only warns.
doctor() {
    if ! is_installed; then
        log_warn "[${NAME}] doctor: custom-hosts-sync not installed"
        return 1
    fi
    if [[ ! -x "${CHS_SCRIPT}" ]]; then
        log_warn "[${NAME}] doctor: ${CHS_SCRIPT} missing or not executable"
        return 1
    fi
    if ! bash -n "${CHS_SCRIPT}" 2>/dev/null; then
        log_warn "[${NAME}] doctor: ${CHS_SCRIPT} has bash syntax errors"
        return 1
    fi
    if command -v systemctl >/dev/null 2>&1; then
        systemctl is-active --quiet custom-hosts-sync.path 2>/dev/null \
            || log_warn "[${NAME}] doctor: custom-hosts-sync.path is not active"
    fi
    return 0
}

# ── Standalone footer ───────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
