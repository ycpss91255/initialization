#!/usr/bin/env bash
# module/agy-config.module.sh — Antigravity CLI (agy) statusline
#                                [archetype: custom]
#
# Drops the statusline renderer module/config/agy/statusline.py into
# ~/.gemini/antigravity-cli/ and points agy at it by merging
#   "statusLine": {"type": "command", "command": "<abs path>"}
# into ~/.gemini/antigravity-cli/settings.json (#436). agy pipes a JSON payload
# (model, context window, quota, workspace) to the command on stdin, like
# Claude Code does; ccstatusline only understands Claude's payload, hence the
# small dedicated renderer that prints the same two-row layout.
#
# Why custom (Archetype D) and not a config drop: settings.json also holds
# agy-managed keys (e.g. trustedWorkspaces), so only the statusLine key is
# merged (via jq) and every other key is preserved.
#
# Standalone usage:
#   bash module/agy-config.module.sh install [--dry-run]
#   bash module/agy-config.module.sh upgrade / remove / purge / verify
#   bash module/agy-config.module.sh detect / is-installed /
#        is-recommended / is-outdated / doctor
#   bash module/agy-config.module.sh info / status   (read-only)
#
# Engine usage:
#   setup_ubuntu install agy-config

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
# so it sees the metadata vars below are used externally (avoids SC2034).
# kcov-exclude-start
# shellcheck source=../lib/module_helper.sh
[[ -n "${__module_lint_hint:-}" ]] && source "${LIB_DIR}/module_helper.sh"
# kcov-exclude-end

# ── Metadata (doc/module-spec.md §3) ────────────────────────────────────────
NAME="agy-config"
VERSION_PROVIDED="1.0"
CATEGORY="optional"
TAGS=("agent" "config" "dotfile")
HOMEPAGE="https://antigravity.google"
declare -gA DESCRIPTION=(
    [en]="Antigravity CLI (agy) statusline (~/.gemini/antigravity-cli: statusline.py + settings.json)"
    [zh-TW]="Antigravity CLI(agy)statusline(~/.gemini/antigravity-cli:statusline.py + settings.json)"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Start a new agy session to see the statusline."
    [zh-TW]="開新的 agy session 即可看到 statusline。"
)
declare -gA WARN_MESSAGE=()
SUPPORTED_UBUNTU=("22.04" "24.04" "26.04")
SUPPORTED_PLATFORMS=("desktop" "server" "wsl" "container" "vm")
DEPENDS_ON=("jq" "python3")
CONFLICTS_WITH=()
SUPPORTS_USER_HOME=true
RISK_LEVEL="low"
REBOOT_REQUIRED=false
INSTALL_TARGET_DEFAULT="user-home"
TEST_VERIFY_CMD=""

# Engine-consumed metadata: the registry/runner read these post-source, and
# the i18n arrays are dereferenced indirectly via module_i18n_get. Reference
# them once so the linter sees an in-file use (SC2034) without a disable.
: "${DESCRIPTION[*]:-}" "${POST_INSTALL_MESSAGE[*]:-}" "${WARN_MESSAGE[*]:-}" \
    "${SUPPORTS_USER_HOME}" "${INSTALL_TARGET_DEFAULT}" "${TEST_VERIFY_CMD}"

AGY_CONFIG_TEMPLATE="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/agy/statusline.py"
AGY_CONFIG_DIR="${HOME}/.gemini/antigravity-cli"
AGY_STATUSLINE_DEST="${AGY_CONFIG_DIR}/statusline.py"
AGY_SETTINGS="${AGY_CONFIG_DIR}/settings.json"

# ── Lifecycle ───────────────────────────────────────────────────────────────

detect() {
    [[ -n "${HOME:-}" && -d "${HOME}" ]]
}

is_recommended() {
    command -v agy >/dev/null 2>&1 || return 1
    ! is_installed
}

# Installed = renderer present AND settings.json points statusLine at it.
is_installed() {
    [[ -f "${AGY_STATUSLINE_DEST}" ]] || return 1
    _agy_settings_points_here
}

# Outdated = installed but the renderer drifted from the template.
is_outdated() {
    is_installed || return 1
    ! cmp -s "${AGY_CONFIG_TEMPLATE}" "${AGY_STATUSLINE_DEST}"
}

