#!/bin/bash
#
# delete-docker-user.sh
# Delete a user created by create-docker-user.sh, including the home directory.
#
# Companion to create-docker-user.sh. Self-elevates via sudo, asks for the
# username interactively if omitted, and requires explicit confirmation before
# deleting anything. With --host it runs on remote machines instead (see
# modules/remote.sh): everything is asked here, then applied on every host.
#
# Usage: see usage() below, or ./delete-docker-user.sh --help
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ORIG_ARGS=("$@")

# Shared start (focus-event fix, flush_stdin, sanitize, NAME_RE, self_elevate,
# password input, choose_target): see modules/common.sh.
if [[ ! -f "$SCRIPT_DIR/modules/common.sh" ]]; then
    echo "錯誤:找不到 $SCRIPT_DIR/modules/common.sh(請使用完整的 ubuntu-init 目錄)" >&2; exit 1
fi
# shellcheck source=modules/common.sh
source "$SCRIPT_DIR/modules/common.sh"

usage() {
    cat <<'EOF'
用法:./delete-docker-user.sh [選項] [<username>]

刪除由 create-docker-user.sh 建立的使用者,連同家目錄一起移除。
刪除前會列出摘要,並要求再輸入一次使用者名稱確認。
拒絕刪除系統帳號(UID < 1000)以及執行腳本的帳號本身。

  不帶參數執行時會先詢問目標機器 [SSH_USER@]IP,直接按 Enter = 這台本機。
  本機:不需要自己打 sudo,腳本會在需要時自動透過 sudo 重新執行。
  遠端:輸入目標機器或用 --host 指定,所有問題都在這台電腦上問完,確認後才逐台執行;
        確認之前任何機器都不會被修改。

參數(每個參數會跳過對應的問題;密碼一律執行時輸入)
  <username>, --user NAME   要刪除的使用者名稱;省略時會互動詢問
  --host [SSH_USER@]IP      目標機器,可重複或用逗號 a,b,c;IP 可用 ssh 設定名稱
                            不給 = 執行時詢問(直接按 Enter = 這台本機)
  --yes, -y                 跳過最後的確認
  --local                   在這台本機執行,不詢問目標機器
  -h, --help                顯示這份說明

範例:
  ./delete-docker-user.sh                                  # 依序詢問目標機器、使用者、確認
  ./delete-docker-user.sh --local <username>               # 本機,只詢問確認
  ./delete-docker-user.sh --user <username> --host <SSH_USER>@<HOST_IP>
  ./delete-docker-user.sh --user <username> --host <HOST_A>,<HOST_B>
EOF
}

# ---- Parse options (before self-elevation: --help never asks for a password,
#      and a stray option is never mistaken for a username) -------------------

USERNAME=""
HOSTS=()
ASSUME_YES=0
LOCAL=0          # --local: run on this machine, don't ask for a target
SURVEY=0          # internal (remote mode): print what would be deleted, change nothing
POS=()
while (($#)); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --user)    (($# >= 2)) || { echo "錯誤:--user 需要使用者名稱" >&2; exit 2; }; USERNAME="$2"; shift 2 ;;
        --host|-H) (($# >= 2)) || { echo "錯誤:$1 需要目標機器 [SSH_USER@]IP" >&2; exit 2; }
                   IFS=',' read -ra _h <<< "$2"; HOSTS+=("${_h[@]}"); shift 2 ;;
        --yes|-y)  ASSUME_YES=1; shift ;;
        --local)   LOCAL=1; shift ;;
        --survey)  SURVEY=1; shift ;;
        --)        shift; POS+=("$@"); break ;;
        -*)        echo "錯誤:未知的參數 '$1'(用 --help 查看用法)" >&2; exit 2 ;;
        *)         POS+=("$1"); shift ;;
    esac
