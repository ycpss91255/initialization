#!/usr/bin/env bats
# test/unit/module/atuin_spec.bats — module/atuin.module.sh
#
# smoke / metadata / shipped config content / lifecycle dry-run / no-side-fx /
# config deploy / remove-vs-purge / sidecar lifecycle (ADR-0001) /
# idempotency / verify-doctor-is_outdated / standalone CLI (issue #481).

load "${BATS_TEST_DIRNAME}/../../helper/common"

setup() {
    setup_test_env
    export LOG_LEVEL=INFO
    export LOG_COLOR=false
}

teardown() {
    teardown_test_env
}

_load_module() {
    # shellcheck source=../../../lib/logger.sh
    source "${LIB_DIR}/logger.sh"
    # shellcheck source=../../../lib/general.sh
    source "${LIB_DIR}/general.sh"
    # shellcheck source=../../../lib/module_helper.sh
    source "${LIB_DIR}/module_helper.sh"
    # shellcheck source=../../../module/atuin.module.sh
    source "${MODULE_DIR}/atuin.module.sh"
}

# Point HOME at a per-test scratch dir BEFORE sourcing, so the module
# computes its deploy destinations under scratch.
_load_module_scratch_home() {
    HOME="${INIT_UBUNTU_TEST_SCRATCH}/home"
    export HOME
    mkdir -p "${HOME}"
    _load_module
}

_standalone_module() {
    bash "${MODULE_DIR}/atuin.module.sh" "$@"
}

# ── Controllable mocks ───────────────────────────────────────────────────────

_mock_is_installed() {
    is_installed() { return "${MOCK_IS_INSTALLED_RC:-0}"; }
}

_mock_dpkg() {
    dpkg() {
        [[ -n "${MOCK_DPKG_OUTPUT:-}" ]] && printf '%s\n' "${MOCK_DPKG_OUTPUT}"
        return "${MOCK_DPKG_RC:-0}"
    }
}

_mock_apt_defaults() {
    module_default_apt_install() { return "${MOCK_APT_INSTALL_RC:-0}"; }
    module_default_apt_upgrade() { return "${MOCK_APT_UPGRADE_RC:-0}"; }
    module_default_apt_remove()  { return "${MOCK_APT_REMOVE_RC:-0}"; }
    module_default_apt_purge()   { return "${MOCK_APT_PURGE_RC:-0}"; }
}

_mock_dpkg_query() {
    dpkg-query() {
        [[ -n "${MOCK_PKG_VERSION:-}" ]] || return 1
        printf '%s' "${MOCK_PKG_VERSION}"
    }
}

_mock_apt_list() {
    apt() { printf '%s' "${MOCK_APT_UPGRADABLE:-}"; }
}

# Fake atuin binary on PATH: MOCK_ATUIN_RC is its exit code.
_fake_atuin_bin() {
    mkdir -p "${INIT_UBUNTU_TEST_SCRATCH}/bin"
    printf '#!/usr/bin/env bash\nprintf "atuin 18.8.0\\n"\nexit %s\n' "${1:-0}" \
        > "${INIT_UBUNTU_TEST_SCRATCH}/bin/atuin"
    chmod +x "${INIT_UBUNTU_TEST_SCRATCH}/bin/atuin"
}

# ── Smoke ────────────────────────────────────────────────────────────────────

@test "atuin module file parses (bash -n)" {
    run bash -n "${MODULE_DIR}/atuin.module.sh"
    assert_success
}

@test "atuin module sources cleanly in engine mode (MODULE_STANDALONE=false)" {
    _load_module
    [[ "${MODULE_STANDALONE}" == "false" ]]
}

@test "atuin module defines all 10 lifecycle functions" {
    _load_module
    local _fn
    for _fn in detect is_recommended is_installed install upgrade \
               remove purge verify is_outdated doctor; do
        declare -F "${_fn}" >/dev/null || {
            printf 'missing lifecycle function: %s\n' "${_fn}" >&2
            return 1
        }
    done
}

# ── Metadata sanity ──────────────────────────────────────────────────────────

