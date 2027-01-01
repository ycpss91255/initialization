#!/usr/bin/env bash
# module/codex-config.module.sh — Codex CLI statusline + privacy settings
#                                  [archetype: custom]
#
# Upserts the `status_line` key under `[tui]` in ~/.codex/config.toml from the
# template module/config/codex/status_line.toml (#436). Codex renders that
# list as its built-in statusline; the items mirror the ccstatusline layout
# shipped by claude-code-config.
#
# It also upserts two privacy switches (#484), per
# https://learn.chatgpt.com/docs/config-file/config-reference :
#   [analytics] enabled = false   no anonymous usage / health data to OpenAI
#                                 (on by default; includes Statsig metrics)
#   [feedback]  enabled = false   blocks /feedback uploads, which can attach
#                                 logs and session rollouts
# remove / purge drop only what install wrote: the status_line line and an
# `enabled = false` line in those two tables (a user's `enabled = true` is not
# ours and stays); a table left empty is dropped with it.
#
# Why custom (Archetype D) and not a config drop: other tooling edits the same
# config.toml in place (e.g. the herdr integration sets `[tui] terminal_title`
# and `[features] hooks`), so a whole-file drop would clobber those keys. This
# module only ever touches the `status_line` line and the two `enabled` lines
# above; every other key,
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
    [en]="Codex CLI statusline + analytics/feedback off (~/.codex/config.toml)"
    [zh-TW]="Codex CLI statusline + 關閉 analytics/feedback(~/.codex/config.toml)"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Start a new Codex session to see the statusline; analytics and /feedback uploads are off."
    [zh-TW]="開新的 Codex session 即可看到 statusline;analytics 與 /feedback 上傳已關閉。"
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
# Tables whose `enabled` key is forced to false (#484).
CODEX_PRIVACY_SECTIONS=("analytics" "feedback")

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

# Outdated = a [tui] status_line exists but differs from the template, or
# analytics / feedback are not switched off (e.g. installed before #484).
is_outdated() {
    is_installed || return 1
    [[ "$(_codex_config_current_line)" != "$(_codex_config_wanted_line)" ]] && return 0
    ! _codex_privacy_applied
}

install() {
    module_dryrun_guard install "upsert [tui] status_line + [analytics]/[feedback] enabled=false in ${CODEX_CONFIG_DEST}" \
        && return 0
    _codex_config_upsert
}

upgrade() {
    module_dryrun_guard upgrade "upsert [tui] status_line + [analytics]/[feedback] enabled=false in ${CODEX_CONFIG_DEST}" \
        && return 0
    _codex_config_upsert
}

remove() {
    module_dryrun_guard remove "drop [tui] status_line + managed enabled=false from ${CODEX_CONFIG_DEST}" \
        && return 0
    module_skip_if_not_installed && return 0
    _codex_config_drop
}

