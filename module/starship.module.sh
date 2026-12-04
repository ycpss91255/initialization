#!/usr/bin/env bash
# shellcheck disable=SC2034  # module metadata vars (NAME / DESCRIPTION / CATEGORY / TAGS / ...) consumed by engine post-source — https://www.shellcheck.net/wiki/SC2034
# module/starship.module.sh — starship cross-shell prompt (binary only)  [archetype: github-release]
#
# Installs the upstream musl tarball to /opt/starship and symlinks
# /usr/local/bin/starship. It does NOT touch any shell rc: the zsh module
# ships the prompt config (module/config/zsh/starship.toml) and wires
# `starship init zsh` itself, replacing fish's tide prompt.
#
# Standalone usage:
#   bash module/starship.module.sh install [--dry-run]
#   bash module/starship.module.sh upgrade / remove / purge / verify / doctor
#
# Engine usage:
#   setup_ubuntu install starship

# ── BEGIN: shared-bootstrap ─────────────────────────────────────────────────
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
# ── END: shared-bootstrap ───────────────────────────────────────────────────

# ── BEGIN: shared-metadata ──────────────────────────────────────────────────
NAME="starship"
VERSION_PROVIDED="latest"
CATEGORY="optional"
TAGS=("shell" "cli-essentials")
HOMEPAGE="https://starship.rs/"

declare -gA DESCRIPTION=(
    [en]="starship cross-shell prompt (single-binary GitHub release)"
    [zh-TW]="starship 跨 shell 提示列(GitHub release 單一執行檔)"
)
declare -gA POST_INSTALL_MESSAGE=(
    [en]="Installed the binary only. Install the zsh module to get the prompt wired up: setup_ubuntu install zsh."
    [zh-TW]="只安裝了執行檔;要啟用提示列請安裝 zsh 模組:setup_ubuntu install zsh。"
)
declare -gA WARN_MESSAGE=()

SUPPORTED_UBUNTU=("22.04" "24.04" "26.04")
SUPPORTED_PLATFORMS=("desktop" "server" "wsl")
DEPENDS_ON=("curl")
CONFLICTS_WITH=()
SUPPORTS_USER_HOME=false

RISK_LEVEL="low"
REBOOT_REQUIRED=false
INSTALL_TARGET_DEFAULT="sudo"

TEST_VERIFY_CMD="command -v starship && starship --version"
# ── END: shared-metadata ────────────────────────────────────────────────────

# ── BEGIN: archetype-data ───────────────────────────────────────────────────
# Archetype B: GitHub-release tarball. Asset names are version-free, so the
# archetype's stable releases/latest/download URL applies as-is.
GITHUB_REPO="starship/starship"
GITHUB_ASSET_PATTERN="starship-$(uname -m)-unknown-linux-musl.tar.gz"
INSTALL_DIR="/opt/starship"
BIN_NAME="starship"
BIN_PATH_IN_TAR="starship"     # tarball ships the bare binary at archive root
BIN_LINK="/usr/local/bin/starship"
STRIP_COMPONENTS=0
USE_SUDO=true
CONFIG_PATHS=()                # config lives in (and is purged with) the zsh module
module_use_github_release_archetype
# ── END: archetype-data ─────────────────────────────────────────────────────

# The Sidecar records the parsed binary version (starship has no
# version-bearing resolver variable for the stable-URL path).
module_provided_version() { _starship_local_version; }

# detect: upstream publishes musl tarballs for x86_64 and aarch64.
detect() {
    case "$(uname -m)" in
        x86_64|aarch64) return 0 ;;
        *) return 1 ;;
    esac
}

is_recommended() {
    ! is_installed
}

# is_outdated: compare the Sidecar version against the latest release tag.
# No Sidecar -> unknown -> report "not outdated" without hitting the network.
is_outdated() {
    local _local="" _remote=""
    _local="$(module_sidecar_get_version "${NAME}" 2>/dev/null)" || return 1
    [[ -n "${_local}" ]] || return 1
    get_github_pkg_latest_version _remote "${GITHUB_REPO}" 2>/dev/null || return 1
    [[ -n "${_remote}" && "${_local}" != "${_remote}" ]]
}

# doctor: binary present + runnable; warn (not fail) on a missing Sidecar.
doctor() {
    if ! is_installed; then
        log_warn "[${NAME}] doctor: starship is not installed"
        return 1
    fi
    if ! _starship_run_bin --version >/dev/null 2>&1; then
        log_warn "[${NAME}] doctor: starship is present but not runnable"
        return 1
    fi
    if ! module_sidecar_get_version "${NAME}" >/dev/null 2>&1; then
        log_warn "[${NAME}] doctor: Sidecar missing (ADR-0001 drift; re-run install/upgrade to heal)"
    fi
    return 0
}

# ── Private helpers ─────────────────────────────────────────────────────────
# Run the installed binary: prefer BIN_LINK, fall back to PATH lookup.
_starship_run_bin() {
    local _bin="${BIN_LINK:-/usr/local/bin/starship}"
    [[ -x "${_bin}" ]] || _bin="${BIN_NAME:-starship}"
    "${_bin}" "$@"
}

_starship_local_version() {
    local _v=""
    _v="$(_starship_run_bin --version 2>/dev/null \
        | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1)" || true
    printf '%s' "${_v:-unknown}"
}

# ── BEGIN: shared-footer ────────────────────────────────────────────────────
if [[ "${MODULE_STANDALONE:-false}" == "true" ]]; then
    module_standalone_main "$@"
fi
# ── END: shared-footer ──────────────────────────────────────────────────────
