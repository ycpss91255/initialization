#!/bin/bash
#
# create-docker-user.sh
# Create a new Ubuntu user and grant docker access. Optionally also grant
# sudo (admin) access; default is a plain user with no sudo/root.
# Orchestrates modules/set-password.sh, modules/grant-docker-access.sh, and
# (for role=admin) modules/grant-sudo-access.sh.
#
# Idempotent (safe to re-run):
#   - user does not exist -> create + set password + grant permissions
#   - user already exists -> skip creation; ask whether to change password
#                            (default: no); ensure docker (and sudo, if
#                            role=admin) group membership
#
# Password is always entered interactively. It is never taken from an argument
# (to avoid leaking into shell history / the process list). In remote mode
# (--host) it is asked on this computer and sent to each host over stdin.
#
# Usage: see usage() below, or ./create-docker-user.sh --help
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
用法:./create-docker-user.sh [選項] [<username>] [<role>]

建立新的 Ubuntu 使用者並給予 docker 權限;可選擇是否同時給 sudo(管理者)權限。
可重複執行:使用者已存在時會略過建立,並詢問是否修改密碼(預設不改)。

  不帶參數執行時會先詢問目標機器 [SSH_USER@]IP,直接按 Enter = 這台本機。
  本機:不需要自己打 sudo,腳本會在需要時自動透過 sudo 重新執行。
  遠端:輸入目標機器或用 --host 指定,所有問題(包含新使用者的密碼)都在這台電腦上問完,
        確認後才逐台執行;確認之前任何機器都不會被修改。

參數(每個參數會跳過對應的問題;密碼一律執行時輸入)
  <username>, --user NAME   要建立的使用者名稱;省略時會互動詢問
  <role>, --role ROLE       user(預設,只有 docker)或 admin(docker + sudo);
                            省略時會互動詢問
  --host [SSH_USER@]IP      目標機器,可重複或用逗號 a,b,c;IP 可用 ssh 設定名稱
                            不給 = 執行時詢問(直接按 Enter = 這台本機)
  --yes, -y                 跳過最後的確認;使用者已存在時保留原密碼
  --local                   在這台本機執行,不詢問目標機器
  -h, --help                顯示這份說明

範例:
  ./create-docker-user.sh                                  # 依序詢問目標機器、使用者、權限、密碼
  ./create-docker-user.sh --local <username> admin         # 本機,只詢問密碼
  ./create-docker-user.sh --user <username> --role user --host <SSH_USER>@<HOST_IP>
  ./create-docker-user.sh --user <username> --host <HOST_A>,<HOST_B>
EOF
}

# ---- Parse options (before self-elevation: --help never asks for a password,
#      and a stray option is never mistaken for a username) -------------------

USERNAME=""
ROLE=""
HOSTS=()
ASSUME_YES=0
LOCAL=0          # --local: run on this machine, don't ask for a target
SURVEY=0          # internal (remote mode): report what would happen, change nothing
PASSWORD_STDIN=0  # internal (remote mode): read the new password from one stdin line
POS=()
while (($#)); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --user)    (($# >= 2)) || { echo "錯誤:--user 需要使用者名稱" >&2; exit 2; }; USERNAME="$2"; shift 2 ;;
        --role)    (($# >= 2)) || { echo "錯誤:--role 需要 user 或 admin" >&2; exit 2; }; ROLE="$2"; shift 2 ;;
        --host|-H) (($# >= 2)) || { echo "錯誤:$1 需要目標機器 [SSH_USER@]IP" >&2; exit 2; }
                   IFS=',' read -ra _h <<< "$2"; HOSTS+=("${_h[@]}"); shift 2 ;;
        --yes|-y)  ASSUME_YES=1; shift ;;
        --local)   LOCAL=1; shift ;;
        --survey)  SURVEY=1; shift ;;
        --password-stdin) PASSWORD_STDIN=1; shift ;;
        --)        shift; POS+=("$@"); break ;;
        -*)        echo "錯誤:未知的參數 '$1'(用 --help 查看用法)" >&2; exit 2 ;;
        *)         POS+=("$1"); shift ;;
    esac