@test "atuin module declares NAME=atuin, CATEGORY=optional, RISK_LEVEL=low" {
    _load_module
    [[ "${NAME}" == "atuin" ]]
    [[ "${CATEGORY}" == "optional" ]]
    [[ "${RISK_LEVEL}" == "low" ]]
}

@test "atuin module TAGS contains shell and history" {
    _load_module
    [[ " ${TAGS[*]} " == *" shell "* ]]
    [[ " ${TAGS[*]} " == *" history "* ]]
}

@test "atuin module DEPENDS_ON is empty" {
    _load_module
    [[ "${#DEPENDS_ON[@]}" -eq 0 ]]
}

@test "atuin SUPPORTED_UBUNTU is 26.04 only (no apt package on 22.04 / 24.04)" {
    _load_module
    [[ "${SUPPORTED_UBUNTU[*]}" == "26.04" ]]
}

@test "atuin DESCRIPTION is associative with en + zh-TW entries" {
    _load_module
    local _decl; _decl="$(declare -p DESCRIPTION 2>/dev/null)"
    [[ "${_decl}" == 'declare -'*A* ]]
    [[ "$(module_get_description en)" == *"history"* ]]
    [[ -n "$(module_get_description zh-TW)" ]]
}

@test "atuin POST_INSTALL_MESSAGE tells the user to run atuin import fish" {
    _load_module
    [[ "$(module_get_post_install_message en)" == *"atuin import fish"* ]]
    [[ "$(module_get_post_install_message zh-TW)" == *"atuin import fish"* ]]
}

@test "atuin VERSION_PROVIDED=apt-managed and APT_PKGS installs atuin" {
    _load_module
    [[ "${VERSION_PROVIDED}" == "apt-managed" ]]
    [[ " ${APT_PKGS[*]} " == *" atuin "* ]]
}

@test "atuin deploy destinations sit under HOME" {
    _load_module_scratch_home
    [[ "${ATUIN_CONFIG_DEST}" == "${HOME}/.config/atuin" ]]
    [[ "${ATUIN_FISH_SNIPPET}" == "${HOME}/.config/fish/conf.d/zz-atuin.fish" ]]
}

# ── Shipped config content ───────────────────────────────────────────────────

@test "config.toml is local only (no sync, no update check)" {
    local _f="${MODULE_DIR}/config/atuin/config.toml"
    grep -qx 'auto_sync = false' "${_f}"
    grep -qx 'update_check = false' "${_f}"
    grep -qx 'sync_address = ""' "${_f}"
}

@test "config.toml filters Up and Ctrl+R to the current directory" {
    local _f="${MODULE_DIR}/config/atuin/config.toml"
    grep -qx 'filter_mode_shell_up_key_binding = "directory"' "${_f}"
    grep -qx 'filter_mode = "directory"' "${_f}"
    grep -qx 'style = "compact"' "${_f}"
    grep -qx 'inline_height = 20' "${_f}"
}

@test "fish snippet is interactive-only and guarded by command -q atuin" {
    local _f="${MODULE_DIR}/config/atuin/zz-atuin.fish"
    grep -q '^if status is-interactive; and command -q atuin$' "${_f}"
}

@test "fish snippet disables atuin's own bindings (bind -k breaks fish 4)" {
    local _f="${MODULE_DIR}/config/atuin/zz-atuin.fish"
    grep -q 'atuin init fish --disable-up-arrow --disable-ctrl-r | source' "${_f}"
    # Code lines only: the comment explaining the workaround names `bind -k`.
    run grep -E '^[^#]*\bbind -k\b' "${_f}"
    assert_failure
}

@test "fish snippet binds Up / Ctrl+R / Alt+R in default and insert mode" {
    local _f="${MODULE_DIR}/config/atuin/zz-atuin.fish" _m
    for _m in "" "-M insert "; do
        grep -qF "bind ${_m}ctrl-r _atuin_search" "${_f}"
        grep -qF "bind ${_m}up _atuin_bind_up" "${_f}"
        grep -qF "bind ${_m}alt-r '_atuin_search --filter-mode global'" "${_f}"
    done
}

# ── is_installed: relies on dpkg ─────────────────────────────────────────────

