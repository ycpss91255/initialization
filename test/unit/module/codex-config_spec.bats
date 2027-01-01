#!/usr/bin/env bats
# test/unit/module/codex-config_spec.bats — module/codex-config.module.sh
#
# smoke / metadata / lifecycle dry-run / module-specific: the [tui]
# status_line upsert must preserve every other key, section and comment of
# ~/.codex/config.toml, be idempotent, and remove only the managed line (#436).
# The [analytics] / [feedback] `enabled = false` switches (#484) follow the
# same upsert / drop rules.

load "${BATS_TEST_DIRNAME}/../../helper/common"

setup() {
    setup_test_env
    export LOG_LEVEL=INFO
    export LOG_COLOR=false
    TEST_HOME="${INIT_UBUNTU_TEST_SCRATCH}/home"
    mkdir -p "${TEST_HOME}"
    export TEST_HOME
    unset CODEX_HOME
}

teardown() {
    teardown_test_env
}

_load_module() {
    export HOME="${TEST_HOME}"
    # shellcheck source=../../../lib/logger.sh
    source "${LIB_DIR}/logger.sh"
    # shellcheck source=../../../lib/general.sh
    source "${LIB_DIR}/general.sh"
    # shellcheck source=../../../lib/module_helper.sh
    source "${LIB_DIR}/module_helper.sh"
    # shellcheck source=../../../module/codex-config.module.sh
    source "${MODULE_DIR}/codex-config.module.sh"
}

_standalone_module() {
    env -u INIT_UBUNTU_STATE_DIR \
        HOME="${TEST_HOME}" XDG_STATE_HOME="${TEST_HOME}/.local/state" \
        bash "${MODULE_DIR}/codex-config.module.sh" "$@"
}

_cfg() { printf '%s/.codex/config.toml' "${TEST_HOME}"; }

_write_cfg() {
    mkdir -p "${TEST_HOME}/.codex"
    cat > "$(_cfg)"
}

_wanted() { grep -m1 '^status_line' "${MODULE_DIR}/config/codex/status_line.toml"; }

_fake_codex_on_path() {
    mkdir -p "${INIT_UBUNTU_TEST_SCRATCH}/bin"
    printf '#!/bin/sh\nexit 0\n' > "${INIT_UBUNTU_TEST_SCRATCH}/bin/codex"
    chmod +x "${INIT_UBUNTU_TEST_SCRATCH}/bin/codex"
    export PATH="${INIT_UBUNTU_TEST_SCRATCH}/bin:${PATH}"
}

# ── Smoke ────────────────────────────────────────────────────────────────────

@test "codex-config module file parses (bash -n)" {
    run bash -n "${MODULE_DIR}/codex-config.module.sh"
    assert_success
}

