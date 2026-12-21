#!/usr/bin/env bats
# shellcheck disable=SC2317  # mocks defined inside @test blocks (e.g. `is_installed() { return 0; }`) are dispatched indirectly via the module under test or `run` — https://www.shellcheck.net/wiki/SC2317
# test/unit/module/starship_spec.bats — module/starship.module.sh
#
# Covers (Q29): smoke / metadata / lifecycle dry-run / no-side-fx /
# idempotency / Sidecar (ADR-0001) / standalone CLI (AC-25). Mirrors
# eza_spec.bats (same github-release archetype, stable-URL asset).

load "${BATS_TEST_DIRNAME}/../../helper/common"

setup() {
    setup_test_env
    export LOG_LEVEL=INFO
    export LOG_COLOR=false
    TEST_HOME="${INIT_UBUNTU_TEST_SCRATCH}/home"
    mkdir -p "${TEST_HOME}"
    export TEST_HOME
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
    # shellcheck source=../../../module/starship.module.sh
    source "${MODULE_DIR}/starship.module.sh"
}

# Point every mutable path at the scratch dir, neutralize sudo, and stub the
# network fetch so install()/upgrade() run for real (Sidecar) without a download.
_sandbox_module() {
    HOME="${TEST_HOME}"
    INSTALL_DIR="${INIT_UBUNTU_TEST_SCRATCH}/opt/starship"
    BIN_LINK="${INIT_UBUNTU_TEST_SCRATCH}/bin/starship"
    USE_SUDO=false
    _module_github_release_fetch_and_install() {
        mkdir -p "${INSTALL_DIR}" "${BIN_LINK%/*}"
        printf '#!/bin/sh\necho "starship 1.27.0"\n' > "${INSTALL_DIR}/starship"
        chmod +x "${INSTALL_DIR}/starship"
        ln -sfn "${INSTALL_DIR}/starship" "${BIN_LINK}"
    }
}

_standalone_module() {
    bash "${MODULE_DIR}/starship.module.sh" "$@"
}

_sidecar_path() {
    printf '%s/versions/starship' "${INIT_UBUNTU_STATE_DIR}"
}

# ── Smoke ────────────────────────────────────────────────────────────────────

@test "starship module file parses (bash -n)" {
    run bash -n "${MODULE_DIR}/starship.module.sh"
    assert_success
}

@test "starship module defines all 10 lifecycle functions" {
    _load_module
    local _fn
    for _fn in detect is_recommended is_installed install upgrade \
               remove purge verify is_outdated doctor; do
        declare -F "${_fn}" >/dev/null || {
            printf "missing lifecycle fn: %s\n" "${_fn}" >&2
            return 1
        }
    done
}

# ── Metadata ─────────────────────────────────────────────────────────────────

@test "starship module declares NAME=starship, CATEGORY=optional, TAGS has shell" {
    _load_module
    [[ "${NAME}" == "starship" ]]
    [[ "${CATEGORY}" == "optional" ]]
    [[ " ${TAGS[*]} " == *" shell "* ]]
}

@test "starship DEPENDS_ON is curl only" {
    _load_module
    [[ "${#DEPENDS_ON[@]}" -eq 1 ]]
    [[ "${DEPENDS_ON[0]}" == "curl" ]]
}

@test "starship DESCRIPTION is associative with en + zh-TW entries" {
    _load_module
    local _decl; _decl="$(declare -p DESCRIPTION 2>/dev/null)"
    [[ "${_decl}" == 'declare -'*A* ]]
    [[ -n "$(module_get_description en)" ]]
    [[ -n "$(module_get_description zh-TW)" ]]
}

@test "starship SUPPORTED_UBUNTU includes 22.04 24.04 26.04" {
    _load_module
    [[ " ${SUPPORTED_UBUNTU[*]} " == *" 22.04 "* ]]
    [[ " ${SUPPORTED_UBUNTU[*]} " == *" 24.04 "* ]]
    [[ " ${SUPPORTED_UBUNTU[*]} " == *" 26.04 "* ]]
}

