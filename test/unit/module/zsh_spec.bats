#!/usr/bin/env bats
# test/unit/module/zsh_spec.bats — module/zsh.module.sh
#
# Smoke / metadata / lifecycle dry-run / no-side-fx / idempotency / standalone
# CLI / module-specific: apt archetype with overridden install/upgrade/purge
# (config merge + zsh-completions clone + ~/.zshrc marker + opt-in chsh), a
# fish->zsh parity guard, and real-zsh checks of the shipped config (skipped
# when zsh is not installed, like the fish checks in completion_spec.bats).

bats_require_minimum_version 1.5.0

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
    # shellcheck source=../../../module/zsh.module.sh
    source "${MODULE_DIR}/zsh.module.sh"
}

_standalone_module() {
    bash "${MODULE_DIR}/zsh.module.sh" "$@"
}

# Point HOME at a scratch dir so config drops / purges never touch the real
# HOME. Must run BEFORE _load_module (CONFIG_PATHS bakes ${HOME} at source).
_scratch_home() {
    HOME="${INIT_UBUNTU_TEST_SCRATCH}/home"
    mkdir -p "${HOME}"
    export HOME
}

# ── Controllable mocks (each defined once, parameterized by MOCK_*) ──────────

_mock_is_installed() {
    is_installed() { return "${MOCK_IS_INSTALLED_RC:-0}"; }
}

# dpkg mock: MOCK_DPKG_RC nonzero = every query fails; MOCK_DPKG_MISSING_PKG
# = one package name that reports not-installed.
_mock_dpkg() {
    dpkg() {
        [[ "${MOCK_DPKG_RC:-0}" -eq 0 ]] || return "${MOCK_DPKG_RC}"
        if [[ "${2:-}" == "${MOCK_DPKG_MISSING_PKG:-__none__}" ]]; then
            return 1
        fi
        printf 'ii  %s  1.0  amd64  mock package\n' "${2:-}"
    }
}

_mock_apt_defaults() {
    module_default_apt_install() { return "${MOCK_APT_INSTALL_RC:-0}"; }
    module_default_apt_upgrade() { return "${MOCK_APT_UPGRADE_RC:-0}"; }
    module_default_apt_remove()  { return "${MOCK_APT_REMOVE_RC:-0}"; }
    module_default_apt_purge()   { return "${MOCK_APT_PURGE_RC:-0}"; }
}

_mock_apt_list() {
    apt() { printf '%s' "${MOCK_APT_UPGRADABLE:-}"; }
}

# git mock: records args, MOCK_GIT_RC (default 0). `git clone ... <dir>` also
# creates <dir>/.git so a second run takes the pull branch.
_mock_git() {
    git() {
        printf 'git-called: %s\n' "$*"
        if [[ "${1:-}" == "clone" && "${MOCK_GIT_RC:-0}" -eq 0 ]]; then
            mkdir -p "${*: -1}/.git"
        fi
        return "${MOCK_GIT_RC:-0}"
    }
}

_mock_sudo() {
    sudo() {
        printf 'sudo: %s\n' "$*"
        return "${MOCK_SUDO_RC:-0}"
    }
}

_mock_have_sudo() {
    have_sudo_access() { return "${MOCK_SUDO_ACCESS_RC:-0}"; }
}

_mock_backup_file() {
    backup_file() { printf 'backup-called: %s\n' "$*"; }
}

# Install with the apt + git + chsh edges neutralized but the config drop and
# rc wiring real.
_mock_install_edges() {
    _mock_apt_defaults
    _mock_git
    _mock_backup_file
}

# A stub zsh on PATH (for the chsh path resolution).
_stub_zsh() {
    local _bin="${INIT_UBUNTU_TEST_SCRATCH}/bin"
    mkdir -p "${_bin}"
    printf '#!/bin/sh\nexit 0\n' > "${_bin}/zsh"
    chmod +x "${_bin}/zsh"
    printf '%s' "${_bin}"
}

# ── Smoke ────────────────────────────────────────────────────────────────────

@test "zsh module file parses (bash -n)" {
    run bash -n "${MODULE_DIR}/zsh.module.sh"
    assert_success
}

@test "zsh module sources cleanly in engine mode (MODULE_STANDALONE=false)" {
    _load_module
    [[ "${MODULE_STANDALONE}" == "false" ]]
}

@test "zsh module defines the 9 implemented lifecycle functions" {
    _load_module
    local _fn
    for _fn in detect is_recommended is_installed install upgrade \
               remove purge verify is_outdated; do
        declare -F "${_fn}" >/dev/null || {
            printf 'missing lifecycle function: %s\n' "${_fn}" >&2
            return 1
        }
    done
}

@test "zsh module inherits doctor from the apt archetype macro (ADR-0002)" {
    _load_module
    run declare -F doctor
    assert_success
}

# ── Config payload ───────────────────────────────────────────────────────────

@test "zsh module ships its config payload at module/config/zsh" {
    [[ -d "${MODULE_DIR}/config/zsh" ]]
    [[ -f "${MODULE_DIR}/config/zsh/.zshrc" ]]
    [[ -f "${MODULE_DIR}/config/zsh/starship.toml" ]]
}

@test "payload ships the numbered conf.d snippets" {
    local _f
    for _f in 10-path-editor 20-keychain 30-alias 40-history \
              50-keybindings 60-integrations 90-plugins; do
        [[ -f "${MODULE_DIR}/config/zsh/conf.d/${_f}.zsh" ]] || {
            printf 'missing conf.d/%s.zsh\n' "${_f}" >&2
            return 1
        }
    done
}

@test "payload ships the 15 autoloaded functions and 5 completions" {
    local _f
    for _f in claude-ls claude-rm ctop docker-build-run docker-exec docker-run \
              etc ezc ezk pj rm stc system-update-upgrade szc tmuxp-ssh upto yazi; do
        [[ -f "${MODULE_DIR}/config/zsh/functions/${_f}" ]] || {
            printf 'missing functions/%s\n' "${_f}" >&2
            return 1
        }
    done
    for _f in _setup_ubuntu _tmuxp-ssh _claude-rm _upto _pj; do
        [[ -f "${MODULE_DIR}/config/zsh/completions/${_f}" ]] || {
            printf 'missing completions/%s\n' "${_f}" >&2
            return 1
        }
    done
}

# ── fish -> zsh parity guard ─────────────────────────────────────────────────
# Every fish function / completion must have a zsh counterpart (or be listed
# below with the reason it was renamed). Catches the drift that happens when a
# function is added to module/config/fish and forgotten here.