@test "is_installed returns nonzero when dpkg does not report atuin" {
    _load_module
    MOCK_DPKG_RC=1
    _mock_dpkg
    run is_installed
    assert_failure
}

@test "is_installed returns zero when dpkg reports atuin as ii" {
    _load_module
    MOCK_DPKG_OUTPUT='ii  atuin  18.8.0-1.3  amd64  magical shell history'
    _mock_dpkg
    run is_installed
    assert_success
}

# ── Lifecycle dry-run ────────────────────────────────────────────────────────

@test "every lifecycle action is a no-op in dry-run mode" {
    _load_module
    local _p
    for _p in install upgrade remove purge verify doctor; do
        INIT_UBUNTU_DRY_RUN=true run "${_p}"
        assert_success
        assert_output --partial "DRY-RUN"
    done
}

@test "dry-run install writes no state and deploys nothing into a scratch HOME" {
    _load_module_scratch_home
    INIT_UBUNTU_DRY_RUN=true run install
    assert_success
    [[ ! -e "${INIT_UBUNTU_STATE_DIR}/versions/atuin" ]]
    [[ ! -e "${HOME}/.config/atuin" ]]
    [[ ! -e "${HOME}/.config/fish" ]]
}

@test "dry-run purge leaves deployed config and snippet in place" {
    _load_module_scratch_home
    mkdir -p "${HOME}/.config/atuin" "${HOME}/.config/fish/conf.d"
    : > "${HOME}/.config/atuin/config.toml"
    : > "${HOME}/.config/fish/conf.d/zz-atuin.fish"
    INIT_UBUNTU_DRY_RUN=true run purge
    assert_success
    [[ -f "${HOME}/.config/atuin/config.toml" ]]
    [[ -f "${HOME}/.config/fish/conf.d/zz-atuin.fish" ]]
}

@test "standalone dry-run install creates no files in a scratch HOME" {
    local _home="${INIT_UBUNTU_TEST_SCRATCH}/home"
    mkdir -p "${_home}"
    HOME="${_home}" XDG_STATE_HOME="${_home}/.local/state" \
        run _standalone_module install --dry-run
    assert_success
    local _leftover
    _leftover="$(find "${_home}" -mindepth 1 2>/dev/null)"
    [[ -z "${_leftover}" ]]
}

# ── Config deploy ────────────────────────────────────────────────────────────

@test "install deploys config.toml and the fish snippet (repo copies)" {
    _load_module_scratch_home
    _mock_apt_defaults
    install
    cmp "${MODULE_DIR}/config/atuin/config.toml" "${HOME}/.config/atuin/config.toml"
    cmp "${MODULE_DIR}/config/atuin/zz-atuin.fish" "${HOME}/.config/fish/conf.d/zz-atuin.fish"
    # The snippet is not copied into the atuin config dir.
    [[ ! -e "${HOME}/.config/atuin/zz-atuin.fish" ]]
}

@test "install keeps other fish conf.d files and atuin files" {
    _load_module_scratch_home
    _mock_apt_defaults
    mkdir -p "${HOME}/.config/fish/conf.d" "${HOME}/.config/atuin"
    printf '# other\n' > "${HOME}/.config/fish/conf.d/other.fish"
    printf 'key\n' > "${HOME}/.config/atuin/user.key"
    install
    [[ -f "${HOME}/.config/fish/conf.d/other.fish" ]]
    [[ -f "${HOME}/.config/atuin/user.key" ]]
}

@test "upgrade re-deploys config.toml (repo copy wins over a stale one)" {
    _load_module_scratch_home
    _mock_apt_defaults
    mkdir -p "${HOME}/.config/atuin"
    printf 'stale\n' > "${HOME}/.config/atuin/config.toml"
    upgrade
    cmp "${MODULE_DIR}/config/atuin/config.toml" "${HOME}/.config/atuin/config.toml"
}

@test "deploy is skipped with a warning when the config source is missing" {
    _load_module_scratch_home
    _mock_apt_defaults
    ATUIN_CONFIG_SRC="${INIT_UBUNTU_TEST_SCRATCH}/nope"
    run install
    assert_success
    assert_output --partial "config source missing"
    [[ ! -e "${HOME}/.config/atuin" ]]
}

