#!/bin/bash
#
# rename-user.sh
# Rename an existing Ubuntu user account IN PLACE: login name, home
# directory, and (if present) the matching user-private group. Keeps the
# same UID, password, and existing group memberships (adm/sudo/docker/...).
#
# This is NOT create+delete: nothing about the account is recreated, so all
# existing files, ownership, and group memberships carry over untouched.
#
# IMPORTANT: run this from a DIFFERENT admin account than the one being
# renamed (e.g. run it while logged in as some other sudo user, not the
# account you're renaming). Renaming requires killing the target account's
# running processes first (usermod refuses to rename an account that's still
# in use) -- if you're logged in AS that account, this would kill your own
# session mid-rename. In remote mode (--host) the SSH account is the one
# running it, so it must not be the account being renamed either.
#
# Usage: see usage() below, or ./rename-user.sh --help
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
用法:./rename-user.sh [選項] [<old-username>] [<new-username>]

就地改名既有的 Ubuntu 使用者:登入名稱、家目錄,以及同名的個人群組(若有)。
UID、密碼、既有的群組成員資格(adm/sudo/docker/...)都保持不變。

  不帶參數執行時會先詢問目標機器 [SSH_USER@]IP,直接按 Enter = 這台本機。
  本機:不需要自己打 sudo,腳本會在需要時自動透過 sudo 重新執行。
  遠端:輸入目標機器或用 --host 指定,所有問題都在這台電腦上問完,確認後才逐台執行;
        確認之前任何機器都不會被修改。

注意:請用「另一個」管理者帳號執行(遠端則是 SSH 帳號不能是要改名的帳號)。
改名前必須終止目標帳號的所有程序,如果你正以該帳號登入,連線也會被中斷。

參數(每個參數會跳過對應的問題)
  <old-username>, --from NAME   目前的使用者名稱;省略時會互動詢問
  <new-username>, --to NAME     新的使用者名稱;省略時會互動詢問
  --host [SSH_USER@]IP          目標機器,可重複或用逗號 a,b,c;IP 可用 ssh 設定名稱
                                不給 = 執行時詢問(直接按 Enter = 這台本機)
  --yes, -y                     跳過確認(包含「終止目標帳號的程序」)
  --local                       在這台本機執行,不詢問目標機器
  -h, --help                    顯示這份說明

範例:
  ./rename-user.sh                                    # 依序詢問目標機器、新舊名稱、確認
  ./rename-user.sh --local <old-username> <new-username>   # 本機,只詢問確認
  ./rename-user.sh --from <old-username> --to <new-username> --host <SSH_USER>@<HOST_IP>
EOF
}

# ---- Parse options (before self-elevation: --help never asks for a password,
#      and a stray option is never mistaken for a username) -------------------

