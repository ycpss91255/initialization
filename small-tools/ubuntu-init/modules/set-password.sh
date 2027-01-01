#!/bin/bash
#
# set-password.sh
# Interactively set a Linux account's password, echoing '*' per character
# typed (matching the Ubuntu installer's password prompt), with backspace
# support and confirmation.
#
# Password is always entered interactively. It is never taken from an
# argument (to avoid leaking into shell history / the process list).
#
# Usage (no need to type sudo yourself; the script self-elevates when needed):
#   ./set-password.sh <username>
#
# Examples:
#   ./set-password.sh alice
#

set -euo pipefail

# Shared start (focus-event fix, flush_stdin, sanitize, self_elevate, password
# input): see common.sh next to this file.
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

# ---- 0. Self-elevate to root ----------------------------------------------

self_elevate "$@"

# ---- 1. Resolve username -----------------------------------------------------

USERNAME="${1:-}"
if [[ -z "$USERNAME" ]]; then
    flush_stdin
    read -r -p "請輸入要設定密碼的使用者名稱: " USERNAME
fi
USERNAME="$(sanitize "$USERNAME")"

if ! id "$USERNAME" &>/dev/null; then
    echo "錯誤:使用者 '$USERNAME' 不存在" >&2
    exit 1
fi

# ---- 2. Read, confirm, and set the password ----------------------------------

# Password + confirmation with '*' echo (modules/common.sh). One attempt: a
# mismatch or empty password exits 1 without changing anything.
ask_new_password "$USERNAME"
PASSWORD="$NEW_PASSWORD"; NEW_PASSWORD=""

echo "==> 設定密碼中"
# chpasswd keeps the password out of the process list.
echo "${USERNAME}:${PASSWORD}" | chpasswd
echo "==> '$USERNAME' 的密碼已更新"