@test "every fish function has a zsh counterpart (renames: efc->ezc sfc->szc ehk->ezk)" {
    local _fish _name _zsh
    for _fish in "${MODULE_DIR}"/config/fish/functions/*.fish; do
        _name="$(basename "${_fish}" .fish)"
        case "${_name}" in
            efc) _zsh=ezc ;;
            sfc) _zsh=szc ;;
            ehk) _zsh=ezk ;;
            *)   _zsh="${_name}" ;;
        esac
        [[ -f "${MODULE_DIR}/config/zsh/functions/${_zsh}" ]] || {
            printf 'fish function %s has no zsh counterpart (expected functions/%s)\n' \
                "${_name}" "${_zsh}" >&2
            return 1
        }
    done
}

@test "every fish completion has a zsh _completion counterpart" {
    local _fish _name
    for _fish in "${MODULE_DIR}"/config/fish/completions/*.fish; do
        _name="$(basename "${_fish}" .fish)"
        [[ -f "${MODULE_DIR}/config/zsh/completions/_${_name}" ]] || {
            printf 'fish completion %s has no zsh counterpart\n' "${_name}" >&2
            return 1
        }
    done
}

@test "every fish alias.fish alias has a zsh counterpart" {
    local _a
    for _a in ll la l ls vim view xopen cat tree yz; do
        grep -Eq "^[[:space:]]*alias[[:space:]]+${_a}[ =]" "${MODULE_DIR}/config/fish/conf.d/alias.fish" || continue
        grep -Eq "alias ${_a}=" "${MODULE_DIR}/config/zsh/conf.d/30-alias.zsh" || {
            printf 'alias %s missing in 30-alias.zsh\n' "${_a}" >&2
            return 1
        }
    done
}

@test "zsh does not port the fish-only focus-reporting workaround (fish-shell#12232)" {
    [[ ! -e "${MODULE_DIR}/config/zsh/conf.d/disable_focus_during_commands.zsh" ]]
}

# ── Config content guards ────────────────────────────────────────────────────

@test ".zshrc sets EXTENDED_GLOB (scoped), interactive_comments and a cached compinit" {
    local _f="${MODULE_DIR}/config/zsh/.zshrc"
    grep -Fq 'EXTENDED_GLOB' "${_f}"
    grep -Fq 'INTERACTIVE_COMMENTS' "${_f}"
    grep -Fq 'compinit -C' "${_f}"
    grep -Fq '(#qN.mh+24)' "${_f}"
}

@test ".zshrc scopes EXTENDED_GLOB to a function (global would break HEAD^)" {
    local _f="${MODULE_DIR}/config/zsh/.zshrc"
    grep -Fq 'setopt LOCAL_OPTIONS EXTENDED_GLOB' "${_f}"
    run grep -E '^setopt .*EXTENDED_GLOB' "${_f}"
    assert_failure
}

@test ".zshrc loads conf.d in a top-level loop, not an anonymous function" {
    # Regression: `typeset -U path` inside `() { source ... }` is function-local,
    # which reset PATH and silently skipped starship/zoxide/fzf.
    local _f="${MODULE_DIR}/config/zsh/.zshrc"
    grep -Fq "for _zsh_f in \"\$ZSH_CONFIG_DIR\"/conf.d/*.zsh(N); do" "${_f}"
}

@test "syntax-highlighting is sourced last (90-plugins.zsh)" {
    local _f="${MODULE_DIR}/config/zsh/conf.d/90-plugins.zsh"
    local _as _hl
    _as="$(grep -n 'zsh-autosuggestions.zsh' "${_f}" | tail -n1 | cut -d: -f1)"
    _hl="$(grep -n 'zsh-syntax-highlighting.zsh' "${_f}" | tail -n1 | cut -d: -f1)"
    [[ "${_as}" -lt "${_hl}" ]]
}

@test "60-integrations skips fzf/starship without a tty (no 'can't change option: zle')" {
    grep -Fq '[[ -o zle && -t 0 ]]' "${MODULE_DIR}/config/zsh/conf.d/60-integrations.zsh"
}

@test "keychain snippet forces SHELL=/bin/zsh for the eval syntax" {
    grep -Fq 'SHELL=/bin/zsh keychain' "${MODULE_DIR}/config/zsh/conf.d/20-keychain.zsh"
}

@test "rm function never falls back to the real rm (fish parity: no trash-put = error, files kept)" {
    local _f="${MODULE_DIR}/config/zsh/functions/rm"
    grep -Fq 'trash-put' "${_f}"
    # no executable `command rm` call (the hint inside the message is fine)
    run grep -E '^[[:space:]]*(command )?rm\b' "${_f}"
    assert_failure
}

@test "yazi removes its temp file through the rm function, like fish" {
    local _f="${MODULE_DIR}/config/zsh/functions/yazi"
    run grep -E 'command rm' "${_f}"
    assert_failure
    grep -Eq '^rm -f -- ' "${_f}"
}

@test "ctop function keeps the termbox-safe TERM + sudo -E + absolute path" {
    local _f="${MODULE_DIR}/config/zsh/functions/ctop"
    grep -Fq 'TERM=screen-256color' "${_f}"
    grep -Fq 'sudo -E' "${_f}"
    grep -Fq '/usr/local/bin/ctop' "${_f}"
}

@test "claude-rm resolves titles through the shared _claude_sessions.py (#33, #419)" {
    local _f="${MODULE_DIR}/config/zsh/functions/claude-rm"
    grep -Fq '_claude_sessions.py' "${_f}"
    grep -Fq "s['title'] == target" "${_f}"
    run grep -F 'head -1 ' "${_f}"
    assert_failure
}

@test "starship.toml mirrors the tide layout (newline before, ❯, status/duration on the right)" {
    local _f="${MODULE_DIR}/config/zsh/starship.toml"
    grep -Fq 'add_newline = true' "${_f}"
    grep -Fq '❯' "${_f}"
    grep -Fq "\$cmd_duration" "${_f}"
    grep -Fq 'right_format' "${_f}"
}

# ── Metadata sanity ──────────────────────────────────────────────────────────

@test "zsh module declares NAME=zsh" {
    _load_module
    [[ "${NAME}" == "zsh" ]]
}

@test "zsh module CATEGORY=optional (fish stays the recommended shell)" {
    _load_module
    [[ "${CATEGORY}" == "optional" ]]
}

@test "zsh module TAGS contains shell" {
    _load_module
    [[ " ${TAGS[*]} " == *" shell "* ]]
}

@test "zsh DEPENDS_ON is shell + git + starship" {
    _load_module
    [[ "${#DEPENDS_ON[@]}" -eq 3 ]]
    [[ " ${DEPENDS_ON[*]} " == *" shell "* ]]
    [[ " ${DEPENDS_ON[*]} " == *" git "* ]]
    [[ " ${DEPENDS_ON[*]} " == *" starship "* ]]
}

@test "zsh coexists with fish (CONFLICTS_WITH is empty)" {
    _load_module
    [[ "${#CONFLICTS_WITH[@]}" -eq 0 ]]
}

@test "zsh DESCRIPTION is associative with en + zh-TW entries" {
    _load_module
    local _decl; _decl="$(declare -p DESCRIPTION 2>/dev/null)"
    [[ "${_decl}" == 'declare -'*A* ]]
    [[ -n "${DESCRIPTION[en]}" ]]
    [[ -n "${DESCRIPTION[zh-TW]}" ]]
}

@test "zsh module_get_description returns language-specific text + en fallback" {
    _load_module
    [[ "$(module_get_description en)" == *"zsh"* ]]
    [[ -n "$(module_get_description zh-TW)" ]]
    [[ "$(module_get_description xx)" == "$(module_get_description en)" ]]
}

@test "zsh SUPPORTED_UBUNTU includes 22.04 24.04 26.04" {
    _load_module
    [[ " ${SUPPORTED_UBUNTU[*]} " == *" 22.04 "* ]]
    [[ " ${SUPPORTED_UBUNTU[*]} " == *" 24.04 "* ]]
    [[ " ${SUPPORTED_UBUNTU[*]} " == *" 26.04 "* ]]
}

@test "zsh SUPPORTED_PLATFORMS targets interactive hosts (no container)" {
    _load_module
    [[ " ${SUPPORTED_PLATFORMS[*]} " == *" desktop "* ]]
    [[ " ${SUPPORTED_PLATFORMS[*]} " == *" wsl "* ]]
    [[ " ${SUPPORTED_PLATFORMS[*]} " != *" container "* ]]
}

@test "zsh module RISK_LEVEL=low (default shell is not changed)" {
    _load_module
    [[ "${RISK_LEVEL}" == "low" ]]
}

@test "zsh module VERSION_PROVIDED=apt-managed" {
    _load_module
    [[ "${VERSION_PROVIDED}" == "apt-managed" ]]
}

@test "zsh HOMEPAGE points at zsh.org" {
    _load_module
    [[ "${HOMEPAGE}" == *"zsh.org"* ]]
}

@test "zsh archetype data installs zsh + the two apt plugins, no PPA" {
    _load_module
    [[ " ${APT_PKGS[*]} " == *" zsh "* ]]
    [[ " ${APT_PKGS[*]} " == *" zsh-autosuggestions "* ]]
    [[ " ${APT_PKGS[*]} " == *" zsh-syntax-highlighting "* ]]
    [[ -z "${APT_PPA}" ]]
}

@test "zsh has no WARN_MESSAGE (nothing risky happens by default)" {
    _load_module
    [[ -z "$(module_get_warn_message en)" ]]
}

@test "zsh POST_INSTALL_MESSAGE says the default shell was not changed (en + zh-TW)" {
    _load_module
    [[ "$(module_get_post_install_message en)" == *"NOT changed"* ]]
    [[ "$(module_get_post_install_message en)" == *"chsh"* ]]
    [[ -n "$(module_get_post_install_message zh-TW)" ]]
}

@test "zsh CONFIG_PATHS covers config, data and cache dirs (purged on purge only)" {
    _scratch_home
    _load_module
    [[ " ${CONFIG_PATHS[*]} " == *"/.config/zsh "* ]]
    [[ " ${CONFIG_PATHS[*]} " == *"/.local/share/zsh "* ]]
    [[ " ${CONFIG_PATHS[*]} " == *"/.cache/zsh "* ]]
}

# ── is_installed: requires every APT_PKGS entry ──────────────────────────────

@test "is_installed returns nonzero when dpkg reports nothing installed" {
    _load_module
    MOCK_DPKG_RC=1
    _mock_dpkg
    run is_installed
    assert_failure
}

@test "is_installed returns zero when dpkg reports every package as ii" {
    _load_module
    _mock_dpkg
    run is_installed
    assert_success
}

@test "is_installed fails when a plugin package is missing (all packages required)" {
    _load_module
    MOCK_DPKG_MISSING_PKG="zsh-syntax-highlighting"
    _mock_dpkg
    run is_installed
    assert_failure
}

# ── Lifecycle dry-run (AC-12 pattern) ────────────────────────────────────────

@test "install in dry-run mode is a no-op naming the zsh-specific steps" {
    _load_module
    INIT_UBUNTU_DRY_RUN=true run install
    assert_success
    assert_output --partial "DRY-RUN"
    assert_output --partial "zsh-completions"
    assert_output --partial "INIT_UBUNTU_ZSH_CHSH"
}

@test "upgrade in dry-run mode is a no-op naming the completions update" {
    _load_module
    INIT_UBUNTU_DRY_RUN=true run upgrade
    assert_success
    assert_output --partial "DRY-RUN"
    assert_output --partial "zsh-completions"
}

@test "remove in dry-run mode is a no-op" {
    _load_module
    INIT_UBUNTU_DRY_RUN=true run remove
    assert_success
    assert_output --partial "DRY-RUN"
}

@test "purge in dry-run mode is a no-op naming the marker removal" {
    _load_module
    INIT_UBUNTU_DRY_RUN=true run purge
    assert_success
    assert_output --partial "DRY-RUN"
    assert_output --partial "marker"
}

@test "verify in dry-run mode is a no-op" {
    _load_module
    INIT_UBUNTU_DRY_RUN=true run verify
    assert_success
    assert_output --partial "DRY-RUN"
}

# ── No side effects under dry-run ────────────────────────────────────────────

@test "dry-run install writes nothing under the state dir" {
    _load_module
    INIT_UBUNTU_DRY_RUN=true run install
    assert_success
    [[ ! -e "${INIT_UBUNTU_STATE_DIR}/versions/zsh" ]]
    [[ ! -e "${INIT_UBUNTU_STATE_DIR}/state.json" ]]
}

@test "dry-run install does not touch HOME (no config, no ~/.zshrc, no clone)" {
    _scratch_home
    _load_module
    INIT_UBUNTU_DRY_RUN=true run install
    assert_success
    [[ ! -e "${HOME}/.config/zsh" ]]
    [[ ! -e "${HOME}/.zshrc" ]]
    [[ ! -e "${HOME}/.local/share/zsh" ]]
}

@test "dry-run purge leaves an existing zsh config dir and ~/.zshrc in place" {
    _scratch_home
    _load_module
    mkdir -p "${HOME}/.config/zsh"
    printf '%s\n' "${ZSH_RC_LINE}" > "${HOME}/.zshrc"
    INIT_UBUNTU_DRY_RUN=true run purge
    assert_success
    [[ -d "${HOME}/.config/zsh" ]]
    grep -Fq 'init_ubuntu:zsh' "${HOME}/.zshrc"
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

# ── install: config merge + completions + rc wiring ──────────────────────────

@test "install drops the repo zsh config into ~/.config/zsh" {
    _scratch_home
    _load_module
    _mock_install_edges
    run install
    assert_success
    [[ -f "${HOME}/.config/zsh/.zshrc" ]]
    [[ -f "${HOME}/.config/zsh/conf.d/60-integrations.zsh" ]]
    [[ -f "${HOME}/.config/zsh/functions/pj" ]]
    [[ -f "${HOME}/.config/zsh/completions/_setup_ubuntu" ]]
    [[ -f "${HOME}/.config/zsh/starship.toml" ]]
}

@test "install merges into a pre-existing ~/.config/zsh without nesting (PR #446 class)" {
    _scratch_home
    _load_module
    _mock_install_edges
    mkdir -p "${HOME}/.config/zsh/conf.d"
    printf '%s\n' '# other tool' > "${HOME}/.config/zsh/conf.d/99-other.zsh"
    run install
    assert_success
    [[ -f "${HOME}/.config/zsh/.zshrc" ]]
    [[ ! -e "${HOME}/.config/zsh/zsh" ]]
    [[ -f "${HOME}/.config/zsh/conf.d/99-other.zsh" ]]
}

@test "install copies the shared Claude session helper from the fish payload" {
    _scratch_home
    _load_module
    _mock_install_edges
    run install
    assert_success
    [[ -f "${HOME}/.config/zsh/_claude_sessions.py" ]]
    cmp -s "${HOME}/.config/zsh/_claude_sessions.py" \
        "${MODULE_DIR}/config/fish/_claude_sessions.py"
}

@test "install clones zsh-completions shallowly under ~/.local/share/zsh" {
    _scratch_home
    _load_module
    _mock_install_edges
    run install
    assert_success
    assert_output --partial "git-called: clone --depth 1"
    assert_output --partial "zsh-users/zsh-completions"
    [[ -d "${HOME}/.local/share/zsh/zsh-completions" ]]
}

@test "install wires ~/.zshrc with one marker line (created when absent)" {
    _scratch_home
    _load_module
    _mock_install_edges
    run install
    assert_success
    [[ -f "${HOME}/.zshrc" ]]
    [[ "$(grep -cF 'init_ubuntu:zsh' "${HOME}/.zshrc")" -eq 1 ]]
    grep -Fq '.config/zsh/.zshrc' "${HOME}/.zshrc"
}

@test "install keeps existing ~/.zshrc content, backs it up, and adds the marker once" {
    _scratch_home
    _load_module
    _mock_install_edges
    printf '%s\n' 'export KEEP=me' > "${HOME}/.zshrc"
    run install
    assert_success
    assert_output --partial "backup-called: ${HOME}/.zshrc"
    grep -Fq 'export KEEP=me' "${HOME}/.zshrc"
    [[ "$(grep -cF 'init_ubuntu:zsh' "${HOME}/.zshrc")" -eq 1 ]]
}

@test "install chains config drop -> completions -> rc wiring -> chsh notice" {
    _scratch_home
    _load_module
    _mock_install_edges
    run install
    assert_success
    assert_output --partial "dropped zsh config"
    assert_output --partial "git-called: clone"
    assert_output --partial "wired"
    assert_output --partial "default shell unchanged"
}

@test "_install_zsh_config backs up an existing zsh config first" {
    _scratch_home
    _load_module
    _mock_backup_file
    mkdir -p "${HOME}/.config/zsh"
    run _install_zsh_config
    assert_success
    assert_output --partial "backup-called"
}

@test "_install_zsh_config degrades to warn + rc 0 when the payload is missing" {
    _scratch_home
    _load_module
    MODULE_DIR="${INIT_UBUNTU_TEST_SCRATCH}/no-such-module-dir" \
        run _install_zsh_config
    assert_success
    assert_output --partial "config dir missing"
}

@test "failed apt install aborts before any config drop (ADR-0015 pattern)" {
    _scratch_home
    _load_module
    MOCK_APT_INSTALL_RC=1
    _mock_install_edges
    run install
    assert_failure
    [[ ! -e "${HOME}/.config/zsh" ]]
    [[ ! -e "${HOME}/.zshrc" ]]
}

@test "install never touches state.json (ADR-0001 / AC-23 pattern)" {
    _scratch_home
    _load_module
    _mock_install_edges
    printf '{"schema_version":"0.1.0","installed":{}}\n' \
        > "${INIT_UBUNTU_STATE_DIR}/state.json"
    local _before; _before="$(cat "${INIT_UBUNTU_STATE_DIR}/state.json")"
    run install
    assert_success
    [[ "$(cat "${INIT_UBUNTU_STATE_DIR}/state.json")" == "${_before}" ]]
}

# ── zsh-completions clone ────────────────────────────────────────────────────

@test "_install_zsh_completions degrades to warn + rc 0 when git is missing" {
    _scratch_home
    _load_module
    PATH="${INIT_UBUNTU_TEST_SCRATCH}/empty-path" run _install_zsh_completions
    assert_success
    assert_output --partial "git not on PATH"
}

@test "_install_zsh_completions degrades to warn + rc 0 when the clone fails" {
    _scratch_home
    _load_module
    MOCK_GIT_RC=1
    _mock_git
    run _install_zsh_completions
    assert_success
    assert_output --partial "clone failed"
}

@test "_install_zsh_completions pulls (not re-clones) an existing clone" {
    _scratch_home
    _load_module
    _mock_git
    mkdir -p "${HOME}/.local/share/zsh/zsh-completions/.git"
    run _install_zsh_completions
    assert_success
    assert_output --partial "pull --ff-only"
    refute_output --partial "clone"
}

@test "upgrade updates the completions clone after the apt upgrade" {
    _scratch_home
    _load_module
    _mock_apt_defaults
    _mock_git
    mkdir -p "${HOME}/.local/share/zsh/zsh-completions/.git"
    run upgrade
    assert_success
    assert_output --partial "pull --ff-only"
}

@test "upgrade does not rewire ~/.zshrc or redrop the config" {
    _scratch_home
    _load_module
    _mock_apt_defaults
    _mock_git
    run upgrade
    assert_success
    [[ ! -e "${HOME}/.zshrc" ]]
    [[ ! -e "${HOME}/.config/zsh" ]]
}

# ── chsh is opt-in ───────────────────────────────────────────────────────────

@test "install does NOT run chsh by default (fish and zsh coexist)" {
    _scratch_home
    _load_module
    _mock_install_edges
    _mock_have_sudo
    _mock_sudo
    run install
    assert_success
    refute_output --partial "sudo: chsh"
}

@test "INIT_UBUNTU_ZSH_CHSH=1 runs sudo chsh -s with the zsh path" {
    _load_module
    _mock_have_sudo
    _mock_sudo
    local _bin; _bin="$(_stub_zsh)"
    INIT_UBUNTU_ZSH_CHSH=1 PATH="${_bin}:${PATH}" run _maybe_switch_default_shell_to_zsh
    assert_success
    assert_output --partial "chsh -s ${_bin}/zsh"
}

@test "chsh opt-in without sudo instructs a manual chsh" {
    _load_module
    MOCK_SUDO_ACCESS_RC=1
    _mock_have_sudo
    local _bin; _bin="$(_stub_zsh)"
    INIT_UBUNTU_ZSH_CHSH=1 PATH="${_bin}:${PATH}" run _maybe_switch_default_shell_to_zsh
    assert_success
    assert_output --partial "manually"
}

@test "chsh opt-in degrades to warn + rc 0 when chsh fails" {
    _load_module
    _mock_have_sudo
    MOCK_SUDO_RC=1
    _mock_sudo
    local _bin; _bin="$(_stub_zsh)"
    INIT_UBUNTU_ZSH_CHSH=1 PATH="${_bin}:${PATH}" run _maybe_switch_default_shell_to_zsh
    assert_success
    assert_output --partial "chsh failed"
}

@test "chsh opt-in warns + rc 0 when zsh is missing" {
    _load_module
    INIT_UBUNTU_ZSH_CHSH=1 PATH="${INIT_UBUNTU_TEST_SCRATCH}/empty-path" \
        run _maybe_switch_default_shell_to_zsh
    assert_success
    assert_output --partial "cannot chsh"
}

# ── remove / purge (spec §4.7.4 split) ───────────────────────────────────────

@test "remove keeps the user zsh config and ~/.zshrc in place (spec §4.7.4)" {
    _scratch_home
    _load_module
    mkdir -p "${HOME}/.config/zsh"
    printf '%s\n' "${ZSH_RC_LINE}" > "${HOME}/.zshrc"
    MOCK_IS_INSTALLED_RC=0
    _mock_is_installed
    _mock_sudo
    run remove
    assert_success
    [[ -d "${HOME}/.config/zsh" ]]
    grep -Fq 'init_ubuntu:zsh' "${HOME}/.zshrc"
}

@test "purge deletes the config, data and cache dirs" {
    _scratch_home
    _load_module
    mkdir -p "${HOME}/.config/zsh" "${HOME}/.local/share/zsh" "${HOME}/.cache/zsh"
    _mock_have_sudo
    _mock_sudo
    run purge
    assert_success
    [[ ! -e "${HOME}/.config/zsh" ]]
    [[ ! -e "${HOME}/.local/share/zsh" ]]
    [[ ! -e "${HOME}/.cache/zsh" ]]
}

@test "purge removes only the marker line from ~/.zshrc" {
    _scratch_home
    _load_module
    printf '%s\n%s\n' 'export KEEP=me' "${ZSH_RC_LINE}" > "${HOME}/.zshrc"
    _mock_have_sudo
    _mock_sudo
    run purge
    assert_success
    grep -Fq 'export KEEP=me' "${HOME}/.zshrc"
    run grep -F 'init_ubuntu:zsh' "${HOME}/.zshrc"
    assert_failure
}

@test "purge is safe when ~/.zshrc does not exist" {
    _scratch_home
    _load_module
    _mock_have_sudo
    _mock_sudo
    run purge
    assert_success
    [[ ! -e "${HOME}/.zshrc" ]]
}

# ── Idempotency (AC-5 pattern) ───────────────────────────────────────────────

@test "install with package already present still (re-)drops the config" {
    _scratch_home
    _load_module
    MOCK_IS_INSTALLED_RC=0
    _mock_is_installed
    _mock_git
    _mock_backup_file
    run install
    assert_success
    assert_output --partial "already installed"
    [[ -d "${HOME}/.config/zsh" ]]
}

@test "install twice exits 0 both times and keeps a single rc marker" {
    _scratch_home
    _load_module
    _mock_install_edges
    run install
    assert_success
    run install
    assert_success
    [[ "$(grep -cF 'init_ubuntu:zsh' "${HOME}/.zshrc")" -eq 1 ]]
}

@test "remove is idempotent — second run still exits 0" {
    _load_module
    _mock_apt_defaults
    run remove
    assert_success
    run remove
    assert_success
}

# ── verify / is_outdated ─────────────────────────────────────────────────────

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

@test "is_outdated returns zero when apt reports zsh upgradable" {
    _load_module
    MOCK_APT_UPGRADABLE='zsh/noble 5.9-7 amd64 [upgradable from: 5.9-6]'
    _mock_apt_list
    run is_outdated
    assert_success
}

@test "is_outdated returns zero when only a plugin package is upgradable" {
    _load_module
    MOCK_APT_UPGRADABLE='zsh-autosuggestions/noble 0.7.1-1 all [upgradable from: 0.7.0-1]'
    _mock_apt_list
    run is_outdated
    assert_success
}

@test "is_outdated returns nonzero when no managed package is upgradable" {
    _load_module
    MOCK_APT_UPGRADABLE='some-other-pkg/noble 1.0 amd64 [upgradable from: 0.9]'
    _mock_apt_list
    run is_outdated
    assert_failure
}

# ── is_recommended / detect ──────────────────────────────────────────────────

@test "is_recommended is always nonzero (zsh is an opt-in alternative to fish)" {
    _load_module
    MOCK_IS_INSTALLED_RC=1
    _mock_is_installed
    run is_recommended
    assert_failure
}

@test "detect succeeds when apt-get is available" {
    _load_module
    local _bin="${INIT_UBUNTU_TEST_SCRATCH}/bin"
    mkdir -p "${_bin}"
    printf '#!/bin/sh\nexit 0\n' > "${_bin}/apt-get"
    chmod +x "${_bin}/apt-get"
    PATH="${_bin}:${PATH}" run detect
    assert_success
}

@test "detect fails when apt-get is not on PATH" {
    _load_module
    PATH="${INIT_UBUNTU_TEST_SCRATCH}/empty-path" run detect
    assert_failure
}

# ── Dual-mode standalone CLI ─────────────────────────────────────────────────

@test "standalone: with no args prints usage + exits 2" {
    run _standalone_module
    assert_failure 2
    assert_output --partial "Usage:"
}

@test "standalone: --help shows phases" {
    run _standalone_module --help
    assert_success
    assert_output --partial "install"
    assert_output --partial "remove"
    assert_output --partial "purge"
}

@test "standalone: --version prints NAME + VERSION_PROVIDED" {
    run _standalone_module --version
    assert_success
    assert_output --partial "zsh"
    assert_output --partial "apt-managed"
}

@test "standalone: unknown phase returns exit 2" {
    run _standalone_module nope
    assert_failure 2
}

@test "standalone: info prints metadata" {
    run _standalone_module info
    assert_success
    assert_output --partial "name:        zsh"
    assert_output --partial "category:    optional"
    assert_output --partial "starship"
}

@test "standalone: info --lang=zh-TW prints localized description" {
    run _standalone_module info --lang=zh-TW
    assert_success
    assert_output --partial "個人設定"
}

@test "standalone: status reports installed + outdated fields" {
    run _standalone_module status
    assert_success
    assert_output --partial "installed:"
    assert_output --partial "outdated:"
}

@test "standalone: install --dry-run exits 0 with DRY-RUN output" {
    run _standalone_module install --dry-run
    assert_success
    assert_output --partial "DRY-RUN"
}

@test "standalone: upgrade --dry-run exits 0" {
    run _standalone_module upgrade --dry-run
    assert_success
    assert_output --partial "DRY-RUN"
}

@test "standalone: remove --dry-run exits 0" {
    run _standalone_module remove --dry-run
    assert_success
    assert_output --partial "DRY-RUN"
}

@test "standalone: purge --dry-run exits 0" {
    run _standalone_module purge --dry-run
    assert_success
    assert_output --partial "DRY-RUN"
}

@test "standalone: verify --dry-run exits 0" {
    run _standalone_module verify --dry-run
    assert_success
    assert_output --partial "DRY-RUN"
}

@test "standalone: detect is implemented (exit != 2)" {
    run _standalone_module detect
    [[ "${status}" -ne 2 ]]
    refute_output --partial "not implemented"
}

@test "standalone: is-installed is implemented (exit != 2)" {
    run _standalone_module is-installed
    [[ "${status}" -ne 2 ]]
    refute_output --partial "not implemented"
}

@test "standalone: is-recommended is implemented (exit != 2)" {
    run _standalone_module is-recommended
    [[ "${status}" -ne 2 ]]
    refute_output --partial "not implemented"
}

@test "standalone: is-outdated is implemented (exit != 2)" {
    # Fake `apt` on PATH: the test container has no apt, and a bare
    # command-not-found (127) would trip bats' BW01 warning.
    local _bin="${INIT_UBUNTU_TEST_SCRATCH}/bin"
    mkdir -p "${_bin}"
    printf '#!/bin/sh\nexit 0\n' > "${_bin}/apt"
    chmod +x "${_bin}/apt"
    PATH="${_bin}:${PATH}" run _standalone_module is-outdated
    [[ "${status}" -ne 2 ]]
    refute_output --partial "not implemented"
}

@test "standalone: doctor is implemented (default = is_installed; exit != 2)" {
    run _standalone_module doctor
    [[ "${status}" -ne 2 ]]
    refute_output --partial "not implemented"
}

@test "source mode does not dispatch the standalone CLI" {
    run _load_module
    assert_success
    refute_output --partial "Usage:"
}

# ── Real zsh: the shipped config actually works ──────────────────────────────
# Skipped when zsh is not installed (the test-tools image bakes it in; see
# dockerfile/Dockerfile.test-tools). Each case runs in a scratch HOME with the
# repo payload copied to ~/.config/zsh and a one-line ~/.zshrc, exactly what
# `install` produces.

_real_zsh_home() {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    _ZHOME="${INIT_UBUNTU_TEST_SCRATCH}/zhome"
    mkdir -p "${_ZHOME}/.config/zsh"
    cp -a "${MODULE_DIR}/config/zsh/." "${_ZHOME}/.config/zsh/"
    cp -a "${MODULE_DIR}/config/fish/_claude_sessions.py" "${_ZHOME}/.config/zsh/"
    cat > "${_ZHOME}/.zshrc" <<'RC'
[[ -r "${HOME}/.config/zsh/.zshrc" ]] && source "${HOME}/.config/zsh/.zshrc"
RC
}

# Run an interactive zsh -c in the scratch HOME with a minimal environment.
# The zsh code comes from stdin (a quoted heredoc), so its $ and ${...} are
# never subject to bash quoting rules.
_zsh_i() {
    local _code
    _code="$(cat)"
    env -i HOME="${_ZHOME}" PATH="${PATH}" TERM=xterm-256color \
        zsh -i -c "${_code}" 2>&1
}

@test "real zsh: every shipped zsh file passes zsh -n" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    local _f _bad=0
    while IFS= read -r -d '' _f; do
        zsh -n "${_f}" || { printf 'zsh -n failed: %s\n' "${_f}" >&2; _bad=1; }
    done < <(find "${MODULE_DIR}/config/zsh" -type f ! -name '*.toml' -print0)
    [[ "${_bad}" -eq 0 ]]
}

@test "real zsh: .zshrc starts clean (no stderr noise without a tty)" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
true
ZSH
    assert_success
    assert_output ""
}

@test "real zsh: interactive_comments on, extendedglob off (HEAD^ is not globbed)" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
print $options[interactivecomments] $options[extendedglob] HEAD^ HEAD~1
ZSH
    assert_success
    assert_output "on off HEAD^ HEAD~1"
}

@test "real zsh: compinit writes a versioned compdump under ~/.cache/zsh" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
true
ZSH
    assert_success
    compgen -G "${_ZHOME}/.cache/zsh/zcompdump-*" >/dev/null
}

@test "real zsh: a fresh compdump is trusted (compinit -C), a stale one is rebuilt" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
true
ZSH
    assert_success
    # A completion added after the dump was written ...
    printf '%s\n' '#compdef zzzdemo' 'return 0' > "${_ZHOME}/.config/zsh/completions/_zzzdemo"
    # ... is NOT seen while the dump is fresh (-C skips the fpath scan),
    run _zsh_i <<'ZSH'
print ${+_comps[zzzdemo]}
ZSH
    assert_output "0"
    # ... but is picked up once the dump is older than 24h (full compinit).
    touch -d '3 days ago' "${_ZHOME}"/.cache/zsh/zcompdump-*
    run _zsh_i <<'ZSH'
print ${+_comps[zzzdemo]}
ZSH
    assert_output "1"
}

@test "install drops a fresh compdump so new completions register immediately" {
    _scratch_home
    _load_module
    _mock_install_edges
    mkdir -p "${HOME}/.cache/zsh"
    : > "${HOME}/.cache/zsh/zcompdump-0.0-stale"
    run install
    assert_success
    [[ ! -e "${HOME}/.cache/zsh/zcompdump-0.0-stale" ]]
}

@test "_warm_compdump pre-builds the compdump so the first shell is not cold" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    _real_zsh_home
    _load_module
    export HOME="${_ZHOME}"
    : > "${HOME}/.cache-marker"
    run _warm_compdump
    assert_success
    compgen -G "${_ZHOME}/.cache/zsh/zcompdump-*" >/dev/null
}

@test "_warm_compdump is never fatal when zsh fails" {
    _scratch_home
    _load_module
    zsh() { return 1; }
    run _warm_compdump
    assert_success
}

@test "real zsh: PATH gets ~/.local/bin and ~/bin first (conf.d is not function-scoped)" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
print $path[1] $path[2]
ZSH
    assert_success
    assert_output "${_ZHOME}/.local/bin ${_ZHOME}/bin"
}

@test "real zsh: all 15 functions are autoloadable and the 5 completions registered" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
print ${(j: :)${(ok)functions[(I)(claude-ls|claude-rm|ctop|docker-*|etc|ezc|ezk|pj|rm|stc|system-update-upgrade|szc|tmuxp-ssh|upto|yazi)]}}; print ${+_comps[setup_ubuntu]}${+_comps[tmuxp-ssh]}${+_comps[claude-rm]}${+_comps[upto]}${+_comps[pj]}
ZSH
    assert_success
    assert_line --index 0 "claude-ls claude-rm ctop docker-build-run docker-exec docker-run etc ezc ezk pj rm stc system-update-upgrade szc tmuxp-ssh upto yazi"
    assert_line --index 1 "11111"
}

@test "real zsh: aliases from 30-alias.zsh exist (ll la l)" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
print $aliases[ll] / $aliases[la] / $aliases[l]
ZSH
    assert_success
    assert_output "ls -l / ls -la / ls -l"
}

@test "real zsh: upto jumps to a named parent and fails outside the path" {
    _real_zsh_home
    mkdir -p "${_ZHOME}/proj/a/b"
    run _zsh_i <<ZSH
cd ${_ZHOME}/proj/a/b && upto proj && print \$PWD; upto nope; print rc=\$?
ZSH
    assert_success
    assert_line --index 0 "${_ZHOME}/proj"
    assert_output --partial "rc=1"
}

@test "real zsh: pj jumps to a project under PROJECT_PATHS" {
    _real_zsh_home
    mkdir -p "${_ZHOME}/src/demo"
    run _zsh_i <<'ZSH'
pj demo && print $PWD
ZSH
    assert_success
    assert_output "${_ZHOME}/src/demo"
}

@test "real zsh: rm without trash-put errors out and keeps the file (fish parity)" {
    _real_zsh_home
    : > "${_ZHOME}/victim"
    run _zsh_i <<ZSH
rm ${_ZHOME}/victim; print rc=\$?
ZSH
    assert_output --partial "trash-put not found"
    assert_output --partial "rc=127"
    [[ -e "${_ZHOME}/victim" ]]
}

@test "real zsh: rm with trash-put delegates to it with the same arguments" {
    _real_zsh_home
    mkdir -p "${_ZHOME}/bin"
    printf '#!/bin/sh\nprintf "TRASH:%%s\\n" "$*"\n' > "${_ZHOME}/bin/trash-put"
    chmod +x "${_ZHOME}/bin/trash-put"
    run _zsh_i <<'ZSH'
rm -rf a b
ZSH
    assert_success
    assert_output --partial "TRASH:-rf a b"
}

@test "real zsh: yazi cleans its temp file via the rm function (trash-put)" {
    _real_zsh_home
    mkdir -p "${_ZHOME}/bin"
    printf '#!/bin/sh\nprintf "TRASH:%%s\\n" "$*"\n' > "${_ZHOME}/bin/trash-put"
    printf '#!/bin/sh\nexit 0\n' > "${_ZHOME}/bin/yazi"
    chmod +x "${_ZHOME}/bin/trash-put" "${_ZHOME}/bin/yazi"
    run _zsh_i <<'ZSH'
yazi
ZSH
    assert_success
    assert_output --regexp 'TRASH:-f -- .*yazi-cwd\.'
}

@test "real zsh: HISTFILE gets successful commands but never failed ones (sponge parity)" {
    _real_zsh_home
    # Feed commands on stdin: an interactive zsh runs zshaddhistory + precmd
    # for each line even without a tty, and writes HISTFILE on exit.
    printf '%s\n' 'echo ok_cmd' 'false' 'echo last_cmd' 'exit' \
        | env -i HOME="${_ZHOME}" PATH="${PATH}" TERM=xterm-256color zsh -i >/dev/null 2>&1
    [[ -f "${_ZHOME}/.zsh_history" ]]
    grep -Fq 'ok_cmd' "${_ZHOME}/.zsh_history"
    grep -Fq 'last_cmd' "${_ZHOME}/.zsh_history"
    run grep -E '(^|;)false$' "${_ZHOME}/.zsh_history"
    assert_failure
}

@test "real zsh: a failed command stays in this session's in-memory history" {
    _real_zsh_home
    local _in="${INIT_UBUNTU_TEST_SCRATCH}/session.zsh"
    cat > "${_in}" <<'ZSH'
false
print -r -- IN_MEMORY:${$(fc -ln -2)//[[:space:]]/}
exit
ZSH
    run env -i HOME="${_ZHOME}" PATH="${PATH}" TERM=xterm-256color zsh -i < "${_in}"
    assert_output --partial "IN_MEMORY:false"
}

# Driven through a real pty: SHARE_HISTORY imports other sessions' lines and
# Up / prefix search run inside zle, neither happens without a terminal.
# Python's pty module is the only dependency (skipped when python3 is absent).
_zsh_pty() {
    ZHOME="${_ZHOME}" python3 -I -c "${_ZSH_PTY_LIB}"$'\n'"$(cat)"
}

_ZSH_PTY_LIB='
import os, pty, re, select, time
def S():
    pid, fd = pty.fork()
    if pid == 0:
        # Never inherit the caller cwd (the repo root): a .git there
        # changes what the git widgets see. Start in the scratch HOME instead,
        # and stop git from looking above it.
        os.chdir(os.environ["ZHOME"])
        os.execvpe("zsh", ["zsh", "-i"], {"HOME": os.environ["ZHOME"], "PATH": os.environ["PATH"], "TERM": "xterm",
                                          "GIT_CEILING_DIRECTORIES": os.path.dirname(os.environ["ZHOME"])})
    def rd(t):
        out = b""; end = time.time() + t
        while time.time() < end:
            if select.select([fd], [], [], 0.1)[0]:
                try: out += os.read(fd, 65536)
                except OSError: break
        return re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b[=>]", "", out.decode(errors="replace"))
    class X:
        def send(self, s, t=0.7): os.write(fd, s.encode()); return rd(t)
        def line(self, s, t=0.7): return self.send(s + "\r", t)
        def close(self):
            os.write(fd, b"exit 0\r"); rd(0.3)
    x = X(); rd(2.0); return x
UP = "\x1bOA"
'

# The commands print a computed value ($((20+1))_aa -> 21_aa) so a recalled
# line is recognised by its OUTPUT, not by the screen redraw diff.
@test "real zsh (pty): Up recalls the previous command after two commands (fc -RI regression)" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home
    run _zsh_pty <<'PY'
a = S(); a.line("echo $((20+1))_aa"); a.line("echo $((30+1))_bb")
out = a.send(UP + "\r", 1.0)
assert "31_bb" in out, repr(out)
out = a.send(UP + UP + "\r", 1.0)
assert "21_aa" in out, repr(out)
a.close()
PY
    assert_success
}

@test "real zsh (pty): prefix search recalls the matching command" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home
    run _zsh_pty <<'PY'
a = S(); a.line("echo $((20+1))_aa"); a.line("true"); a.line("echo $((30+1))_bb")
out = a.send("echo $((2", 0.3) + a.send(UP + "\r", 1.0)
assert "21_aa" in out, repr(out)
a.close()
PY
    assert_success
}

@test "real zsh (pty): two live sessions see each other, Up still works, failures stay private" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home
    run _zsh_pty <<'PY'
a = S(); b = S()
a.line("echo $((1+1))_fa"); time.sleep(0.5)
b.line("echo $((1+2))_fb"); b.line("false # failmark_zz"); time.sleep(0.5)
# both alive; each runs one more command, then looks back
a.line("true"); b.line("true")
out = a.send(UP + UP + "\r", 1.0)
assert "3_fb" in out, repr(out)           # B's command, imported live
out = b.send("echo $((1+1", 0.3) + b.send(UP + "\r", 1.0)
assert "2_fa" in out, repr(out)           # A's command, via prefix search
hist = open(os.environ["ZHOME"] + "/.zsh_history").read()
assert "_fa" in hist and "_fb" in hist, hist
assert "failmark_zz" not in hist, hist
a.close(); b.close()
PY
    assert_success
}

# ── fzf widgets (fzf.fish parity) ───────────────────────────────────────────
# A stub fzf stands in for the real one: it records its arguments and stdin and
# prints the stdin line chosen by $HOME/pick (a line number, or a fixed string
# to grep for), ANSI-stripped like `fzf --ansi`. The widgets are driven through
# a real pty because bindings are only installed on a tty.

_fzf_stub() {
    mkdir -p "${_ZHOME}/bin"
    cat > "${_ZHOME}/bin/fzf" <<'STUB'
#!/bin/sh
printf '%s\n' "$@" > "$HOME/fzf.args"
sed 's/\x1b\[[0-9;]*m//g' > "$HOME/fzf.in"
p=$(cat "$HOME/pick" 2>/dev/null || echo 1)
case "$p" in
    *[!0-9]*) grep -m1 -F -- "$p" "$HOME/fzf.in" ;;
    *)        sed -n "${p}p" "$HOME/fzf.in" ;;
esac
STUB
    chmod +x "${_ZHOME}/bin/fzf"
}

@test "fzf widgets ship as functions, are bound in 65-fzf.zsh, and 60-integrations no longer uses fzf --zsh" {
    local _w
    for _w in directory git-log git-status history processes variables; do
        [[ -f "${MODULE_DIR}/config/zsh/functions/fzf-search-${_w}" ]] || {
            printf 'missing functions/fzf-search-%s\n' "${_w}" >&2; return 1; }
    done
    [[ -f "${MODULE_DIR}/config/zsh/fzf-preview.zsh" ]]
    run grep -F 'fzf --zsh' "${MODULE_DIR}/config/zsh/conf.d/60-integrations.zsh"
    assert_failure
    grep -Fq '^[^F' "${MODULE_DIR}/config/zsh/conf.d/65-fzf.zsh"
}

@test "real zsh (pty): the six fzf widgets are registered and bound like fzf.fish" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home; _fzf_stub
    run _zsh_pty <<'PY'
a = S()
out = a.line("bindkey -M emacs | grep fzf-search; print END_zz", 1.0)
for key, w in [('"^[^F"', "fzf-search-directory"), ('"^[^L"', "fzf-search-git-log"),
               ('"^[^S"', "fzf-search-git-status"), ('"^R"', "fzf-search-history"),
               ('"^[^P"', "fzf-search-processes"), ('"^V"', "fzf-search-variables"),
               ('"^[[102;7u"', "fzf-search-directory"), ('"^[[115;7u"', "fzf-search-git-status")]:
    assert key + " " + w in out, (key, w, out)
out = a.line("print -r -- FLOW=${options[flowcontrol]}; print -r -- ZLE=${+widgets[fzf-search-history]}", 0.8)
assert "FLOW=off" in out and "ZLE=1" in out, out
a.close()
PY
    assert_success
}

@test "real zsh (pty): no fzf on PATH means no fzf bindings (no errors)" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home
    run _zsh_pty <<'PY'
a = S()
out = a.line("bindkey | grep -c fzf-search; print END_zz", 1.0)
assert "\n0\r" in out or "0\r\n" in out, out
a.close()
PY
    assert_success
}

@test "real zsh (pty): Ctrl-Alt-F inserts the chosen path (quoted) into the current token" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home; _fzf_stub
    mkdir -p "${_ZHOME}/w/sub dir"
    : > "${_ZHOME}/w/sub dir/g.txt"
    run _zsh_pty <<'PY'
a = S()
a.line("cd ~/w")
open(os.environ["ZHOME"] + "/pick", "w").write("g.txt")
out = a.send("echo ", 0.3) + a.send("\x1b\x06", 1.5) + a.send("\r", 1.0)
assert "sub dir/g.txt" in out, repr(out)
args = open(os.environ["ZHOME"] + "/fzf.args").read()
assert "--prompt=Directory> " in args and "--multi" in args and "--ansi" in args, args
# token that is a directory with a trailing slash limits the search and prefixes it
a.line("cd ~")
out = a.send("echo w/", 0.3) + a.send("\x1b\x06", 1.5) + a.send("\r", 1.0)
args = open(os.environ["ZHOME"] + "/fzf.args").read()
assert "--prompt=Directory w/> " in args, args
a.close()
PY
    assert_success
}

@test "real zsh (pty): Ctrl-Alt-L / Ctrl-Alt-S insert a full commit hash / a changed path" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    command -v git >/dev/null 2>&1 || skip "git not installed"
    _real_zsh_home; _fzf_stub
    git init -q "${_ZHOME}/repo"
    git -C "${_ZHOME}/repo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m first
    : > "${_ZHOME}/repo/new_zz.txt"
    run _zsh_pty <<'PY'
a = S()
a.line("cd ~/repo")
open(os.environ["ZHOME"] + "/pick", "w").write("1")
out = a.send("echo ", 0.3) + a.send("\x1b\x0c", 2.0) + a.send("\r", 1.0)
import re
assert re.search(r"\b[0-9a-f]{40}\b", out), repr(out)       # abbreviated hash expanded
args = open(os.environ["ZHOME"] + "/fzf.args").read()
assert "--scheme=history" in args and "--prompt=Git Log> " in args, args
assert "git show --color=always --stat --patch {1}" in args, args
open(os.environ["ZHOME"] + "/pick", "w").write("new_zz")
out = a.send("echo ", 0.3) + a.send("\x1b\x13", 2.0) + a.send("\r", 1.0)
assert "new_zz.txt" in out and "??" not in out.split("echo")[-1], repr(out)
args = open(os.environ["ZHOME"] + "/fzf.args").read()
assert "--nth=2.." in args and "--prompt=Git Status> " in args, args
a.close()
PY
    assert_success
}

_assert_git_widget_noop_outside_repo() {
    _fzf_stub
    rm -f "${_ZHOME}/fzf.args"
    run _zsh_pty <<'PY'
a = S()
out = a.send("echo keep_zz", 0.3) + a.send("\x1b\x0c", 1.0) + a.send("\r", 1.0)
assert "keep_zz" in out and "Not in a git repository" in out, repr(out)
assert not os.path.exists(os.environ["ZHOME"] + "/fzf.args")
a.close()
PY
    assert_success
}

@test "real zsh (pty): outside a git repo the git widgets leave the line alone" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home
    _assert_git_widget_noop_outside_repo
}

# Regression: the pty used to inherit bats' cwd (the repo root). With a .git in
# the caller's cwd, as in any ordinary clone, the result must not change.
@test "real zsh (pty): pty tests do not depend on the caller's cwd being a git repo" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    command -v git >/dev/null 2>&1 || skip "git not installed"
    _real_zsh_home
    git init -q "${INIT_UBUNTU_TEST_SCRATCH}/callercwd"
    cd "${INIT_UBUNTU_TEST_SCRATCH}/callercwd"
    [[ -d .git ]]
    _assert_git_widget_noop_outside_repo
}

@test "real zsh (pty): Ctrl-Alt-P inserts the pid, Ctrl-V keeps the \$ and inserts the name" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home; _fzf_stub
    run _zsh_pty <<'PY'
a = S()
open(os.environ["ZHOME"] + "/pick", "w").write("2")        # line 1 is the ps header
out = a.send("echo ", 0.3) + a.send("\x1b\x10", 1.5) + a.send("\r", 1.0)
import re
assert re.search(r"\n\d+\r\n", out), repr(out)
args = open(os.environ["ZHOME"] + "/fzf.args").read()
assert "--header-lines=1" in args and "--prompt=Processes> " in args, args
a.line("export FZF_TEST_VAR_ZZ=value_zz")
open(os.environ["ZHOME"] + "/pick", "w").write("FZF_TEST_VAR_ZZ")
out = a.send("echo $FZF_TEST_V", 0.3) + a.send("\x16", 1.5) + a.send("\r", 1.0)
assert "value_zz" in out, repr(out)                           # $ was kept: expands to the value
args = open(os.environ["ZHOME"] + "/fzf.args").read()
assert "--prompt=Variables> " in args and "--query=FZF_TEST_V" in args, args
a.close()
PY
    assert_success
}

@test "real zsh (pty): Ctrl-R replaces the whole line with the chosen history entry" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home; _fzf_stub
    run _zsh_pty <<'PY'
a = S()
a.line("echo $((40+2))_hist")
a.line("echo second")
open(os.environ["ZHOME"] + "/pick", "w").write("_hist")
out = a.send("zzz typed", 0.3) + a.send("\x12", 1.5) + a.send("\r", 1.0)
assert "42_hist" in out, repr(out)
args = open(os.environ["ZHOME"] + "/fzf.args").read()
assert "--scheme=history" in args and "--prompt=History> " in args and "--query=zzz typed" in args, args
rows = open(os.environ["ZHOME"] + "/fzf.in").read().splitlines()
assert any("│ echo second" in r for r in rows), rows     # "NUM<TAB>time │ cmd"
a.close()
PY
    assert_success
}

@test "real zsh (pty): bracketed paste still pastes literally with Ctrl-V bound" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    _real_zsh_home; _fzf_stub
    rm -f "${_ZHOME}/fzf.args"
    run _zsh_pty <<'PY'
a = S()
out = a.send("\x1b[200~echo pasted_zz  # a$b\x1b[201~", 0.8) + a.send("\r", 1.0)
assert "pasted_zz" in out, repr(out)
assert not os.path.exists(os.environ["ZHOME"] + "/fzf.args")   # fzf was not launched
a.close()
PY
    assert_success
}

@test "real zsh: a successful command reaches HISTFILE before the session exits" {
    _real_zsh_home
    # stdin-fed (not -c) so zshaddhistory/precmd run for every line
    run bash -c 'printf "%s\n" "echo marker_live_zzz" "print -r -- ON_DISK=\$(grep -c marker_live_zzz \"\$HISTFILE\")" "exit 0" \
        | env -i HOME="$1" PATH="$PATH" TERM=xterm-256color zsh -i 2>&1' _ "${_ZHOME}"
    assert_success
    assert_output --partial "ON_DISK=1"
}

@test "real zsh: the history hook preserves \$? for the prompt" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
zshaddhistory "x
"; (exit 7); _zsh_hist_commit; print rc=$?
ZSH
    assert_success
    assert_output --partial "rc=7"
}

@test "real zsh: tmuxp-ssh validates its arguments" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
tmuxp-ssh
ZSH
    assert_output --partial "usage: tmuxp-ssh"
    run _zsh_i <<'ZSH'
tmuxp-ssh -w /abs host
ZSH
    assert_output --partial "workspace must be a path relative to remote home"
}

@test "real zsh: tmuxp-ssh passes --workspace=sub, --workspace sub, -w sub and -wsub identically" {
    _real_zsh_home
    mkdir -p "${_ZHOME}/bin"
    cat > "${_ZHOME}/bin/tmuxp" <<'STUB'
#!/bin/sh
printf 'WS=[%s] S=[%s] T=[%s]\n' "$REMOTE_WORKSPACE" "$SESSION_NAME" "$SSH_TARGET"
STUB
    chmod +x "${_ZHOME}/bin/tmuxp"
    local _form
    for _form in '--workspace=sub' '--workspace sub' '-w sub' '-wsub' '-dw sub' '-dwsub'; do
        run _zsh_i <<ZSH
tmuxp-ssh -d ${_form} my.host
ZSH
        assert_success
        assert_output "WS=[sub] S=[my_host] T=[my.host]"
    done
    printf '#!/bin/sh\nexit 0\n' > "${_ZHOME}/bin/tmux"
    chmod +x "${_ZHOME}/bin/tmux"
    # -wd: w takes "d" as its value (fish argparse does the same)
    run _zsh_i <<'ZSH'
tmuxp-ssh -wd my.host
ZSH
    assert_output "WS=[d] S=[my_host] T=[my.host]"
    # flag after the positionals, explicit session name, empty default
    run _zsh_i <<'ZSH'
tmuxp-ssh my.host sess --workspace=a/b -d
ZSH
    assert_output "WS=[a/b] S=[sess] T=[my.host]"
    run _zsh_i <<'ZSH'
tmuxp-ssh -d my.host
ZSH
    assert_output "WS=[] S=[my_host] T=[my.host]"
}

@test "real zsh: tmuxp-ssh rejects an absolute workspace given as --workspace=/x" {
    _real_zsh_home
    run _zsh_i <<'ZSH'
tmuxp-ssh --workspace=/abs host
ZSH
    assert_output --partial "workspace must be a path relative to remote home"
}

@test "real zsh: claude-ls reports an empty project dir cleanly" {
    _real_zsh_home
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    run _zsh_i <<'ZSH'
claude-ls
ZSH
    assert_success
    assert_output --partial "No sessions found for:"
}

# ── keychain snippet: keys from ~/.ssh/config AND config.d drop-ins ──────────
# ssh-config ships `Include config.d/*.conf` and puts host entries (with their
# IdentityFile lines) in ~/.ssh/config.d/<NN>-<name>.conf (#440). The snippet
# must load those keys too, and keychain must print syntax for THIS shell
# whatever $SHELL says (fish/zsh/bash coexist).
_kc_fixture() {
    local _home="${INIT_UBUNTU_TEST_SCRATCH}/kc-home" _stub="${INIT_UBUNTU_TEST_SCRATCH}/kc-bin"
    mkdir -p "${_home}/.ssh/config.d" "${_stub}"
    printf 'Include config.d/*.conf\nHost top\n    IdentityFile ~/.ssh/id_top\n' > "${_home}/.ssh/config"
    printf 'Host a\n    IdentityFile ~/.ssh/id_dropin\n' > "${_home}/.ssh/config.d/10-a.conf"
    printf 'Host b\n    IdentityFile ~/.ssh/id_ignored\n' > "${_home}/.ssh/config.d/README.txt"
    cat > "${_stub}/keychain" <<STUB
#!/bin/sh
printf 'SHELL=%s ARGS=%s\n' "\$SHELL" "\$*" >> "${INIT_UBUNTU_TEST_SCRATCH}/kc.log"
STUB
    chmod +x "${_stub}/keychain"
    KC_HOME="${_home}"
    KC_PATH="${_stub}:${PATH}"
    KC_LOG="${INIT_UBUNTU_TEST_SCRATCH}/kc.log"
}

@test "20-keychain.zsh loads IdentityFile keys from config.d drop-ins" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    _kc_fixture
    HOME="${KC_HOME}" PATH="${KC_PATH}" SHELL=/usr/bin/fish XDG_RUNTIME_DIR="" \
        run zsh -f -c "source '${MODULE_DIR}/config/zsh/conf.d/20-keychain.zsh'" </dev/null
    assert_success
    run cat "${KC_LOG}"
    assert_output --partial "${KC_HOME}/.ssh/id_top"
    assert_output --partial "${KC_HOME}/.ssh/id_dropin"
    refute_output --partial "id_ignored"
    assert_output --partial "SHELL=/bin/zsh "
}
