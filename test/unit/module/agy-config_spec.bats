#!/usr/bin/env bats
# test/unit/module/agy-config_spec.bats — module/agy-config.module.sh
#
# smoke / metadata / lifecycle dry-run / module-specific: the renderer drop,
# the jq merge of statusLine (and showFeedbackSurvey=false, #485) into
# settings.json (other keys preserved,
# invalid JSON left untouched), remove semantics, and the statusline.py
# renderer output (#436).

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
    export HOME="${TEST_HOME}"
    # shellcheck source=../../../lib/logger.sh
    source "${LIB_DIR}/logger.sh"
    # shellcheck source=../../../lib/general.sh
    source "${LIB_DIR}/general.sh"
    # shellcheck source=../../../lib/module_helper.sh
    source "${LIB_DIR}/module_helper.sh"
    # shellcheck source=../../../module/agy-config.module.sh
    source "${MODULE_DIR}/agy-config.module.sh"
}

_standalone_module() {
    env -u INIT_UBUNTU_STATE_DIR \
        HOME="${TEST_HOME}" XDG_STATE_HOME="${TEST_HOME}/.local/state" \
        bash "${MODULE_DIR}/agy-config.module.sh" "$@"
}

_dir() { printf '%s/.gemini/antigravity-cli' "${TEST_HOME}"; }
_settings() { printf '%s/settings.json' "$(_dir)"; }
_script() { printf '%s/statusline.py' "$(_dir)"; }

_write_settings() {
    mkdir -p "$(_dir)"
    cat > "$(_settings)"
}

_fake_agy_on_path() {
    mkdir -p "${INIT_UBUNTU_TEST_SCRATCH}/bin"
    printf '#!/bin/sh\nexit 0\n' > "${INIT_UBUNTU_TEST_SCRATCH}/bin/agy"
    chmod +x "${INIT_UBUNTU_TEST_SCRATCH}/bin/agy"
    export PATH="${INIT_UBUNTU_TEST_SCRATCH}/bin:${PATH}"
}

# Render with the repo template; strip ANSI color codes.
_render() {
    python3 -I "${MODULE_DIR}/config/agy/statusline.py" | sed 's/\x1b\[[0-9;]*m//g'
}

# ── Smoke ────────────────────────────────────────────────────────────────────

@test "agy-config module file parses (bash -n)" {
    run bash -n "${MODULE_DIR}/agy-config.module.sh"
    assert_success
}

