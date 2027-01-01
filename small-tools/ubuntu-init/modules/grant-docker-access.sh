#!/bin/bash
#
# grant-docker-access.sh
# Ensure a Linux account is in the 'docker' group (rootless docker access).
# Additive/idempotent only: never removes an existing membership.
#
# Missing docker group (Docker not installed yet) is non-fatal: prints a
# [WARN] with the follow-up command instead of aborting, so it's safe to
# re-run later once Docker is installed.
#
# Usage (no need to type sudo yourself; the script self-elevates when needed):
#   ./grant-docker-access.sh <username>
#
# Examples:
#   ./grant-docker-access.sh alice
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

# ---- 2. Ensure docker access ---------------------------------------------------

# The docker group won't exist if Docker isn't installed yet. Don't treat
# that as fatal (with a hint for how to complete it once Docker is
# installed).
if ! getent group docker &>/dev/null; then
    echo "==> [WARN] 系統上還沒有 'docker' 群組(尚未安裝 Docker),略過加入群組" >&2
    echo "    之後安裝好 Docker 後執行:sudo usermod -aG docker $USERNAME" >&2
elif id -nG "$USERNAME" | tr ' ' '\n' | grep -qx docker; then
    echo "==> '$USERNAME' 已在 docker 群組中,略過"
else
    echo "==> 將 '$USERNAME' 加入 docker 群組"
    usermod -aG docker "$USERNAME"
fi