done
if [[ ${#POS[@]} -gt 2 ]]; then
    echo "錯誤:參數太多:${POS[*]}(用 --help 查看用法)" >&2; exit 2
fi
[[ -n "$USERNAME" ]] || USERNAME="${POS[0]:-}"
[[ -n "$ROLE" ]]     || ROLE="${POS[1]:-}"

SET_PASSWORD_SCRIPT="$SCRIPT_DIR/modules/set-password.sh"
GRANT_DOCKER_SCRIPT="$SCRIPT_DIR/modules/grant-docker-access.sh"
GRANT_SUDO_SCRIPT="$SCRIPT_DIR/modules/grant-sudo-access.sh"

for s in "$SET_PASSWORD_SCRIPT" "$GRANT_DOCKER_SCRIPT" "$GRANT_SUDO_SCRIPT"; do
    [[ -f "$s" ]] || { echo "錯誤:找不到: $s" >&2; exit 1; }
done


# Interactive role menu; sets ROLE.
ask_role() {
    local choice
    flush_stdin
    echo "請選擇要建立的權限等級:"
    echo "  1) 一般使用者(只有 docker 權限,沒有 sudo)[預設]"
    echo "  2) 管理者 admin(docker + sudo 權限)"
    read -r -p "請輸入選項 [1/2,預設 1]: " choice || true
    case "$choice" in
        2) ROLE="admin" ;;
        *) ROLE="user" ;;
    esac
}

check_role() {
    case "$ROLE" in
        user|admin) ;;
        *)
            echo "錯誤:權限等級 '$ROLE' 不合法(必須是 'user' 或 'admin')" >&2
            exit 1
            ;;
    esac
}

# ---- Target: this machine, or remote (--host / asked) --------------------

choose_target

# Remote mode runs on this computer and never self-elevates.
if [[ "$REMOTE" -eq 1 ]]; then
    R_BUNDLE_DIR="$SCRIPT_DIR"; R_ARG_HOSTS=("${HOSTS[@]+"${HOSTS[@]}"}")
    # shellcheck source=modules/remote.sh
    source "$SCRIPT_DIR/modules/remote.sh"
    r_init

    if [[ -z "$USERNAME" ]]; then
        printf '\n%s\n' "【使用者】要建立的使用者"
        until r_read USERNAME "使用者名稱:" && USERNAME="$(sanitize "$USERNAME")" && [[ "$USERNAME" =~ $NAME_RE ]]; do
            r_warn "名稱不合法(開頭必須是小寫字母或底線)"
        done
    fi
    USERNAME="$(sanitize "$USERNAME")"
    [[ "$USERNAME" =~ $NAME_RE ]] || r_die "使用者名稱 '$USERNAME' 不合法(開頭必須是小寫字母或底線)"
    if [[ -z "$ROLE" ]]; then
        printf '\n%s\n' "【權限】$USERNAME 的權限等級"
        ask_role
    fi
    check_role

    # Ask the new account's password together with the other account details,
    # before connecting anywhere (same prompt as local mode: modules/common.sh).
    printf '\n%s\n' "【密碼】$USERNAME 的登入密碼(所有機器相同)"
    ask_new_password "$USERNAME" 1
    NEW_PW="$NEW_PASSWORD"; NEW_PASSWORD=""

    r_ask_hosts
    r_survey_all create-docker-user.sh --role "$ROLE" "$USERNAME"
    r_print_summary "建立使用者 $USERNAME(權限:$ROLE)"

    # New users always get the password; where the account already exists it
    # is only applied if confirmed (default: keep the current password).
    ANY_EXISTING=0; CHANGE_EXISTING=0
    for i in "${R_OK[@]}"; do
        if [[ "$(r_info "$i" exists)" == "1" ]]; then ANY_EXISTING=1; fi
    done
    if [[ "$ANY_EXISTING" -eq 1 && "$ASSUME_YES" -eq 0 ]]; then
        r_read ANS "$USERNAME 已存在的機器,是否要套用剛才輸入的密碼?[y/N] "
        if [[ "$ANS" =~ ^[Yy]$ ]]; then CHANGE_EXISTING=1; fi
    fi

    if [[ "$ASSUME_YES" -eq 0 ]]; then
        r_read ANS "確定要在以上機器執行嗎?[y/N] "
        [[ "$ANS" =~ ^[Yy]$ ]] || r_die "已中止,沒有修改任何東西"
    fi

    for i in "${R_OK[@]}"; do
        if [[ "$(r_info "$i" exists)" != "1" || "$CHANGE_EXISTING" -eq 1 ]]; then
            # Process substitution, not a pipe: r_apply must run in this shell
            # so its R_RESULTS/R_FAILED updates survive. printf is a builtin,
            # so the password never shows up in the process list or on disk.
            r_apply "$i" create-docker-user.sh --yes --password-stdin --role "$ROLE" "$USERNAME" \
                < <(printf '%s\n' "$NEW_PW")
        else
            r_apply "$i" create-docker-user.sh --yes --role "$ROLE" "$USERNAME" </dev/null
        fi
    done
    NEW_PW=""
    r_print_results
    exit $?