@test "deploy fails when the destination cannot be created" {
    _load_module_scratch_home
    _mock_apt_defaults
    : > "${HOME}/.config"
    run install
    assert_failure
    assert_output --partial "cannot create"
}

@test "deploy fails when a source file is missing" {
    _load_module_scratch_home
    _mock_apt_defaults
    mkdir -p "${INIT_UBUNTU_TEST_SCRATCH}/src"
    ATUIN_CONFIG_SRC="${INIT_UBUNTU_TEST_SCRATCH}/src"
    run install
    assert_failure
    assert_output --partial "config deploy failed"
}

@test "remove keeps config and snippet (remove vs purge)" {
    _load_module_scratch_home
    _mock_apt_defaults
    install
    remove
    [[ -f "${HOME}/.config/atuin/config.toml" ]]
    [[ -f "${HOME}/.config/fish/conf.d/zz-atuin.fish" ]]
}

@test "purge wipes config and snippet but keeps fish config and history db" {
    _load_module_scratch_home
    _mock_apt_defaults
    install
    printf '# other\n' > "${HOME}/.config/fish/conf.d/other.fish"
    mkdir -p "${HOME}/.local/share/atuin"
    : > "${HOME}/.local/share/atuin/history.db"
    run purge
    assert_success
    assert_output --partial "history database kept"
    [[ ! -e "${HOME}/.config/atuin" ]]
    [[ ! -e "${HOME}/.config/fish/conf.d/zz-atuin.fish" ]]
    [[ -f "${HOME}/.config/fish/conf.d/other.fish" ]]
    [[ -f "${HOME}/.local/share/atuin/history.db" ]]
}

@test "failed apt install leaves no sidecar and nothing deployed (ADR-0015)" {
    _load_module_scratch_home
    MOCK_APT_INSTALL_RC=1
    _mock_apt_defaults
    run module_standalone_main install
    assert_failure
    [[ ! -e "${INIT_UBUNTU_STATE_DIR}/versions/atuin" ]]
    [[ ! -e "${HOME}/.config/atuin" ]]
    [[ ! -e "${HOME}/.config/fish" ]]
}

@test "failed apt upgrade does not re-deploy" {
    _load_module_scratch_home
    MOCK_APT_UPGRADE_RC=1
    _mock_apt_defaults
    run upgrade
    assert_failure
    [[ ! -e "${HOME}/.config/atuin" ]]
}

@test "failed apt purge keeps config and snippet" {
    _load_module_scratch_home
    _mock_apt_defaults
    install
    MOCK_APT_PURGE_RC=1
    run purge
    assert_failure
    [[ -f "${HOME}/.config/atuin/config.toml" ]]
    [[ -f "${HOME}/.config/fish/conf.d/zz-atuin.fish" ]]
}

# ── Sidecar lifecycle (ADR-0001) ─────────────────────────────────────────────

@test "install writes the sidecar with the dpkg-reported version" {
    _load_module_scratch_home
    _mock_apt_defaults
    MOCK_PKG_VERSION="18.8.0-1.3"
    _mock_dpkg_query
    module_standalone_main install
    [[ "$(cat "${INIT_UBUNTU_STATE_DIR}/versions/atuin")" == "18.8.0-1.3" ]]
}

@test "install sidecar falls back to apt-managed when dpkg-query is empty" {
    _load_module_scratch_home
    _mock_apt_defaults
    MOCK_PKG_VERSION=""
    _mock_dpkg_query
    module_standalone_main install
    [[ "$(cat "${INIT_UBUNTU_STATE_DIR}/versions/atuin")" == "apt-managed" ]]
}

@test "purge deletes the sidecar" {
    _load_module_scratch_home
    mkdir -p "${INIT_UBUNTU_STATE_DIR}/versions"
    printf '18.8.0\n' > "${INIT_UBUNTU_STATE_DIR}/versions/atuin"
    _mock_apt_defaults
    module_standalone_main purge
    [[ ! -e "${INIT_UBUNTU_STATE_DIR}/versions/atuin" ]]
}

