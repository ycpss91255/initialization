#!/usr/bin/env bash
# 讓「有 sudo 權限的帳號」在一段時間內免輸入 sudo 密碼，時間到自動收回。
#
# 流程：
#   1) 輸入帳號           帳號不存在 -> 取消
#   2) 輸入密碼           密碼不正確、或帳號沒有 sudo 權限 -> 取消（不會改任何設定）
#   3) 選擇免密碼的時間   密碼正確後才會問，然後開通；時間到自動收回
#
# 預設對「這台本機」操作；要對遠端用 --host 指定 ssh 別名（my-server）或 user@IP，
# 遠端會用你輸入的帳號 ssh 登入。帳號有預設值（別名的 User / user@IP 的 user / 本機目前使用者），
# 直接按 Enter 就是接受預設。
#
# 用法：
#   bash sudo-nopasswd.sh [-t 時間] [-u 帳號] [--host 目標 ...]    # 開通
#   bash sudo-nopasswd.sh --status [--host 目標 ...]               # 查看目前狀態
#   bash sudo-nopasswd.sh --revoke [--host 目標 ...]               # 立刻收回
#
#   -t 時間     30m / 2h / 1d / 90（純數字=分鐘）；沒給就跳選單
#   -u 帳號     事先指定帳號，就不再問帳號
#   --host, -H  指定目標，可重複；不給 = 本機（也可寫 --host local）；目標也可直接寫在最後
#   --dry-run   只問帳號並列出會對哪些 帳號@主機 操作，不問密碼、不連線
#
# 範例：
#   bash sudo-nopasswd.sh                         # 本機
#   bash sudo-nopasswd.sh --host my-server     # 遠端
#   bash sudo-nopasswd.sh -t 2h -u admin --host 192.0.2.10
#   bash sudo-nopasswd.sh --revoke --host my-server
#
# 運作方式：
#   - 密碼用 read -s 讀取，只經由 stdin 傳給 `sudo -S`，不會出現在參數列、環境變數、
#     歷史紀錄或任何檔案裡。
#   - 開通 = 寫入 /etc/sudoers.d/90-tmp-nopasswd-<帳號>（先用 visudo -cf 驗證語法），
#     並建立 systemd timer（絕對時間 + Persistent=true）到期刪除；中途重開機也會補收回。
#   - 重複執行 = 以新的時間覆蓋。本機也可以輸入別的帳號：腳本會用 su 切成該帳號再 sudo（需要該帳號的密碼）。
#   - 遠端若沒有 ssh 金鑰，ssh 會自己再問一次登入密碼（可先用 push-server-key.sh 裝金鑰）。
set -euo pipefail

if [[ -t 1 ]]; then printf '\e[?1004l'; fi   # 關閉 tmux focus event，避免污染 read

# ---------- 參數 ----------
action=grant; dry=0; dur=""; user_opt=""; targets=()
while (($#)); do
  case "$1" in
    -t) (($# >= 2)) || { echo "-t 需要時間（例如 30m、2h、1d）" >&2; exit 2; }; dur="$2"; shift 2 ;;
    -u|--user) (($# >= 2)) || { echo "$1 需要帳號名稱" >&2; exit 2; }; user_opt="$2"; shift 2 ;;
    --host|-H) (($# >= 2)) || { echo "$1 需要目標（ssh 別名或 user@IP）" >&2; exit 2; }; targets+=("$2"); shift 2 ;;
    --revoke) action=revoke; shift ;;
    --status) action=status; shift ;;
    --dry-run) dry=1; shift ;;
    -h|--help) sed -n '2,35p' "$0"; exit 0 ;;
    --) shift; targets+=("$@"); break ;;
    -*) echo "未知參數：$1" >&2; exit 2 ;;
    *) targets+=("$1"); shift ;;
  esac
