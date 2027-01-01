#!/bin/bash
#
# grant-sudo-access.sh
# Ensure a Linux account is in the 'sudo' group (admin/root access).
# Additive/idempotent only: never removes an existing membership.
#
# Missing sudo group is non-fatal: prints a [WARN] instead of aborting.
#
# Usage (no need to type sudo yourself; the script self-elevates when needed):
#   ./grant-sudo-access.sh <username>
#
# Examples:
#   ./grant-sudo-access.sh alice
#

set -euo pipefail

# Shared start (focus-event fix, flush_stdin, sanitize, self_elevate, password
# input): see common.sh next to this file.
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

# ---- 0. Self-elevate to root ----------------------------------------------

self_elevate "$@"

# ---- 1. Args ------------------------------------------------------------------

USERNAME="${1:-}"
if [[ -z "$USERNAME" ]]; then
    echo "錯誤:缺少使用者名稱。用法: $0 <username>" >&2
    exit 1
fi
if ! id "$USERNAME" &>/dev/null; then
    echo "錯誤:使用者 '$USERNAME' 不存在" >&2
    exit 1
fi

# ---- 2. Ensure sudo access ------------------------------------------------------

if ! getent group sudo &>/dev/null; then
    echo "==> [WARN] 系統上沒有 'sudo' 群組,略過加入" >&2
elif id -nG "$USERNAME" | tr ' ' '\n' | grep -qx sudo; then
    echo "==> '$USERNAME' 已在 sudo 群組中,略過"
else
    echo "==> 將 '$USERNAME' 加入 sudo 群組(管理者權限)"
    usermod -aG sudo "$USERNAME"
fi