@test "agy-config defines all 10 lifecycle functions" {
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

@test "agy-config metadata: NAME, CATEGORY, agent tag, depends on jq + python3" {
    _load_module
    [[ "${NAME}" == "agy-config" ]]
    [[ "${CATEGORY}" == "optional" ]]
    [[ "${TAGS[0]}" == "agent" ]]
    [[ " ${DEPENDS_ON[*]} " == *" jq "* && " ${DEPENDS_ON[*]} " == *" python3 "* ]]
    [[ "${SUPPORTS_USER_HOME}" == "true" && "${INSTALL_TARGET_DEFAULT}" == "user-home" ]]
    [[ -n "${DESCRIPTION[en]}" && -n "${DESCRIPTION[zh-TW]}" ]]
}

@test "agy-config ships the renderer template" {
    [[ -f "${MODULE_DIR}/config/agy/statusline.py" ]]
    head -1 "${MODULE_DIR}/config/agy/statusline.py" | grep -q python3
}

# ── Dry-run ──────────────────────────────────────────────────────────────────

@test "agy-config dry-run install/upgrade/remove/purge touch nothing" {
    _load_module
    local _p
    for _p in install upgrade remove purge; do
        INIT_UBUNTU_DRY_RUN=true run "${_p}"
        assert_success
        assert_output --partial "DRY-RUN"
    done
    [[ ! -e "$(_dir)" ]]
}

# ── Install / merge ──────────────────────────────────────────────────────────

@test "install drops an executable renderer and creates settings.json" {
    _load_module
    run install
    assert_success
    [[ -x "$(_script)" ]]
    cmp -s "${MODULE_DIR}/config/agy/statusline.py" "$(_script)"
    [[ "$(jq -r '.statusLine.type' "$(_settings)")" == "command" ]]
    [[ "$(jq -r '.statusLine.command' "$(_settings)")" == "$(_script)" ]]
    is_installed
    run ! is_outdated
    verify
}

@test "install merges statusLine and keeps the other settings keys" {
    _write_settings <<'EOF'
{"trustedWorkspaces": ["/w"], "statusLine": {"type": "command", "command": "/old"}}
EOF
    _load_module
    run install
    assert_success
    [[ "$(jq -r '.trustedWorkspaces[0]' "$(_settings)")" == "/w" ]]
    [[ "$(jq -r '.statusLine.command' "$(_settings)")" == "$(_script)" ]]
}

@test "install treats an empty settings.json as {}" {
    _write_settings < /dev/null
    _load_module
    run install
    assert_success
    [[ "$(jq -r '.statusLine.command' "$(_settings)")" == "$(_script)" ]]
}

@test "install leaves invalid JSON untouched and fails" {
    _write_settings <<'EOF'
{not json
EOF
    _load_module
    run install
    assert_failure
    [[ "$(cat "$(_settings)")" == "{not json" ]]
    [[ -z "$(find "$(_dir)" -name 'settings.json.*')" ]]
}

@test "install fails cleanly when the template is missing" {
    _load_module
    AGY_CONFIG_TEMPLATE="${INIT_UBUNTU_TEST_SCRATCH}/nope.py"
    run install
    assert_failure
    [[ ! -e "$(_settings)" ]]
}

@test "install is idempotent" {
    _load_module
    install
    local _first; _first="$(cat "$(_settings)")"
    install
    upgrade
    [[ "$(cat "$(_settings)")" == "${_first}" ]]
}

@test "is_outdated detects a drifted renderer" {
    _load_module
    install
    printf '# drift\n' >> "$(_script)"
    is_outdated
    run doctor
    assert_success
    assert_output --partial "differs from the shipped template"
}

# ── Feedback survey (#485) ───────────────────────────────────────────────────

@test "install sets showFeedbackSurvey to false and keeps other keys" {
    _write_settings <<'EOF'
{"trustedWorkspaces": ["/w"], "showFeedbackSurvey": true}
EOF
    _load_module
    run install
    assert_success
    [[ "$(jq -r '.showFeedbackSurvey' "$(_settings)")" == "false" ]]
    [[ "$(jq -r '.trustedWorkspaces[0]' "$(_settings)")" == "/w" ]]
    run ! is_outdated
    verify
}

@test "an install without showFeedbackSurvey (pre-#485) is outdated until upgrade" {
    _load_module
    install
    jq 'del(.showFeedbackSurvey)' "$(_settings)" > "$(_settings).tmp"
    mv "$(_settings).tmp" "$(_settings)"
    is_outdated
    run doctor
    assert_success
    assert_output --partial "showFeedbackSurvey is not false"
    upgrade
    run ! is_outdated
}

@test "remove drops showFeedbackSurvey only while it is false" {
    _load_module
    install
    run remove
    assert_success
    [[ "$(jq -r 'has("showFeedbackSurvey")' "$(_settings)")" == "false" ]]
    install
    jq '.showFeedbackSurvey = true' "$(_settings)" > "$(_settings).tmp"
    mv "$(_settings).tmp" "$(_settings)"
    run remove
    assert_success
    [[ "$(jq -r '.showFeedbackSurvey' "$(_settings)")" == "true" ]]
}

@test "post-install message points at /config for account-level telemetry" {
    _load_module
    [[ "${POST_INSTALL_MESSAGE[en]}" == *"/config"*"Enable Telemetry"* ]]
    [[ "${POST_INSTALL_MESSAGE[zh-TW]}" == *"/config"*"Enable Telemetry"* ]]
}

# ── Remove / purge ───────────────────────────────────────────────────────────

@test "remove deletes the renderer and only our statusLine key" {
    _write_settings <<'EOF'
{"trustedWorkspaces": ["/w"]}
EOF
    _load_module
    install
    run remove
    assert_success
    [[ ! -e "$(_script)" ]]
    [[ "$(jq -r 'has("statusLine")' "$(_settings)")" == "false" ]]
    [[ "$(jq -r '.trustedWorkspaces[0]' "$(_settings)")" == "/w" ]]
    run ! is_installed
}

@test "remove keeps a user-defined custom statusLine command" {
    _write_settings <<'EOF'
{"statusLine": {"type": "command", "command": "/my/own"}}
EOF
    _load_module
    run remove
    assert_success
    [[ "$(jq -r '.statusLine.command' "$(_settings)")" == "/my/own" ]]
}

@test "remove and purge are no-ops when nothing is installed" {
    _load_module
    run remove
    assert_success
    run purge
    assert_success
    [[ ! -e "$(_settings)" ]]
}

# ── detect / is_recommended / doctor ─────────────────────────────────────────

@test "detect succeeds with a HOME directory" {
    _load_module
    detect
}

@test "is_recommended needs agy on PATH and the statusline not yet wired" {
    _load_module
    PATH="/nonexistent" run is_recommended
    assert_failure
    _fake_agy_on_path
    run is_recommended
    assert_success
    install
    run is_recommended
    assert_failure
}

@test "doctor fails when not installed" {
    _load_module
    run doctor
    assert_failure
}

# ── Renderer ─────────────────────────────────────────────────────────────────

@test "statusline.py renders the two-row layout from an agy payload" {
    local _cwd="${INIT_UBUNTU_TEST_SCRATCH}/proj"
    mkdir -p "${_cwd}"
    run _render <<EOF
{"model": {"display_name": "Gemini (High)"},
 "context_window": {"used_percentage": 12.7},
 "quota": {"gemini-weekly": {"remaining_fraction": 0.75, "reset_in_seconds": 200000}},
 "workspace": {"current_dir": "${_cwd}"}}
EOF
    assert_success
    [[ "${lines[0]}" == "Gemini (High) | Ctx 12% | Usage: 7d 25% ↻ 2d" ]]
    [[ "${lines[1]}" == *"proj" ]]
}

@test "statusline.py shows git branch and change counts inside a repo" {
    local _repo="${INIT_UBUNTU_TEST_SCRATCH}/repo"
    git init -q -b main "${_repo}"
    printf 'a\n' > "${_repo}/f"
    git -C "${_repo}" add f
    git -C "${_repo}" -c user.name=t -c user.email=t@example.invalid commit -qm init
    printf 'b\n' >> "${_repo}/f"
    run _render <<EOF
{"workspace": {"current_dir": "${_repo}"}}
EOF
    assert_success
    [[ "${lines[1]}" == *"| ⎇ main | (+1,-0)" ]]
}

@test "statusline.py shortens Windows paths only when the separator is a backslash" {
    run python3 -I - "${MODULE_DIR}/config/agy/statusline.py" <<'EOF'
import os, runpy, sys
short_path = runpy.run_path(sys.argv[1])["short_path"]
os.path.expanduser = lambda _: "C:\\Users\\me"
print(short_path("C:\\Users\\me\\work\\proj"))
os.sep = "\\"
print("path=" + short_path("C:\\Users\\me\\work\\proj"))
print(short_path("C:\\Users\\me"))
print(short_path("D:\\data\\proj"))
EOF
    assert_success
    [[ "${lines[0]}" == 'C:\Users\me\work\proj' ]]
    [[ "${lines[1]}" == "path=~/w/proj" ]]
    [[ "${lines[2]}" == "~" ]]
    [[ "${lines[3]}" == "D:/d/proj" ]]
}

@test "statusline.py degrades gracefully on empty or invalid input" {
    run _render <<<'not json'
    assert_success
    [[ "${lines[0]}" == "?" ]]
    run _render <<<'{"model": "x", "quota": [], "context_window": {"used_percentage": "n/a"}}'
    assert_success
    [[ "${lines[0]}" == "?" ]]
}

# ── Standalone ───────────────────────────────────────────────────────────────

@test "standalone install then remove round-trips in a scratch HOME" {
    run _standalone_module install
    assert_success
    [[ -x "$(_script)" ]]
    run _standalone_module remove
    assert_success
    [[ ! -e "$(_script)" ]]
}
