#!/usr/bin/env bash
# module/codex-config.module.sh — Codex CLI statusline setting
#                                  [archetype: custom]
#
# Upserts the `status_line` key under `[tui]` in ~/.codex/config.toml from the
# template module/config/codex/status_line.toml (#436). Codex renders that
# list as its built-in statusline; the items mirror the ccstatusline layout
# shipped by claude-code-config.
#
# Why custom (Archetype D) and not a config drop: other tooling edits the same
# config.toml in place (e.g. the herdr integration sets `[tui] terminal_title`
# and `[features] hooks`), so a whole-file drop would clobber those keys. This
# module only ever touches the single `status_line` line; every other key,
# section and comment is preserved byte-for-byte.
#
# Standalone usage:
#   bash module/codex-config.module.sh install [--dry-run]
#   bash module/codex-config.module.sh upgrade / remove / purge / verify
#   bash module/codex-config.module.sh detect / is-installed /
#        is-recommended / is-outdated / doctor
#   bash module/codex-config.module.sh info / status   (read-only)
#
# Engine usage (resolves DEPENDS_ON=codex, batches with state.json):
#   setup_ubuntu install codex-config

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
NAME="codex-config"
VERSION_PROVIDED="1.0"
CATEGORY="optional"
TAGS=("agent" "config" "dotfile")
HOMEPAGE="https://github.com/openai/codex"
declare -gA DESCRIPTION=(
    [en]="Codex CLI statusline ([tui] status_line in ~/.codex/config.toml)"
    [zh-TW]="Codex CLI statusline(~/.codex/config.toml 的 [tui] status_line)"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Start a new Codex session to see the statusline."
    [zh-TW]="開新的 Codex session 即可看到 statusline。"
)
declare -gA WARN_MESSAGE=()
SUPPORTED_UBUNTU=("22.04" "24.04" "26.04")
SUPPORTED_PLATFORMS=("desktop" "server" "wsl" "container" "vm")
DEPENDS_ON=("codex")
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

CODEX_CONFIG_TEMPLATE="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/codex/status_line.toml"
CODEX_CONFIG_DEST="${CODEX_HOME:-${HOME}/.codex}/config.toml"

# ── Lifecycle ───────────────────────────────────────────────────────────────

detect() {
    [[ -n "${HOME:-}" && -d "${HOME}" ]]
}

is_recommended() {
    command -v codex >/dev/null 2>&1 || return 1
    ! is_installed
}

# Installed = config.toml carries a status_line key inside [tui].
is_installed() {
    [[ -n "$(_codex_config_current_line)" ]]
}

# Outdated = a [tui] status_line exists but differs from the template.
is_outdated() {
    is_installed || return 1
    [[ "$(_codex_config_current_line)" != "$(_codex_config_wanted_line)" ]]
}

install() {
    module_dryrun_guard install "upsert [tui] status_line in ${CODEX_CONFIG_DEST}" \
        && return 0
    _codex_config_upsert
}

upgrade() {
    module_dryrun_guard upgrade "upsert [tui] status_line in ${CODEX_CONFIG_DEST}" \
        && return 0
    _codex_config_upsert
}

remove() {
    module_dryrun_guard remove "drop [tui] status_line from ${CODEX_CONFIG_DEST}" \
        && return 0
    module_skip_if_not_installed && return 0
    _codex_config_rewrite delete
}

purge() {
    # Only one managed key and no payload: purge == remove.
    module_dryrun_guard purge "drop [tui] status_line from ${CODEX_CONFIG_DEST}" \
        && return 0
    remove
}

verify() {
    is_installed && ! is_outdated
}

doctor() {
    if ! is_installed; then
        log_warn "[${NAME}] doctor: no [tui] status_line in ${CODEX_CONFIG_DEST}"
        return 1
    fi
    if is_outdated; then
        log_warn "[${NAME}] doctor: [tui] status_line differs from the shipped template"
    fi
    command -v codex >/dev/null 2>&1 \
        || log_warn "[${NAME}] doctor: codex not found on PATH"
    module_sidecar_get_version "${NAME}" >/dev/null 2>&1 \
        || log_warn "[${NAME}] doctor: sidecar missing (installed outside init_ubuntu?)"
    return 0
}

# ── Private helpers ─────────────────────────────────────────────────────────

# The managed line: first `status_line = ...` line of the template.
_codex_config_wanted_line() {
    grep -m1 -E '^status_line[[:space:]]*=' "${CODEX_CONFIG_TEMPLATE}" 2>/dev/null
}

# The status_line line currently inside [tui] (empty when absent).
_codex_config_current_line() {
    [[ -f "${CODEX_CONFIG_DEST}" ]] || return 0
    awk '
        /^[[:space:]]*\[/ { in_tui = ($0 ~ /^[[:space:]]*\[tui\][[:space:]]*(#.*)?$/) }
        in_tui && /^[[:space:]]*status_line[[:space:]]*=/ { print; exit }
    ' "${CODEX_CONFIG_DEST}"
}

# Rewrite config.toml with the [tui] status_line set (mode=set) or dropped
# (mode=delete). Handles a multi-line array value, a missing [tui] section and
# a missing file. Writes through a temp file so a failure never truncates the
# user's config.
_codex_config_rewrite() {
    local _mode="$1" _line="${2:-}" _tmp
    mkdir -p "${CODEX_CONFIG_DEST%/*}" || return 1
    [[ -f "${CODEX_CONFIG_DEST}" ]] || : > "${CODEX_CONFIG_DEST}"
    _tmp="$(mktemp "${CODEX_CONFIG_DEST}.XXXXXX")" || return 1
    if ! awk -v mode="${_mode}" -v line="${_line}" '
        skipping {
            if ($0 ~ /\][[:space:]]*(#.*)?$/) skipping = 0
            next
        }
        /^[[:space:]]*\[/ {
            in_tui = ($0 ~ /^[[:space:]]*\[tui\][[:space:]]*(#.*)?$/)
            seen_tui = seen_tui || in_tui
            print
            if (in_tui && mode == "set" && !done) { print line; done = 1 }
            next
        }
        in_tui && /^[[:space:]]*status_line[[:space:]]*=/ {
            # Drop the old value; skip continuation lines of a multi-line array.
            if ($0 ~ /\[/ && $0 !~ /\][[:space:]]*(#.*)?$/) skipping = 1
            next
        }
        { print }
        END {
            if (mode == "set" && !seen_tui) {
                if (NR > 0) print ""
                print "[tui]"
                print line
            }
        }
    ' "${CODEX_CONFIG_DEST}" > "${_tmp}"; then
        rm -f "${_tmp}"
        log_error "[${NAME}] failed to rewrite ${CODEX_CONFIG_DEST}"
        return 1
    fi
    # Keep the original file mode (config.toml is usually 600).
    chmod "$(stat -c %a "${CODEX_CONFIG_DEST}")" "${_tmp}" || chmod 600 "${_tmp}"
    mv -f "${_tmp}" "${CODEX_CONFIG_DEST}"
}

_codex_config_upsert() {
    local _line
    _line="$(_codex_config_wanted_line)"
    if [[ -z "${_line}" ]]; then
        log_error "[${NAME}] template missing or has no status_line: ${CODEX_CONFIG_TEMPLATE}"
        return 1
    fi
    _codex_config_rewrite set "${_line}" || return 1
    log_info "[${NAME}] [tui] status_line set in ${CODEX_CONFIG_DEST}"
}

# ── Standalone footer ───────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