fi

# ---- 0. Self-elevate to root ----------------------------------------------

self_elevate "${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}"

# ---- 1. Resolve username ---------------------------------------------------

# Take username from the argument if given, otherwise ask interactively.
if [[ -z "$USERNAME" ]]; then
    flush_stdin
    read -r -p "請輸入要建立的使用者名稱: " USERNAME
fi
USERNAME="$(sanitize "$USERNAME")"

if ! [[ "$USERNAME" =~ $NAME_RE ]]; then
    echo "錯誤:使用者名稱 '$USERNAME' 不合法(開頭必須是小寫字母或底線)" >&2
    exit 1
fi

# ---- 1b. Resolve role (user / admin) ---------------------------------------

[[ -n "$ROLE" ]] || ask_role
check_role

# Does the user already exist?
USER_EXISTS=false
if id "$USERNAME" &>/dev/null; then
    USER_EXISTS=true
fi

# Remote survey: report what would happen, change nothing.
if [[ "$SURVEY" -eq 1 ]]; then
    if [[ "$USER_EXISTS" == true ]]; then
        echo "exists=1"
        echo "  使用者   已存在(UID $(id -u "$USERNAME")),略過建立"
        echo "  群組     $(id -nG "$USERNAME")"
    else
        echo "exists=0"
        echo "  使用者   新建(含家目錄與 bash shell)"
    fi
    if [[ "$ROLE" == "admin" ]]; then
        echo "  權限     docker + sudo"
    else
        echo "  權限     docker(沒有 sudo)"
    fi
    getent group docker &>/dev/null || echo "  docker   尚未安裝,之後要補加入 docker 群組"
    exit 0
fi

# ---- 1c. Password (asked before anything is changed) -----------------------

# Same order as remote mode: the password is settled before the account is
# created, so a typo or Ctrl-C here leaves nothing half-done.
#   - --password-stdin (remote apply) -> one stdin line, never an argument
#   - new user                        -> always asked
#   - existing user                   -> ask whether to change it, default "no"
#                                        (--yes: keep it)
PASSWORD_IN=""
if [[ "$PASSWORD_STDIN" -eq 1 ]]; then
    IFS= read -r PASSWORD_IN || true
    [[ -n "$PASSWORD_IN" ]] || { echo "錯誤:--password-stdin 沒有收到密碼" >&2; exit 1; }
elif [[ "$USER_EXISTS" == false ]]; then
    ask_new_password "$USERNAME" 1
    PASSWORD_IN="$NEW_PASSWORD"; NEW_PASSWORD=""