done
((${#targets[@]})) || targets=(local)   # 沒指定目標 = 本機

need() { command -v "$1" >/dev/null || { echo "缺少指令：$1" >&2; exit 2; }; }
need base64
[[ -t 0 ]] || { echo "需要互動式終端機（要輸入帳號與密碼）" >&2; exit 2; }

# ---------- 工具函式 ----------
parse_duration() {  # 30m / 2h / 1d / 90 -> 秒
  local s="${1,,}" n
  [[ "$s" =~ ^([0-9]+)([smhd]?)$ ]] || return 1
  n="${BASH_REMATCH[1]}"
  case "${BASH_REMATCH[2]}" in
    s) echo "$n" ;;
    ''|m) echo $((n * 60)) ;;
    h) echo $((n * 3600)) ;;
    d) echo $((n * 86400)) ;;
  esac
}

flush_stdin() {  # 清掉終端機已緩衝的輸入（例如 focus 事件）
  [[ -t 0 ]] || return 0
  local _t; while read -r -t 0.05 -n 4096 _t 2>/dev/null; do :; done; return 0
}

clean() { printf '%s' "$1" | sed -E $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g' | tr -d '[:cntrl:][:space:]'; }

# 目標 -> 「連線目標<TAB>預設帳號」；本機為 "local<TAB>目前使用者"
resolve() {
  local t="$1" cfg user
  if [[ "$t" == local ]]; then printf 'local\t%s\n' "$(id -un)"; return 0; fi
  if [[ "$t" == *@* ]]; then printf '%s\t%s\n' "${t#*@}" "${t%%@*}"; return 0; fi
  cfg="$(ssh -G "$t" 2>/dev/null)" || { echo "無法解析別名：$t" >&2; return 1; }
  user="$(awk '/^user /{print $2; exit}' <<<"$cfg")"
  [[ -n "$user" ]] || { echo "$t 查不到 User，請確認 ssh 設定" >&2; return 1; }
  printf '%s\t%s\n' "$t" "$user"
}

# ---------- 在目標機器上以 root 執行的內容 ----------
read -r -d '' PAYLOAD <<'PAYLOAD_EOF' || true
set -eu
action=$1; u=$2; secs=${3:-0}
name="tmp-nopasswd-${u//./_}"           # sudoers.d 會忽略含 "." 的檔名
sf="/etc/sudoers.d/90-$name"
unit="/etc/systemd/system/$name"
case "$action" in
  check) echo "OK  密碼正確，帳號具備 sudo 權限" ;;
  status)
    if [ -f "$sf" ]; then
      echo "ACTIVE  免密碼生效中"
      systemctl list-timers "$name.timer" --no-legend 2>/dev/null | sed 's/^/        /' || true
    else
      echo "INACTIVE  目前需要 sudo 密碼"
    fi ;;
  revoke)
    systemctl disable --now "$name.timer" >/dev/null 2>&1 || true
    rm -f "$sf" "$unit.timer" "$unit.service"
    systemctl daemon-reload
    echo "REVOKED  已收回" ;;
  grant)
    command -v systemctl >/dev/null || { echo "目標沒有 systemd，無法排程自動收回，已中止" >&2; exit 1; }
    command -v visudo >/dev/null || { echo "目標沒有 visudo，已中止" >&2; exit 1; }
    exp=$(( $(date +%s) + secs ))
    when=$(date -d "@$exp" '+%Y-%m-%d %H:%M:%S')
    tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
    printf '# 暫時免密碼，由 sudo-nopasswd.sh 建立，到期 %s\n%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$when" "$u" >"$tmp"
    visudo -cf "$tmp" >/dev/null || { echo "sudoers 語法驗證失敗，已中止" >&2; exit 1; }
    cat >"$unit.service" <<EOF
[Unit]
Description=Revoke temporary NOPASSWD sudo for $u
[Service]
Type=oneshot
ExecStart=/bin/rm -f $sf
ExecStartPost=/bin/sh -c 'rm -f $unit.timer $unit.service; systemctl daemon-reload; systemctl stop --no-block $name.timer'
EOF
    cat >"$unit.timer" <<EOF
[Unit]
Description=Expire temporary NOPASSWD sudo for $u
[Timer]
OnCalendar=$when
Persistent=true
AccuracySec=1s
[Install]
WantedBy=timers.target
EOF
    install -m 0440 -o root -g root "$tmp" "$sf"
    systemctl daemon-reload
    systemctl enable --now "$name.timer" >/dev/null 2>&1
    systemctl restart "$name.timer"
    if sudo -l -U "$u" 2>/dev/null | grep -q 'NOPASSWD: *ALL'; then
      echo "GRANTED  免密碼已開啟，到期：$when"
    else
      echo "WARN  已寫入 $sf，但 sudo -l 沒看到 NOPASSWD（可能被 sudoers 其他規則覆蓋）" >&2
    fi ;;