purge() {
    # Only managed keys and no payload: purge == remove.
    module_dryrun_guard purge "drop [tui] status_line + managed enabled=false from ${CODEX_CONFIG_DEST}" \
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
    if [[ "$(_codex_config_current_line)" != "$(_codex_config_wanted_line)" ]]; then
        log_warn "[${NAME}] doctor: [tui] status_line differs from the shipped template"
    fi
    _codex_privacy_applied \
        || log_warn "[${NAME}] doctor: [analytics]/[feedback] enabled is not false (run upgrade)"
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

# Print the `<key> = ...` line inside `[<section>]` (empty when absent).
_codex_toml_get() {
    local _section="$1" _key="$2"
    [[ -f "${CODEX_CONFIG_DEST}" ]] || return 0
    awk -v sect="${_section}" -v key="${_key}" '
        /^[[:space:]]*\[/ {
            hdr = $0
            sub(/^[[:space:]]*\[[[:space:]]*/, "", hdr)
            in_sect = (hdr ~ ("^" sect "[[:space:]]*\\][[:space:]]*(#.*)?$"))
            next
        }
        in_sect && $0 ~ ("^[[:space:]]*" key "[[:space:]]*=") { print; exit }
    ' "${CODEX_CONFIG_DEST}"
}

# The status_line line currently inside [tui] (empty when absent).
_codex_config_current_line() {
    _codex_toml_get tui status_line
}

# True when every privacy switch is set to `enabled = false`.
_codex_privacy_applied() {
    local _section _cur
    for _section in "${CODEX_PRIVACY_SECTIONS[@]}"; do
        _cur="$(_codex_toml_get "${_section}" enabled)"
        [[ "${_cur}" =~ ^[[:space:]]*enabled[[:space:]]*=[[:space:]]*false[[:space:]]*(#.*)?$ ]] \
            || return 1
    done
}

# Rewrite config.toml with `<key>` under `[<section>]` set to <line>
# (mode=set) or dropped (mode=delete). In delete mode a non-empty <match>
# regex restricts the drop to lines matching it, and prune=1 also drops the
# section header when nothing but blank lines is left in it. Handles a
# multi-line array value, a missing section and a missing file. Writes
# through a temp file so a failure never truncates the user's config.
_codex_toml_rewrite() {
    local _mode="$1" _section="$2" _key="$3" _line="${4:-}" _match="${5:-}" _prune="${6:-0}" _tmp
    mkdir -p "${CODEX_CONFIG_DEST%/*}" || return 1
    [[ -f "${CODEX_CONFIG_DEST}" ]] || : > "${CODEX_CONFIG_DEST}"
    _tmp="$(mktemp "${CODEX_CONFIG_DEST}.XXXXXX")" || return 1
    if ! awk -v mode="${_mode}" -v sect="${_section}" -v key="${_key}" \
             -v line="${_line}" -v match_re="${_match}" -v prune="${_prune}" '
        function flush(   i, keep) {
            if (!buffering) return
            keep = 0
            for (i = 2; i <= nbuf; i++) if (buf[i] !~ /^[[:space:]]*$/) keep = 1
            if (keep) for (i = 1; i <= nbuf; i++) print buf[i]
            buffering = 0; nbuf = 0
        }
        function out(s) { if (buffering) buf[++nbuf] = s; else print s }
        skipping {
            if ($0 ~ /\][[:space:]]*(#.*)?$/) skipping = 0
            next
        }
        /^[[:space:]]*\[/ {
            flush()
            hdr = $0
            sub(/^[[:space:]]*\[[[:space:]]*/, "", hdr)
            in_sect = (hdr ~ ("^" sect "[[:space:]]*\\][[:space:]]*(#.*)?$"))
            seen = seen || in_sect
            if (in_sect && mode == "delete" && prune == 1) buffering = 1
            out($0)
            if (in_sect && mode == "set" && !done) { print line; done = 1 }
            next
        }
        in_sect && $0 ~ ("^[[:space:]]*" key "[[:space:]]*=") {
            if (mode == "delete" && match_re != "" && $0 !~ match_re) { out($0); next }
            # Drop the old value; skip continuation lines of a multi-line array.
            if ($0 ~ /\[/ && $0 !~ /\][[:space:]]*(#.*)?$/) skipping = 1
            next
        }
        { out($0) }
        END {
            flush()
            if (mode == "set" && !seen) {
                if (NR > 0) print ""
                print "[" sect "]"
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
    local _line _section
    _line="$(_codex_config_wanted_line)"
    if [[ -z "${_line}" ]]; then
        log_error "[${NAME}] template missing or has no status_line: ${CODEX_CONFIG_TEMPLATE}"
        return 1
    fi
    _codex_toml_rewrite set tui status_line "${_line}" || return 1
    for _section in "${CODEX_PRIVACY_SECTIONS[@]}"; do
        _codex_toml_rewrite set "${_section}" enabled "enabled = false" || return 1
    done
    log_info "[${NAME}] [tui] status_line set, analytics + feedback disabled in ${CODEX_CONFIG_DEST}"
}

# Drop what install added: the [tui] status_line line, and `enabled = false`
# under [analytics] / [feedback] (a user-set `enabled = true` is not ours and
# stays). An [analytics] / [feedback] table left empty is dropped too.
_codex_config_drop() {
    local _section
    _codex_toml_rewrite delete tui status_line || return 1
    for _section in "${CODEX_PRIVACY_SECTIONS[@]}"; do
        _codex_toml_rewrite delete "${_section}" enabled "" \
            '^[[:space:]]*enabled[[:space:]]*=[[:space:]]*false[[:space:]]*(#.*)?$' 1 \
            || return 1
    done
}

# ── Standalone footer ───────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