# ── Idempotency ──────────────────────────────────────────────────────────────

@test "install twice with apt mocked exits 0 both times" {
    _load_module_scratch_home
    _mock_apt_defaults
    run install
    assert_success
    run install
    assert_success
}

# ── verify / doctor / is_outdated ────────────────────────────────────────────

@test "verify fails when not installed" {
    _load_module
    MOCK_IS_INSTALLED_RC=1
    _mock_is_installed
    run verify
    assert_failure
}

@test "verify passes when installed and TEST_VERIFY_CMD succeeds" {
    _load_module
    MOCK_IS_INSTALLED_RC=0
    _mock_is_installed
    TEST_VERIFY_CMD="true"
    run verify
    assert_success
}

@test "doctor fails when not installed" {
    _load_module
    MOCK_IS_INSTALLED_RC=1
    _mock_is_installed
    run doctor
    assert_failure
}

@test "doctor fails when atuin is not runnable" {
    _load_module_scratch_home
    MOCK_IS_INSTALLED_RC=0
    _mock_is_installed
    _fake_atuin_bin 1
    PATH="${INIT_UBUNTU_TEST_SCRATCH}/bin:${PATH}" run doctor
    assert_failure
    assert_output --partial "not runnable"
}

@test "doctor warns (but passes) when config and snippet are missing" {
    _load_module_scratch_home
    MOCK_IS_INSTALLED_RC=0
    _mock_is_installed
    _fake_atuin_bin 0
    PATH="${INIT_UBUNTU_TEST_SCRATCH}/bin:${PATH}" run doctor
    assert_success
    assert_output --partial "config missing"
    assert_output --partial "fish snippet missing"
}

@test "doctor passes quietly when everything is deployed" {
    _load_module_scratch_home
    _mock_apt_defaults
    install
    MOCK_IS_INSTALLED_RC=0
    _mock_is_installed
    _fake_atuin_bin 0
    PATH="${INIT_UBUNTU_TEST_SCRATCH}/bin:${PATH}" run doctor
    assert_success
    refute_output --partial "missing"
}

@test "is_outdated returns zero when apt reports atuin upgradable" {
    _load_module
    MOCK_APT_UPGRADABLE='atuin/resolute-updates 18.8.1-1 amd64 [upgradable from: 18.8.0-1.3]'
    _mock_apt_list
    run is_outdated
    assert_success
}

@test "is_outdated returns nonzero when atuin is not in the upgradable list" {
    _load_module
    MOCK_APT_UPGRADABLE=""
    _mock_apt_list
    run is_outdated
    assert_failure
}

# ── is_recommended / detect ──────────────────────────────────────────────────

@test "is_recommended follows is_installed" {
    _load_module
    MOCK_IS_INSTALLED_RC=0
    _mock_is_installed
    run is_recommended
    assert_failure
    MOCK_IS_INSTALLED_RC=1
    run is_recommended
    assert_success
}

@test "detect follows apt-get on PATH" {
    _load_module
    mkdir -p "${INIT_UBUNTU_TEST_SCRATCH}/bin" "${INIT_UBUNTU_TEST_SCRATCH}/empty-bin"
    printf '#!/bin/sh\nexit 0\n' > "${INIT_UBUNTU_TEST_SCRATCH}/bin/apt-get"
    chmod +x "${INIT_UBUNTU_TEST_SCRATCH}/bin/apt-get"
    PATH="${INIT_UBUNTU_TEST_SCRATCH}/bin:${PATH}" run detect
    assert_success
    PATH="${INIT_UBUNTU_TEST_SCRATCH}/empty-bin" run detect
    assert_failure
}

# ── Dual-mode standalone CLI ─────────────────────────────────────────────────

@test "standalone: with no args prints usage + exits 2" {
    run _standalone_module
    assert_failure 2
    assert_output --partial "Usage:"
}

@test "standalone: unknown phase returns exit 2" {
    run _standalone_module nope
    assert_failure 2
}

@test "standalone: info prints metadata" {
    run _standalone_module info
    assert_success
    assert_output --partial "name:        atuin"
    assert_output --partial "category:    optional"
    assert_output --partial "26.04"
}