esac
PAYLOAD_EOF

# stdin 內容：第一行讀密碼，之後是 payload 與呼叫（bash -s 逐行讀腳本，read 剛好吃到密碼那行）
build_stdin() {  # $1=action $2=user $3=secs $4=password
  local b64; b64="$(printf '%s' "$PAYLOAD" | base64 -w0)"
  printf '%s\n' 'IFS= read -r PW'
  printf '%s\n' "$4"
  printf '%s\n' "PAYLOAD=\$(printf %s '$b64' | base64 -d)"
  printf '%s\n' "printf '%s\\n' \"\$PW\" | sudo -S -p '' bash -c \"\$PAYLOAD\" _ '$1' '$2' '$3'"
}

# 本機要以「別的帳號」身分執行時：su 到該帳號，再用它的密碼 sudo。
# su 只肯從終端機讀密碼，所以用 python 的 pty 代為輸入；密碼只經由 stdin 傳入，不放在參數列。
read -r -d '' PYSU <<'PYSU_EOF' || true
import os, pty, sys, select, shlex, termios
user, payload, action, secs = sys.argv[1:5]
pw = sys.stdin.readline().rstrip("\n")
cmd = "sudo -S -p 'SUDOPW:' bash -c %s _ %s %s %s" % tuple(shlex.quote(x) for x in (payload, action, user, secs))
os.environ["LC_ALL"] = "C"
pid, fd = pty.fork()
if pid == 0:
    os.execvp("su", ["su", "-s", "/bin/bash", user, "-c", cmd])
a = termios.tcgetattr(fd); a[3] &= ~termios.ECHO; termios.tcsetattr(fd, termios.TCSANOW, a)
out = b""; tail = b""; sent_su = False; sent_sudo = False
while True:
    r, _, _ = select.select([fd], [], [], 60)
    if not r:
        break
    try:
        d = os.read(fd, 4096)
    except OSError:
        break
    if not d:
        break
    out += d; tail = (tail + d)[-64:]
    if not sent_su and b"Password:" in tail:
        os.write(fd, (pw + "\n").encode()); sent_su = True; tail = b""
    elif sent_su and not sent_sudo and b"SUDOPW:" in tail:
        os.write(fd, (pw + "\n").encode()); sent_sudo = True; tail = b""
_, st = os.waitpid(pid, 0)
txt = out.decode(errors="replace").replace("\r", "")
for noise in ("Password: ", "Password:", "SUDOPW:"):
    txt = txt.replace(noise, "")
sys.stdout.write("\n".join(l for l in txt.split("\n") if l.strip()) + "\n")
sys.exit(os.waitstatus_to_exitcode(st))
PYSU_EOF

ssh_opts=(-o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=2)

run_on() {  # $1=索引 $2=action $3=secs
  local i=$1 c="${conns[$1]}" u="${users[$1]}"
  if [[ "$c" == local && "$u" != "$(id -un)" ]]; then
    printf '%s\n' "${pws[$i]}" | python3 -I -c "$PYSU" "$u" "$PAYLOAD" "$2" "$3"
  elif [[ "$c" == local ]]; then
    build_stdin "$2" "$u" "$3" "${pws[$i]}" | bash -s
  else
    build_stdin "$2" "$u" "$3" "${pws[$i]}" | ssh "${ssh_opts[@]}" -l "$u" "$c" 'bash -s'
  fi
}

# ---------- 步驟 1：輸入帳號（並確認帳號存在） ----------
conns=(); defs=(); bad=0
for t in "${targets[@]}"; do
  [[ "$t" == local ]] || need ssh   # 只有指定遠端目標才需要 ssh
  if r="$(resolve "$t")"; then conns+=("${r%%$'\t'*}"); defs+=("${r##*$'\t'}"); else bad=1; fi
done
((bad)) && { echo "有目標解析失敗，已取消（沒有動任何機器）" >&2; exit 1; }