@test "starship archetype data points at starship/starship with a musl tarball" {
    _load_module
    [[ "${GITHUB_REPO}" == "starship/starship" ]]
    [[ "${BIN_NAME}" == "starship" ]]
    [[ "${GITHUB_ASSET_PATTERN}" == "starship-$(uname -m)-unknown-linux-musl.tar.gz" ]]
    [[ "${BIN_PATH_IN_TAR}" == "starship" ]]
    [[ "${STRIP_COMPONENTS}" -eq 0 ]]
}

@test "starship asset name is version-free (stable releases/latest/download URL applies)" {
    _load_module
    [[ "${GITHUB_ASSET_PATTERN}" != *"<"* ]]
    [[ "${GITHUB_ASSET_PATTERN}" != *[0-9].[0-9]* ]]
}

@test "starship owns no config of its own (prompt config ships with the zsh module)" {
    _load_module
    [[ "${#CONFIG_PATHS[@]}" -eq 0 ]]
}

@test "starship module RISK_LEVEL=low" {
    _load_module
    [[ "${RISK_LEVEL}" == "low" ]]
}

# ── detect ───────────────────────────────────────────────────────────────────

@test "detect returns 0 on x86_64 and aarch64" {
    _load_module
    uname() { printf 'x86_64\n'; }
    run detect
    assert_success
    uname() { printf 'aarch64\n'; }
    run detect
    assert_success
}

@test "detect returns nonzero on an arch with no musl tarball" {
    _load_module
    uname() { printf 'armv7l\n'; }
    run detect
    assert_failure
}

# ── is_installed ─────────────────────────────────────────────────────────────

@test "is_installed returns nonzero on a fresh test container" {
    _load_module
    BIN_LINK="${INIT_UBUNTU_TEST_SCRATCH}/no/such/starship"
    run is_installed
    assert_failure
}

@test "is_installed returns 0 when BIN_LINK is an executable" {
    _load_module
    BIN_LINK="${INIT_UBUNTU_TEST_SCRATCH}/bin/starship"
    mkdir -p "${BIN_LINK%/*}"
    printf '#!/bin/sh\n' > "${BIN_LINK}"
    chmod +x "${BIN_LINK}"
    run is_installed
    assert_success
}

# ── Dry-run is a no-op for every Action Phase ────────────────────────────────

@test "every Action Phase is a DRY-RUN no-op" {
    _load_module
    local _phase
    for _phase in install upgrade remove purge verify; do
        INIT_UBUNTU_DRY_RUN=true run "${_phase}"
        assert_success
        assert_output --partial "DRY-RUN"
    done
}

@test "dry-run install performs zero filesystem writes (AC-12 pattern)" {
    _load_module
    _sandbox_module
    INIT_UBUNTU_DRY_RUN=true run install
    assert_success
    [[ ! -e "$(_sidecar_path)" ]]
    [[ ! -e "${INSTALL_DIR}" ]]
    [[ -z "$(find "${TEST_HOME}" -mindepth 1 2>/dev/null)" ]]
}

# ── Idempotency + no shell-rc side effects ───────────────────────────────────

@test "install short-circuits when is_installed returns 0 (idempotency)" {
    _load_module
    _sandbox_module
    is_installed() { return 0; }
    run install
    assert_success
    assert_output --partial "already installed"
}

@test "install does not touch any shell rc (the zsh module wires the prompt)" {
    _load_module
    _sandbox_module
    printf '# rc\n' > "${TEST_HOME}/.bashrc"
    printf '# rc\n' > "${TEST_HOME}/.zshrc"
    run install
    assert_success
    [[ "$(cat "${TEST_HOME}/.bashrc")" == "# rc" ]]
    [[ "$(cat "${TEST_HOME}/.zshrc")" == "# rc" ]]
}

@test "remove is idempotent: second run still exits 0" {
    _load_module
    _sandbox_module
    install
    remove
    run remove
    assert_success
}

# ── Sidecar (ADR-0001) ───────────────────────────────────────────────────────

@test "install writes the parsed binary version to the Sidecar" {
    _load_module
    _sandbox_module
    run module_standalone_main install
    assert_success
    [[ "$(cat "$(_sidecar_path)")" == "1.27.0" ]]
}