@test "codex-config defines all 10 lifecycle functions" {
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

# ── Metadata ─────────────────────────────────────────────────────────────────

@test "codex-config metadata: NAME, CATEGORY, agent tag, depends on codex" {
    _load_module
    [[ "${NAME}" == "codex-config" ]]
    [[ "${CATEGORY}" == "optional" ]]
    [[ "${TAGS[0]}" == "agent" ]]
    [[ "${#DEPENDS_ON[@]}" -eq 1 && "${DEPENDS_ON[0]}" == "codex" ]]
    [[ "${SUPPORTS_USER_HOME}" == "true" && "${INSTALL_TARGET_DEFAULT}" == "user-home" ]]
    [[ -n "${DESCRIPTION[en]}" && -n "${DESCRIPTION[zh-TW]}" ]]
}

@test "codex-config template ships exactly one status_line line" {
    [[ "$(grep -c '^status_line' "${MODULE_DIR}/config/codex/status_line.toml")" -eq 1 ]]
    _wanted | grep -q '"model-with-reasoning"'
    _wanted | grep -q '"weekly-limit"'
}

@test "codex-config honors CODEX_HOME for the destination" {
    export CODEX_HOME="${TEST_HOME}/alt-codex"
    _load_module
    [[ "${CODEX_CONFIG_DEST}" == "${TEST_HOME}/alt-codex/config.toml" ]]
}

# ── Dry-run ──────────────────────────────────────────────────────────────────

@test "codex-config dry-run install/upgrade/remove/purge touch nothing" {
    _load_module
    local _p
    for _p in install upgrade remove purge; do
        INIT_UBUNTU_DRY_RUN=true run "${_p}"
        assert_success
        assert_output --partial "DRY-RUN"
    done
    [[ ! -e "$(_cfg)" ]]
}

# ── Upsert behavior ──────────────────────────────────────────────────────────

@test "install creates config.toml with [tui] status_line when missing" {
    _load_module
    run install
    assert_success
    grep -qx '\[tui\]' "$(_cfg)"
    grep -qxF "$(_wanted)" "$(_cfg)"
    is_installed
    run ! is_outdated
    verify
}

@test "install appends a [tui] section and keeps other sections" {
    _write_cfg <<'EOF'
model = "gpt"

[features]
hooks = true
EOF
    _load_module
    run install
    assert_success
    grep -qx 'model = "gpt"' "$(_cfg)"
    grep -qx 'hooks = true' "$(_cfg)"
    [[ "$(awk '/^\[tui\]/{getline; print}' "$(_cfg)")" == "$(_wanted)" ]]
}

@test "install inserts into an existing [tui] and preserves its other keys" {
    _write_cfg <<'EOF'
[tui]
# comment kept
terminal_title = ["spinner", "thread-title"]

[features]
hooks = true
EOF
    _load_module
    run install
    assert_success
    grep -qx '# comment kept' "$(_cfg)"
    grep -qx 'terminal_title = \["spinner", "thread-title"\]' "$(_cfg)"
    grep -qx 'hooks = true' "$(_cfg)"
    [[ "$(grep -c '^\[tui\]' "$(_cfg)")" -eq 1 ]]
    [[ "$(grep -c '^status_line' "$(_cfg)")" -eq 1 ]]
}

@test "install replaces a stale single-line status_line and is outdated before" {
    _write_cfg <<'EOF'
[tui]
status_line = ["model"]
EOF
    _load_module
    is_installed
    is_outdated
    run install
    assert_success
    [[ "$(grep -c '^status_line' "$(_cfg)")" -eq 1 ]]
    grep -qxF "$(_wanted)" "$(_cfg)"
    run ! is_outdated
}

@test "install replaces a multi-line status_line array without leftovers" {
    _write_cfg <<'EOF'
[tui]
status_line = [
  "model",
  "current-dir",
]
terminal_title = ["spinner"]
EOF
    _load_module
    run install
    assert_success
    run ! grep -q '^  "model",' "$(_cfg)"
    run ! grep -qx ']' "$(_cfg)"
    grep -qx 'terminal_title = \["spinner"\]' "$(_cfg)"
    grep -qxF "$(_wanted)" "$(_cfg)"
}

@test "status_line in another table is not treated as installed" {
    _write_cfg <<'EOF'
[profiles.x]
status_line = ["model"]
EOF
    _load_module
    run ! is_installed
    run install
    assert_success
    grep -qx 'status_line = \["model"\]' "$(_cfg)"
    is_installed
}

@test "install is idempotent (byte-identical second run)" {
    _write_cfg <<'EOF'
[tui]
terminal_title = ["spinner"]
EOF
    _load_module
    install
    local _first; _first="$(cat "$(_cfg)")"
    install
    upgrade
    [[ "$(cat "$(_cfg)")" == "${_first}" ]]
}

@test "install preserves the config file mode" {
    _write_cfg <<'EOF'
[tui]
EOF
    chmod 600 "$(_cfg)"
    _load_module
    install
    [[ "$(stat -c %a "$(_cfg)")" == "600" ]]
}

@test "install fails cleanly when the template is missing" {
    _load_module
    CODEX_CONFIG_TEMPLATE="${INIT_UBUNTU_TEST_SCRATCH}/nope.toml"
    run install
    assert_failure
    [[ ! -e "$(_cfg)" ]]
}

# ── Privacy switches (#484) ──────────────────────────────────────────────────

# Print the line right after the given table header.
_after() { awk -v h="[$1]" '$0 == h {getline; print; exit}' "$(_cfg)"; }

@test "install disables analytics and feedback in a fresh config" {
    _load_module
    run install
    assert_success
    [[ "$(_after analytics)" == "enabled = false" ]]
    [[ "$(_after feedback)" == "enabled = false" ]]
    [[ "$(grep -c '^\[analytics\]' "$(_cfg)")" -eq 1 ]]
    [[ "$(grep -c '^\[feedback\]' "$(_cfg)")" -eq 1 ]]
}

@test "install flips an existing enabled = true and keeps sibling keys" {
    _write_cfg <<'EOF'
[analytics]
enabled = true
note = "kept"

[feedback]
# own comment
enabled = true
EOF
    _load_module
    run install
    assert_success
    run ! grep -q 'enabled = true' "$(_cfg)"
    [[ "$(grep -c '^enabled = false' "$(_cfg)")" -eq 2 ]]
    grep -qx 'note = "kept"' "$(_cfg)"
    grep -qx '# own comment' "$(_cfg)"
    [[ "$(grep -c '^\[analytics\]' "$(_cfg)")" -eq 1 ]]
}

@test "enabled keys in other tables are untouched" {
    _write_cfg <<'EOF'
[features]
enabled = true

[analytics.extra]
enabled = true
EOF
    _load_module
    install
    [[ "$(_after features)" == "enabled = true" ]]
    [[ "$(_after analytics.extra)" == "enabled = true" ]]
    [[ "$(_after analytics)" == "enabled = false" ]]
}

@test "a status_line-only install (pre-#484) is outdated until upgrade" {
    _load_module
    _write_cfg <<EOF
[tui]
$(_wanted)
EOF
    is_installed
    is_outdated
    run ! verify
    run doctor
    assert_success
    assert_output --partial "enabled is not false"
    upgrade
    run ! is_outdated
    verify
}

@test "remove drops only the managed enabled = false and empty tables" {
    _write_cfg <<'EOF'
model = "gpt"

[feedback]
enabled = false
keep = 1
EOF
    _load_module
    install
    run remove
    assert_success
    run ! grep -q '^\[analytics\]' "$(_cfg)"
    grep -qx '\[feedback\]' "$(_cfg)"
    grep -qx 'keep = 1' "$(_cfg)"
    run ! grep -q '^enabled' "$(_cfg)"
    grep -qx 'model = "gpt"' "$(_cfg)"
}

@test "remove keeps a user-set enabled = true" {
    _load_module
    install
    sed -i '/^\[analytics\]/{n;s/false/true/}' "$(_cfg)"
    run remove
    assert_success
    [[ "$(_after analytics)" == "enabled = true" ]]
    run ! grep -q '^\[feedback\]' "$(_cfg)"
}

# ── Remove / purge ───────────────────────────────────────────────────────────

@test "remove drops only the status_line line" {
    _write_cfg <<'EOF'
[tui]
terminal_title = ["spinner"]

[features]
hooks = true
EOF
    _load_module
    install
    run remove
    assert_success
    run ! grep -q '^status_line' "$(_cfg)"
    grep -qx 'terminal_title = \["spinner"\]' "$(_cfg)"
    grep -qx 'hooks = true' "$(_cfg)"
    run ! is_installed
}

@test "remove and purge are no-ops when not installed" {
    _load_module
    run remove
    assert_success
    run purge
    assert_success
    [[ ! -e "$(_cfg)" ]]
}

# ── detect / is_recommended / doctor ─────────────────────────────────────────

@test "detect succeeds with a HOME directory" {
    _load_module
    detect
}

@test "is_recommended needs codex on PATH and no status_line yet" {
    _load_module
    PATH="/nonexistent" run is_recommended
    assert_failure
    _fake_codex_on_path
    run is_recommended
    assert_success
    install
    run is_recommended
    assert_failure
}

@test "doctor fails when not installed and passes after install" {
    _load_module
    run doctor
    assert_failure
    install
    _fake_codex_on_path
    run doctor
    assert_success
}

@test "doctor warns on drift but still passes" {
    _write_cfg <<'EOF'
[tui]
status_line = ["model"]
EOF
    _load_module
    run doctor
    assert_success
    assert_output --partial "differs from the shipped template"
}

# ── Standalone ───────────────────────────────────────────────────────────────

@test "standalone install then remove round-trips in a scratch HOME" {
    run _standalone_module install
    assert_success
    grep -qxF "$(_wanted)" "$(_cfg)"
    run _standalone_module remove
    assert_success
    run ! grep -q '^status_line' "$(_cfg)"
    run ! grep -q '^enabled' "$(_cfg)"
}
