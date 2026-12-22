#!/usr/bin/env bash
# module/atuin.module.sh — atuin: shared shell history with per-directory search  [archetype: custom]
#
# Custom archetype D: the apt `atuin` package (binary) plus two config files
# deployed from module/config/atuin (issue #481):
#   - config.toml  -> ~/.config/atuin/config.toml (local only: no sync, no
#     update check; Up / Ctrl+R filter to the current directory)
#   - zz-atuin.fish -> ~/.config/fish/conf.d/zz-atuin.fish (Up / Ctrl+R in
#     this directory, Alt+R across all history). Binds the keys itself because
#     atuin 18.8 emits `bind -k`, which fish 4 rejects; named zz- so it loads
#     after fzf.fish and owns Ctrl+R.
# Ubuntu ships atuin from 25.04 on; 22.04 / 24.04 have no package.
#
# Standalone usage:
#   bash module/atuin.module.sh install [--dry-run]
#   bash module/atuin.module.sh upgrade / remove / purge / verify / doctor
#   bash module/atuin.module.sh detect / is-installed / is-recommended / is-outdated
#   bash module/atuin.module.sh info / status        (read-only metadata views)
#
# Engine usage (resolves DEPENDS_ON, batches with state.json):
#   setup_ubuntu install atuin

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
NAME="atuin"
VERSION_PROVIDED="apt-managed"
CATEGORY="optional"
TAGS=("shell" "history")
HOMEPAGE="https://atuin.sh"
declare -gA DESCRIPTION=(
    [en]="atuin — shell history in SQLite shared by every shell; Up / Ctrl+R search this directory, Alt+R all (fish)"
    [zh-TW]="atuin — 以 SQLite 保存、所有 shell 共用的歷史紀錄;↑ / Ctrl+R 搜尋目前目錄,Alt+R 搜尋全部(fish)"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Open a new fish shell to load ~/.config/fish/conf.d/zz-atuin.fish. Run 'atuin import fish' once to bring in the existing fish history (imported entries have no directory, so only Alt+R shows them)."
    [zh-TW]="開新的 fish 才會載入 ~/.config/fish/conf.d/zz-atuin.fish。執行一次 'atuin import fish' 匯入原本的 fish 歷史(匯入的紀錄沒有目錄資訊,只會出現在 Alt+R)。"
)
declare -gA WARN_MESSAGE=()
SUPPORTED_UBUNTU=("26.04")
SUPPORTED_PLATFORMS=("desktop" "server" "wsl" "container" "vm")
DEPENDS_ON=()
CONFLICTS_WITH=()
SUPPORTS_USER_HOME=false
RISK_LEVEL="low"
REBOOT_REQUIRED=false
INSTALL_TARGET_DEFAULT="sudo"
TEST_VERIFY_CMD="command -v atuin && atuin --version"

# Engine-consumed metadata: the registry/runner read these post-source, and
# the i18n arrays are dereferenced indirectly via module_i18n_get. Reference
# them once so the linter sees an in-file use (SC2034) without a disable.
: "${DESCRIPTION[*]:-}" "${POST_INSTALL_MESSAGE[*]:-}" "${WARN_MESSAGE[*]:-}" \
    "${SUPPORTS_USER_HOME}" "${INSTALL_TARGET_DEFAULT}"

# ── Archetype D — custom (apt package + atuin config + fish conf.d snippet) ─
APT_PKGS=("atuin")
ATUIN_CONFIG_SRC="${MODULE_DIR:-${BASH_SOURCE[0]%/*}}/config/atuin"
ATUIN_CONFIG_DEST="${HOME}/.config/atuin"
ATUIN_FISH_SNIPPET="${HOME}/.config/fish/conf.d/zz-atuin.fish"

is_installed() {
    module_default_apt_is_installed
}

is_outdated() {
    module_default_apt_is_outdated
}

verify() {
    module_default_verify
}

# Sidecar version: the apt-reported package version of APT_PKGS[0].
module_provided_version() {
    module_default_apt_provided_version
}