@test "remove and purge delete the Sidecar" {
    _load_module
    _sandbox_module
    module_standalone_main install
    module_standalone_main remove
    [[ ! -e "$(_sidecar_path)" ]]
    module_standalone_main install
    module_standalone_main purge
    [[ ! -e "$(_sidecar_path)" ]]
}

@test "install never touches state.json (AC-23 pattern, ADR-0001)" {
    _load_module
    _sandbox_module
    printf '{"version":"0.1.0","installed":{}}\n' > "${INIT_UBUNTU_STATE_DIR}/state.json"
    module_standalone_main install
    [[ "$(cat "${INIT_UBUNTU_STATE_DIR}/state.json")" == '{"version":"0.1.0","installed":{}}' ]]
}

@test "_starship_local_version reports unknown when the binary is not runnable" {
    _load_module
    BIN_LINK="${INIT_UBUNTU_TEST_SCRATCH}/no/such/starship"
    BIN_NAME="starship-not-on-path-xyz"
    run _starship_local_version
    assert_success
    assert_output "unknown"
}

# ── is_recommended / is_outdated / doctor ────────────────────────────────────

@test "is_recommended: nonzero when installed, zero when not" {
    _load_module
    is_installed() { return 0; }
    run is_recommended
    assert_failure
    is_installed() { return 1; }
    run is_recommended
    assert_success
}

@test "is_outdated returns nonzero when no Sidecar exists (no network hit)" {
    _load_module
    get_github_pkg_latest_version() {
        printf 'network must not be queried without a Sidecar\n' >&2
        return 1
    }
    run is_outdated
    assert_failure
    refute_output --partial "network must not be queried"
}

@test "is_outdated: zero when the Sidecar differs from latest, nonzero when equal" {
    _load_module
    mkdir -p "${INIT_UBUNTU_STATE_DIR}/versions"
    get_github_pkg_latest_version() {
        local -n _out="${1}"
        _out="99.0.0"
    }
    printf '0.1.0\n' > "$(_sidecar_path)"
    run is_outdated
    assert_success
    printf '99.0.0\n' > "$(_sidecar_path)"
    run is_outdated
    assert_failure
}

@test "doctor returns nonzero when starship is not installed" {
    _load_module
    is_installed() { return 1; }
    run doctor
    assert_failure
}

@test "doctor passes and warns (read-only) when the Sidecar is missing" {
    _load_module
    _sandbox_module
    _module_github_release_fetch_and_install
    [[ ! -e "$(_sidecar_path)" ]]
    run doctor
    assert_success
    assert_output --partial "Sidecar missing"
    [[ ! -e "$(_sidecar_path)" ]]
}

# ── Standalone CLI (dual-mode footer) ────────────────────────────────────────

@test "standalone: with no args prints usage + exits 2" {
    run _standalone_module
    assert_failure 2
    assert_output --partial "Usage:"
}

@test "standalone: install --dry-run prints DRY-RUN + exits 0" {
    run _standalone_module install --dry-run
    assert_success
    assert_output --partial "DRY-RUN"
}

@test "standalone: --version prints NAME" {
    run _standalone_module --version
    assert_success
    assert_output --partial "starship"
}

@test "standalone: unknown phase returns exit 2" {
    run _standalone_module nope
    assert_failure 2
}

@test "standalone: info prints metadata (name / category / tags)" {
    run _standalone_module info
    assert_success
    assert_output --partial "name:        starship"
    assert_output --partial "category:    optional"
    assert_output --partial "shell"
}

@test "standalone: status reports installed=no on a fresh container" {
    HOME="${TEST_HOME}" run _standalone_module status
    assert_success
    assert_output --partial "installed:   no"
}

@test "standalone: all 10 lifecycle phases run without 'not implemented' (AC-25)" {
    local _phase _rc
    for _phase in install upgrade remove purge verify doctor detect \
                  is-installed is-recommended is-outdated; do
        HOME="${TEST_HOME}" run _standalone_module "${_phase}" --dry-run
        _rc="${status}"
        if [[ "${_rc}" -eq 2 ]] || [[ "${output}" == *"not implemented"* ]]; then
            printf "phase %s hit not-implemented (rc=%s)\noutput: %s\n" \
                "${_phase}" "${_rc}" "${output}" >&2
            return 1
        fi
    done
}