install() {
    module_dryrun_guard install \
        "drop ${AGY_STATUSLINE_DEST} + merge statusLine into ${AGY_SETTINGS}" \
        && return 0
    _agy_config_apply
}

upgrade() {
    module_dryrun_guard upgrade \
        "drop ${AGY_STATUSLINE_DEST} + merge statusLine into ${AGY_SETTINGS}" \
        && return 0
    _agy_config_apply
}

remove() {
    module_dryrun_guard remove \
        "rm ${AGY_STATUSLINE_DEST} + drop statusLine from ${AGY_SETTINGS}" \
        && return 0
    # Only drop the key when it is ours: a user-set custom command stays.
    if _agy_settings_points_here; then
        _agy_settings_write 'del(.statusLine)' || return 1
    fi
    rm -f "${AGY_STATUSLINE_DEST}"
}

purge() {
    # No payload beyond the managed files: purge == remove.
    module_dryrun_guard purge \
        "rm ${AGY_STATUSLINE_DEST} + drop statusLine from ${AGY_SETTINGS}" \
        && return 0
    remove
}

verify() {
    is_installed && [[ -x "${AGY_STATUSLINE_DEST}" ]]
}

doctor() {
    if ! is_installed; then
        log_warn "[${NAME}] doctor: statusLine not wired to ${AGY_STATUSLINE_DEST}"
        return 1
    fi
    if [[ ! -x "${AGY_STATUSLINE_DEST}" ]]; then
        log_warn "[${NAME}] doctor: ${AGY_STATUSLINE_DEST} is not executable"
        return 1
    fi
    if ! printf '{}' | python3 -I "${AGY_STATUSLINE_DEST}" >/dev/null 2>&1; then
        log_warn "[${NAME}] doctor: ${AGY_STATUSLINE_DEST} failed on an empty payload"
        return 1
    fi
    is_outdated && log_warn "[${NAME}] doctor: ${AGY_STATUSLINE_DEST} differs from the shipped template"
    command -v agy >/dev/null 2>&1 \
        || log_warn "[${NAME}] doctor: agy not found on PATH"
    module_sidecar_get_version "${NAME}" >/dev/null 2>&1 \
        || log_warn "[${NAME}] doctor: sidecar missing (installed outside init_ubuntu?)"
    return 0
}

# ── Private helpers ─────────────────────────────────────────────────────────

_agy_settings_points_here() {
    [[ -f "${AGY_SETTINGS}" ]] || return 1
    jq -e --arg cmd "${AGY_STATUSLINE_DEST}" \
        '.statusLine.type == "command" and .statusLine.command == $cmd' \
        "${AGY_SETTINGS}" >/dev/null 2>&1
}

# Apply a jq filter to settings.json through a temp file, so invalid JSON or a
# jq failure never truncates the user's settings. A missing file starts as {}.
_agy_settings_write() {
    local _filter="$1" _tmp
    local -a _input=(-n)
    [[ -s "${AGY_SETTINGS}" ]] && _input=("${AGY_SETTINGS}")
    _tmp="$(mktemp "${AGY_SETTINGS}.XXXXXX")" || return 1
    if ! jq --arg cmd "${AGY_STATUSLINE_DEST}" "(. // {}) | ${_filter}" "${_input[@]}" \
            > "${_tmp}" 2>/dev/null; then
        rm -f "${_tmp}"
        log_error "[${NAME}] ${AGY_SETTINGS} is not valid JSON; left untouched"
        return 1
    fi
    chmod 644 "${_tmp}"
    mv -f "${_tmp}" "${AGY_SETTINGS}"
}

_agy_config_apply() {
    if [[ ! -f "${AGY_CONFIG_TEMPLATE}" ]]; then
        log_error "[${NAME}] template missing: ${AGY_CONFIG_TEMPLATE}"
        return 1
    fi
    mkdir -p "${AGY_CONFIG_DIR}" || return 1
    command install -m 755 "${AGY_CONFIG_TEMPLATE}" "${AGY_STATUSLINE_DEST}" || return 1
    _agy_settings_write ".statusLine = {\"type\": \"command\", \"command\": \$cmd}" || return 1
    log_info "[${NAME}] statusline -> ${AGY_STATUSLINE_DEST}, wired in ${AGY_SETTINGS}"
}

# ── Standalone footer ───────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