OLD_USERNAME=""
NEW_USERNAME=""
HOSTS=()
ASSUME_YES=0
LOCAL=0          # --local: run on this machine, don't ask for a target
SURVEY=0          # internal (remote mode): report what would happen, change nothing
POS=()
while (($#)); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --from)    (($# >= 2)) || { echo "錯誤:--from 需要目前的使用者名稱" >&2; exit 2; }; OLD_USERNAME="$2"; shift 2 ;;
        --to)      (($# >= 2)) || { echo "錯誤:--to 需要新的使用者名稱" >&2; exit 2; }; NEW_USERNAME="$2"; shift 2 ;;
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
if [[ ${#POS[@]} -gt 2 ]]; then
    echo "錯誤:參數太多:${POS[*]}(用 --help 查看用法)" >&2; exit 2
fi
[[ -n "$OLD_USERNAME" ]] || OLD_USERNAME="${POS[0]:-}"
[[ -n "$NEW_USERNAME" ]] || NEW_USERNAME="${POS[1]:-}"


check_names() {
    if ! [[ "$OLD_USERNAME" =~ $NAME_RE ]]; then
        echo "錯誤:使用者名稱 '$OLD_USERNAME' 不合法(開頭必須是小寫字母或底線)" >&2
        exit 1
    fi
    if ! [[ "$NEW_USERNAME" =~ $NAME_RE ]]; then
        echo "錯誤:使用者名稱 '$NEW_USERNAME' 不合法(開頭必須是小寫字母或底線)" >&2
        exit 1
    fi
    if [[ "$OLD_USERNAME" == "$NEW_USERNAME" ]]; then
        echo "錯誤:新舊使用者名稱相同,沒有需要改的" >&2
        exit 1
    fi
}

# ---- Target: this machine, or remote (--host / asked) --------------------

choose_target

# Remote mode runs on this computer and never self-elevates.
if [[ "$REMOTE" -eq 1 ]]; then
    R_BUNDLE_DIR="$SCRIPT_DIR"; R_ARG_HOSTS=("${HOSTS[@]+"${HOSTS[@]}"}")
    # shellcheck source=modules/remote.sh
    source "$SCRIPT_DIR/modules/remote.sh"
    r_init

    if [[ -z "$OLD_USERNAME" || -z "$NEW_USERNAME" ]]; then
        printf '\n%s\n' "【使用者】要改名的帳號與新名稱"
    fi
    if [[ -z "$OLD_USERNAME" ]]; then
        until r_read OLD_USERNAME "目前的使用者名稱:" && OLD_USERNAME="$(sanitize "$OLD_USERNAME")" && [[ "$OLD_USERNAME" =~ $NAME_RE ]]; do
            r_warn "名稱不合法(開頭必須是小寫字母或底線)"
        done
    fi
    if [[ -z "$NEW_USERNAME" ]]; then
        until r_read NEW_USERNAME "新的使用者名稱:" && NEW_USERNAME="$(sanitize "$NEW_USERNAME")" && [[ "$NEW_USERNAME" =~ $NAME_RE ]]; do
            r_warn "名稱不合法(開頭必須是小寫字母或底線)"
        done
    fi
    OLD_USERNAME="$(sanitize "$OLD_USERNAME")"
    NEW_USERNAME="$(sanitize "$NEW_USERNAME")"
    check_names

    r_ask_hosts
    r_survey_all rename-user.sh "$OLD_USERNAME" "$NEW_USERNAME"
    r_print_summary "改名使用者 $OLD_USERNAME -> $NEW_USERNAME"

    if [[ "$ASSUME_YES" -eq 0 ]]; then
        r_read CONFIRM "請再次輸入新的使用者名稱以確認:"
        [[ "$CONFIRM" == "$NEW_USERNAME" ]] || r_die "確認的名稱不相符,已中止,沒有修改任何東西"
        BUSY=0
        for i in "${R_OK[@]}"; do
            if [[ "$(r_info "$i" procs)" -gt 0 ]]; then BUSY=1; fi
        done
        if [[ "$BUSY" -eq 1 ]]; then
            echo "有機器上的 '$OLD_USERNAME' 正在執行程序(可能包含登入中的 session),改名前必須先終止。"
            r_read ANS "確定要終止這些程序、繼續改名嗎?[y/N] "
            [[ "$ANS" =~ ^[Yy]$ ]] || r_die "已中止,沒有修改任何東西"
        fi
    fi

    for i in "${R_OK[@]}"; do
        r_apply "$i" rename-user.sh --yes "$OLD_USERNAME" "$NEW_USERNAME" </dev/null
    done
    r_print_results
    exit $?
fi

# ---- 0. Self-elevate to root ----------------------------------------------

self_elevate "${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}"

# ---- 1. Resolve old / new username -----------------------------------------

if [[ -z "$OLD_USERNAME" ]]; then
    flush_stdin
    read -r -p "請輸入目前的使用者名稱(要被改名的帳號): " OLD_USERNAME
fi
OLD_USERNAME="$(sanitize "$OLD_USERNAME")"

if [[ -z "$NEW_USERNAME" ]]; then
    flush_stdin
    read -r -p "請輸入新的使用者名稱: " NEW_USERNAME
fi
NEW_USERNAME="$(sanitize "$NEW_USERNAME")"

check_names

# ---- 2. Safety checks -------------------------------------------------------

if ! id "$OLD_USERNAME" &>/dev/null; then
    echo "錯誤:使用者 '$OLD_USERNAME' 不存在" >&2
    exit 1
fi
if id "$NEW_USERNAME" &>/dev/null; then
    echo "錯誤:使用者 '$NEW_USERNAME' 已經存在,請先處理(改名或刪除)再重試" >&2
    exit 1
fi

# Refuse to rename root or other system accounts (UID < 1000).
OLD_UID="$(id -u "$OLD_USERNAME")"
if [[ "$OLD_UID" -lt 1000 ]]; then
    echo "錯誤:'$OLD_USERNAME' 是系統帳號(UID $OLD_UID),拒絕改名。" >&2
    exit 1
fi

# Refuse to rename the account currently running this script (via sudo) --
# renaming it requires killing its processes first, which would kill the very
# session running this script.
if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" == "$OLD_USERNAME" ]]; then
    echo "錯誤:'$OLD_USERNAME' 是目前執行這支腳本的帳號,拒絕改名。" >&2
    echo "      請改用其他有 sudo 權限的帳號登入後再執行。" >&2
    exit 1
fi

OLD_HOME="$(getent passwd "$OLD_USERNAME" | cut -d: -f6)"
NEW_HOME="$(dirname -- "$OLD_HOME")/$NEW_USERNAME"

if [[ -e "$NEW_HOME" ]]; then
    echo "錯誤:新的家目錄 '$NEW_HOME' 已經存在,請先處理再重試" >&2
    exit 1
fi

# Remote survey: report what would happen, change nothing.
if [[ "$SURVEY" -eq 1 ]]; then
    n="$(pgrep -u "$OLD_USERNAME" 2>/dev/null | wc -l || true)"
    echo "procs=$n"
    echo "  UID      $OLD_UID(不會改變)"
    echo "  群組     $(id -nG "$OLD_USERNAME")(保留不變)"
    echo "  家目錄   $OLD_HOME -> $NEW_HOME"
    [[ "$n" -gt 0 ]] && echo "  程式     $n 個執行中(改名前會被終止)"
    exit 0
fi

# ---- 3. Confirm --------------------------------------------------------------

echo
echo "即將把使用者 '$OLD_USERNAME' 改名為 '$NEW_USERNAME':"
echo "    UID    : $OLD_UID(不會改變)"
echo "    群組   : $(id -nG "$OLD_USERNAME")(保留不變)"
echo "    密碼   : 不會改變"
echo "    家目錄 : $OLD_HOME -> $NEW_HOME"
echo
if [[ "$ASSUME_YES" -eq 0 ]]; then
    flush_stdin
    read -r -p "請再次輸入新的使用者名稱以確認: " CONFIRM
    if [[ "$CONFIRM" != "$NEW_USERNAME" ]]; then
        echo "已中止:確認的名稱不相符。" >&2
        exit 1
    fi
fi

# ---- 4. Kill running processes (usermod -l refuses otherwise) --------------

if pgrep -u "$OLD_USERNAME" &>/dev/null; then
    if [[ "$ASSUME_YES" -eq 0 ]]; then
        echo
        echo "'$OLD_USERNAME' 目前有正在執行的程序(可能包含登入中的桌面 session),"
        echo "改名前必須先終止,否則 usermod 會拒絕操作。"
        flush_stdin
        read -r -p "確定要終止 '$OLD_USERNAME' 的所有程序、繼續改名嗎?[y/N]: " KILL_ANS
        if ! [[ "$KILL_ANS" =~ ^[Yy]$ ]]; then
            echo "已中止:使用者取消。" >&2
            exit 1
        fi
    fi
    echo "==> 終止 '$OLD_USERNAME' 的程序"
    pkill -TERM -u "$OLD_USERNAME" || true
    sleep 2
    pkill -KILL -u "$OLD_USERNAME" || true
fi

# ---- 5. Rename login + home directory, then the private group -------------

echo "==> 改名使用者帳號:$OLD_USERNAME -> $NEW_USERNAME(含搬移家目錄)"
usermod -l "$NEW_USERNAME" -d "$NEW_HOME" -m "$OLD_USERNAME"

# If there's a user-private group with the same name as the old username,
# rename it too (the Debian/Ubuntu default: useradd -m creates a same-named
# group per user). Don't touch it if it's some other shared group.
if getent group "$OLD_USERNAME" &>/dev/null; then
    echo "==> 改名對應的私有群組:$OLD_USERNAME -> $NEW_USERNAME"
    groupmod -n "$NEW_USERNAME" "$OLD_USERNAME"
fi

# Rename the crontab spool file, if present.
if [[ -f "/var/spool/cron/crontabs/$OLD_USERNAME" ]]; then
    echo "==> 搬移 crontab"
    mv -- "/var/spool/cron/crontabs/$OLD_USERNAME" "/var/spool/cron/crontabs/$NEW_USERNAME"
fi

# ---- 6. Summary -------------------------------------------------------------

echo
echo "==> 完成,結果如下:"
echo "    $(id "$NEW_USERNAME")"
echo "    家目錄: $(getent passwd "$NEW_USERNAME" | cut -d: -f6)"
echo
echo "注意:"
echo "  - 密碼沒有變更,用原本的密碼登入新帳號名稱 '$NEW_USERNAME' 即可。"
echo "  - 如果有其他地方寫死了舊帳號名稱 '$OLD_USERNAME'(例如 gdm 自動登入設定、"
echo "    systemd 服務、腳本裡的路徑),請自行檢查更新。"