done
if [[ ${#POS[@]} -gt 1 ]]; then
    echo "錯誤:參數太多:${POS[*]}(用 --help 查看用法)" >&2; exit 2
fi
[[ -n "$USERNAME" ]] || USERNAME="${POS[0]:-}"

# ---- Target: this machine, or remote (--host / asked) --------------------

choose_target

# Remote mode runs on this computer and never self-elevates.
if [[ "$REMOTE" -eq 1 ]]; then
    R_BUNDLE_DIR="$SCRIPT_DIR"; R_ARG_HOSTS=("${HOSTS[@]+"${HOSTS[@]}"}")
    # shellcheck source=modules/remote.sh
    source "$SCRIPT_DIR/modules/remote.sh"
    r_init

    if [[ -z "$USERNAME" ]]; then
        printf '\n%s\n' "【使用者】要刪除的使用者"
        until r_read USERNAME "使用者名稱:" && USERNAME="$(sanitize "$USERNAME")" && [[ "$USERNAME" =~ $NAME_RE ]]; do
            r_warn "名稱不合法(開頭必須是小寫字母或底線)"
        done
    fi
    USERNAME="$(sanitize "$USERNAME")"
    [[ "$USERNAME" =~ $NAME_RE ]] || r_die "使用者名稱 '$USERNAME' 不合法(開頭必須是小寫字母或底線)"

    r_ask_hosts
    r_survey_all delete-docker-user.sh "$USERNAME"
    r_print_summary "刪除使用者 $USERNAME(含家目錄)"

    if [[ "$ASSUME_YES" -eq 0 ]]; then
        echo "此操作無法復原,家目錄與其中的檔案都會被刪除。"
        r_read CONFIRM "請再次輸入使用者名稱以確認:"
        [[ "$CONFIRM" == "$USERNAME" ]] || r_die "確認的名稱不相符,已中止,沒有修改任何東西"
    fi

    for i in "${R_OK[@]}"; do
        r_apply "$i" delete-docker-user.sh --yes "$USERNAME" </dev/null
    done
    r_print_results
    exit $?
fi

# ---- 0. Self-elevate to root ----------------------------------------------

self_elevate "${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}"

# ---- 1. Resolve username ---------------------------------------------------

if [[ -z "$USERNAME" ]]; then
    flush_stdin
    read -r -p "請輸入要刪除的使用者名稱: " USERNAME
fi
USERNAME="$(sanitize "$USERNAME")"

if [[ -z "$USERNAME" ]]; then
    echo "錯誤:未輸入使用者名稱" >&2
    exit 1
fi

# Validate the username format (same rule as create-docker-user.sh).
if ! [[ "$USERNAME" =~ $NAME_RE ]]; then
    echo "錯誤:使用者名稱 '$USERNAME' 不合法(開頭必須是小寫字母或底線)" >&2
    exit 1
fi

# ---- 2. Safety checks ------------------------------------------------------

# The user must exist.
if ! id "$USERNAME" &>/dev/null; then
    echo "錯誤:使用者 '$USERNAME' 不存在,沒有東西可刪。" >&2
    exit 1
fi

# Refuse to delete root or system accounts (UID < 1000), to avoid disasters.
USER_UID="$(id -u "$USERNAME")"
if [[ "$USER_UID" -lt 1000 ]]; then
    echo "錯誤:'$USERNAME' 是系統帳號(UID $USER_UID),拒絕刪除。" >&2
    exit 1
fi

# Don't delete the account that invoked sudo (you can't pull the rug out).
if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" == "$USERNAME" ]]; then
    echo "錯誤:'$USERNAME' 是目前執行此腳本的帳號,拒絕刪除。" >&2
    exit 1
fi

HOME_DIR="$(getent passwd "$USERNAME" | cut -d: -f6)"

# Remote survey: report what would be removed, change nothing.
if [[ "$SURVEY" -eq 1 ]]; then
    echo "uid=$USER_UID"
    echo "  UID      $USER_UID"
    echo "  群組     $(id -nG "$USERNAME")"
    if [[ -n "$HOME_DIR" && -d "$HOME_DIR" ]]; then
        echo "  家目錄   $HOME_DIR($(du -sh "$HOME_DIR" 2>/dev/null | cut -f1),將被移除)"
    else
        echo "  家目錄   ${HOME_DIR:-<none>}(不存在)"
    fi
    n="$(pgrep -u "$USERNAME" 2>/dev/null | wc -l || true)"
    [[ "$n" -gt 0 ]] && echo "  程式     $n 個執行中(會被終止)"
    exit 0
fi

# ---- 3. Confirm ------------------------------------------------------------

echo
echo "即將刪除使用者 '$USERNAME':"
echo "    UID    : $USER_UID"
echo "    群組   : $(id -nG "$USERNAME")"
echo "    家目錄 : ${HOME_DIR:-<none>}(將被移除)"
echo
if [[ "$ASSUME_YES" -eq 0 ]]; then
    echo "此操作無法復原,家目錄與其中的檔案都會被刪除。"
    flush_stdin
    read -r -p "請再次輸入使用者名稱以確認: " CONFIRM

    if [[ "$CONFIRM" != "$USERNAME" ]]; then
        echo "已中止:確認的名稱不相符。" >&2
        exit 1
    fi
fi

# ---- 4. Kill running processes, then delete -------------------------------

# A logged-in user cannot be removed; terminate their processes first.
if pgrep -u "$USERNAME" &>/dev/null; then
    echo "==> '$USERNAME' 有正在執行的程序,將其終止"
    pkill -TERM -u "$USERNAME" || true
    sleep 2
    pkill -KILL -u "$USERNAME" || true
fi

echo "==> 正在刪除使用者 '$USERNAME' 及其家目錄"
if command -v deluser &>/dev/null; then
    deluser --remove-home "$USERNAME"
else
    userdel -r "$USERNAME"
fi

# deluser --remove-home only collects regular files, symlinks and directories;
# sockets and FIFOs are skipped and the following rmdir calls fail silently,
# leaving an orphaned home directory behind. Remove whatever is left, but only
# for a sane path under /home/.
if [[ -n "$HOME_DIR" && -e "$HOME_DIR" ]]; then
    if [[ "$HOME_DIR" =~ ^/home/[^/]+/?$ ]]; then
        echo "==> 家目錄 '$HOME_DIR' 仍有殘留(例如 socket),將其移除"
        rm -rf -- "$HOME_DIR"
    else
        echo "[WARN] 家目錄 '$HOME_DIR' 不在 /home/ 底下,不自動刪除,請手動檢查。" >&2
    fi
fi

# ---- 5. Summary -----------------------------------------------------------

echo
FAILED=0
if id "$USERNAME" &>/dev/null; then
    echo "[WARN] 使用者 '$USERNAME' 仍然存在,請檢查。" >&2
    FAILED=1
else
    echo "[OK] 使用者 '$USERNAME' 已刪除。"
fi

if [[ -n "$HOME_DIR" && -e "$HOME_DIR" ]]; then
    echo "[WARN] 家目錄 '$HOME_DIR' 仍然存在,請檢查。" >&2
    FAILED=1
elif [[ -n "$HOME_DIR" ]]; then
    echo "[OK] 家目錄 '$HOME_DIR' 已移除。"
fi

exit "$FAILED"