elif [[ "$ASSUME_YES" -eq 0 ]]; then
    flush_stdin
    read -r -p "使用者 '$USERNAME' 已存在,是否要修改密碼?[y/N]: " ANS || true
    if [[ "$ANS" =~ ^[Yy]$ ]]; then
        ask_new_password "$USERNAME" 1
        PASSWORD_IN="$NEW_PASSWORD"; NEW_PASSWORD=""
    fi
fi

# ---- 2. Create the user (if missing) --------------------------------------

if [[ "$USER_EXISTS" == false ]]; then
    echo "==> 正在建立使用者 '$USERNAME'(含家目錄與 bash shell)"
    useradd -m -s /bin/bash "$USERNAME"
else
    echo "==> 使用者 '$USERNAME' 已存在,略過建立"
fi

# ---- 3. Set / update password (modules/set-password.sh) -------------------

if [[ -n "$PASSWORD_IN" ]]; then
    printf '%s\n%s\n' "$PASSWORD_IN" "$PASSWORD_IN" | bash "$SET_PASSWORD_SCRIPT" "$USERNAME" >/dev/null
    PASSWORD_IN=""
    echo "==> '$USERNAME' 的密碼已設定"
else
    echo "==> 保留原密碼,不做變更"
fi

# ---- 4. Grant permissions (modules/grant-*-access.sh) ----------------------

bash "$GRANT_DOCKER_SCRIPT" "$USERNAME"

if [[ "$ROLE" == "admin" ]]; then
    bash "$GRANT_SUDO_SCRIPT" "$USERNAME"
fi

# ---- 5. Summary -------------------------------------------------------------

echo
echo "==> 完成,結果如下:"
echo "    群組: $(id -nG "$USERNAME")"

if ! getent group docker &>/dev/null; then
    echo "    [INFO] 系統尚未安裝 Docker,之後裝好後執行:sudo usermod -aG docker $USERNAME"
elif id -nG "$USERNAME" | tr ' ' '\n' | grep -qx docker; then
    echo "    [OK] 已在 docker 群組中"
else
    echo "    [WARN] 不在 docker 群組中,請檢查" >&2
fi

if id -nG "$USERNAME" | tr ' ' '\n' | grep -qxE 'sudo|wheel'; then
    if [[ "$ROLE" == "admin" ]]; then
        echo "    [OK] 具有 sudo/root 權限(管理者)"
    else
        echo "    [WARN] 此使用者在 sudo/wheel 群組中!" >&2
    fi
elif [[ "$ROLE" == "admin" ]]; then
    echo "    [WARN] 應為管理者,但不在 sudo/wheel 群組中,請檢查" >&2
else
    echo "    [OK] 沒有 sudo/root 權限"
fi

# ---- 6. How to verify -------------------------------------------------------

if [[ "$ROLE" == "admin" ]]; then
    SUDO_CHECK_LINES="  # 2) 確認「有」 sudo/root 權限
  sudo -l            # 預期能看到允許執行的指令列表
  sudo whoami        # 預期印出 root"
else
    SUDO_CHECK_LINES="  # 2) 確認「沒有」 sudo/root 權限(應該被拒絕)
  sudo -l            # 預期出現:「user $USERNAME is not allowed to run sudo ...」
  sudo whoami        # 預期出現:「not in the sudoers file」或權限錯誤"
fi

cat <<EOF

注意:'$USERNAME' 必須登出再重新登入(或執行 'newgrp docker')才會套用 docker 群組權限。

驗證方式:

  # 1) 切換到新使用者
  sudo su - $USERNAME

$SUDO_CHECK_LINES

  # 3) 確認不需要 sudo 就能使用 docker
  docker ps          # 應該能列出容器(不會出現 "permission denied")
  docker run --rm hello-world   # 應該印出 hello-world 訊息

  # 4) 離開這個 session
  exit
EOF