# install: apt package, then deploy config.toml + the fish snippet. The
# history database (~/.local/share/atuin) is created by atuin itself.
install() {
    module_dryrun_guard install \
        "apt-install ${APT_PKGS[*]} + deploy config.toml -> ${ATUIN_CONFIG_DEST} + fish snippet -> ${ATUIN_FISH_SNIPPET}" \
        && return 0
    module_default_apt_install || return $?
    _atuin_deploy_config || return $?
}

# upgrade: apt --only-upgrade, then re-deploy so repo config changes land.
upgrade() {
    module_dryrun_guard upgrade \
        "apt-upgrade ${APT_PKGS[*]} + re-deploy atuin config + fish snippet" \
        && return 0
    module_default_apt_upgrade || return $?
    _atuin_deploy_config || return $?
}

# remove: drop the package, keep config + snippet (the snippet is guarded by
# `command -q atuin`, so fish falls back to its own history).
remove() {
    module_dryrun_guard remove \
        "apt-remove ${APT_PKGS[*]} (config kept: ${ATUIN_CONFIG_DEST}, ${ATUIN_FISH_SNIPPET})" \
        && return 0
    module_default_apt_remove || return $?
}

# purge: package + config dir + the one fish snippet. The history database
# under ~/.local/share/atuin is user data and is never deleted here.
purge() {
    module_dryrun_guard purge \
        "apt-purge ${APT_PKGS[*]} + rm -rf ${ATUIN_CONFIG_DEST} + rm ${ATUIN_FISH_SNIPPET}" \
        && return 0
    module_default_apt_purge || return $?
    rm -rf "${ATUIN_CONFIG_DEST}"
    rm -f "${ATUIN_FISH_SNIPPET}"
    log_info "[${NAME}] history database kept: ${XDG_DATA_HOME:-${HOME}/.local/share}/atuin"
}

detect() {
    command -v apt-get >/dev/null 2>&1
}

is_recommended() {
    ! is_installed
}

# doctor: package installed, binary runnable, config + snippet present (warn-only).
doctor() {
    module_dryrun_guard doctor "is_installed + atuin --version + config/snippet present" \
        && return 0
    is_installed || { log_warn "[${NAME}] doctor: atuin is not installed"; return 1; }
    atuin --version >/dev/null 2>&1 \
        || { log_warn "[${NAME}] doctor: atuin is present but not runnable"; return 1; }
    [[ -f "${ATUIN_CONFIG_DEST}/config.toml" ]] \
        || log_warn "[${NAME}] doctor: config missing at ${ATUIN_CONFIG_DEST}/config.toml (run install/upgrade to deploy)"
    [[ -f "${ATUIN_FISH_SNIPPET}" ]] \
        || log_warn "[${NAME}] doctor: fish snippet missing at ${ATUIN_FISH_SNIPPET} (run install/upgrade to deploy)"
    return 0
}

# ── Private helpers ─────────────────────────────────────────────────────────

# Copy config.toml and the fish snippet into place (repo copies win; other
# files in ~/.config/atuin and ~/.config/fish/conf.d are left alone).
_atuin_deploy_config() {
    if [[ ! -d "${ATUIN_CONFIG_SRC}" ]]; then
        log_warn "[${NAME}] config source missing: ${ATUIN_CONFIG_SRC} (skipping deploy)"
        return 0
    fi
    mkdir -p "${ATUIN_CONFIG_DEST}" "${ATUIN_FISH_SNIPPET%/*}" || {
        log_error "[${NAME}] cannot create ${ATUIN_CONFIG_DEST} or ${ATUIN_FISH_SNIPPET%/*}"
        return 1
    }
    if ! { cp "${ATUIN_CONFIG_SRC}/config.toml" "${ATUIN_CONFIG_DEST}/config.toml" \
        && cp "${ATUIN_CONFIG_SRC}/zz-atuin.fish" "${ATUIN_FISH_SNIPPET}"; }; then
        log_error "[${NAME}] config deploy failed"
        return 1
    fi
    log_info "[${NAME}] config deployed -> ${ATUIN_CONFIG_DEST}/config.toml, ${ATUIN_FISH_SNIPPET}"
}

# ── Standalone footer ───────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