users=()
for i in "${!conns[@]}"; do
  u="$user_opt"
  if [[ -z "$u" ]]; then
    flush_stdin
    read -r -p "[${conns[$i]}] 請輸入帳號 [預設 ${defs[$i]}]: " u
    u="$(clean "$u")"; u="${u:-${defs[$i]}}"
  fi
  [[ "$u" =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ ]] || { echo "帳號名稱不合法：$u，已取消" >&2; exit 2; }
  [[ "$u" != root ]] || { echo "root 本來就不需要 sudo 密碼，請改用一般帳號，已取消" >&2; exit 2; }
  if [[ "${conns[$i]}" == local ]]; then
    id "$u" &>/dev/null || { echo "帳號 $u 不存在，已取消" >&2; exit 1; }
    [[ "$u" == "$(id -un)" ]] || need python3   # 本機切換成別的帳號才需要 python3
  fi
  users+=("$u")
done
if ((dry)); then
  for i in "${!conns[@]}"; do printf '  %-24s -> 帳號 %s\n' "${conns[$i]}" "${users[$i]}"; done
  echo "[DryRun] 沒有問密碼、沒有連線、沒有改任何機器"; exit 0
fi

# ---------- 步驟 2：輸入密碼並驗證（錯誤 -> 取消） ----------
pws=(); ok=()
trap 'pws=()' EXIT
for i in "${!conns[@]}"; do
  flush_stdin
  read -rsp "[${conns[$i]}] 請輸入「${users[$i]}」的密碼: " pw; echo
  pws[i]="$pw"; pw=""
  if [[ -z "${pws[$i]}" ]]; then echo "密碼不可為空，已取消 ${conns[$i]}" >&2; continue; fi
  if run_on "$i" check 0 >/dev/null 2>&1; then
    echo "OK 密碼正確"; ok+=("$i")
  else
    echo "驗證失敗（密碼不正確、帳號沒有 sudo 權限，或無法連線），已取消 ${conns[$i]}，沒有改任何設定" >&2
  fi
done
((${#ok[@]})) || exit 1

# ---------- 步驟 3：選擇時間 -> 執行 ----------
secs=0
if [[ "$action" == grant ]]; then
  if [[ -z "$dur" ]]; then
    flush_stdin
    echo "請選擇免密碼的持續時間："
    echo "  1) 15 分鐘"
    echo "  2) 30 分鐘"
    echo "  3) 1 小時 [預設]"
    echo "  4) 4 小時"
    echo "  5) 8 小時"
    echo "  6) 1 天"
    echo "  7) 自訂（例如 45m、3h、2d）"
    read -r -p "請輸入選項 [1-7，預設 3]: " c
    case "${c:-3}" in
      1) dur=15m ;; 2) dur=30m ;; 3) dur=1h ;; 4) dur=4h ;; 5) dur=8h ;; 6) dur=1d ;;
      7) read -r -p "請輸入時間: " dur ;;
      *) echo "無效選項，已取消" >&2; exit 2 ;;
    esac
  fi
  secs="$(parse_duration "$dur")" || { echo "時間格式不合法：$dur（範例：30m、2h、1d），已取消" >&2; exit 2; }
  ((secs >= 60 && secs <= 30 * 86400)) || { echo "時間必須介於 1 分鐘到 30 天，已取消" >&2; exit 2; }
fi

failed=0
for i in "${ok[@]}"; do
  printf '\n== %s（%s）==\n' "${conns[$i]}" "${users[$i]}"
  run_on "$i" "$action" "$secs" || { echo "FAILED: ${conns[$i]}" >&2; failed=1; continue; }
  if [[ "$action" == grant && "${conns[$i]}" != local ]]; then   # 從這台機器實際驗證
    if ssh "${ssh_opts[@]}" -l "${users[$i]}" -o BatchMode=yes "${conns[$i]}" 'sudo -n true' </dev/null 2>/dev/null; then
      echo "VERIFIED: sudo -n 可免密碼執行"
    else
      echo "提醒：驗證用的 ssh 沒有走金鑰登入或 sudo 仍要密碼，請手動確認" >&2
    fi
  fi
done
exit "$failed"
