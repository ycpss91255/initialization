#!/bin/bash
#
# modules/remote.sh
# Shared "remote mode" for create-docker-user.sh / delete-docker-user.sh /
# rename-user.sh (--host [SSH_USER@]IP). Sourced, never executed directly.
#
# Same approach as ldap/cleanup-ldap-user.sh:
#   - every question is asked on THIS computer; the targets never prompt
#     (their stdin is taken by `sudo -S`)
#   - SSH password is entered once per host and reused for login (askpass +
#     ControlMaster) and for sudo; it only ever travels via a 600 file / stdin
#   - per host: copy the ubuntu-init scripts to a private temp dir, run the
#     script as root non-interactively, delete the temp dir
#   - flow: precheck + read-only survey on all hosts -> local summary ->
#     one confirmation -> apply
#
# Requires modules/common.sh to be sourced first (flush_stdin). Callers set
# R_BUNDLE_DIR (the ubuntu-init dir) and R_ARG_HOSTS (from --host) before
# calling r_init.

# Sourced twice is fine (once to ask for the target, once for remote mode).
[[ -n "${_R_LOADED:-}" ]] && return 0
_R_LOADED=1

R_BUNDLE_DIR="${R_BUNDLE_DIR:-}"
R_FIRST_HOST=""   # host typed at r_pick_target, used first by r_ask_hosts
R_ARG_HOSTS=("${R_ARG_HOSTS[@]+"${R_ARG_HOSTS[@]}"}")
R_WORK=""
T_HOST=(); T_USER=(); T_SHOW=(); T_SUDO=(); T_INFO=()
R_OK=(); R_BAD=(); R_RESULTS=(); R_FAILED=0
_R_SO=()

r_die()  { echo "錯誤:$*" >&2; exit 1; }
r_warn() { echo "警告:$*" >&2; }
r_log()  { echo "==> $*"; }

r_valid_login() { [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]]; }

# r_read VAR PROMPT: plain line read with focus sequences stripped.
# EOF aborts (instead of looping forever in the "ask until valid" loops).
r_read() {
    local _v
    flush_stdin
    if ! read -rp "$2" _v; then
        [[ -n "$_v" ]] || { echo; r_die "沒有輸入(EOF),已中止,沒有修改任何東西"; }
    fi
    _v="$(printf '%s' "$_v" | sed -E $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g' | tr -d '[:cntrl:]')"
    printf -v "$1" '%s' "$_v"
}

# r_read_secret VAR PROMPT: hidden read with focus sequences stripped
r_read_secret() {
    local _v
    flush_stdin
    if ! read -rsp "$2" _v; then
        [[ -n "$_v" ]] || { echo; r_die "沒有輸入(EOF),已中止,沒有修改任何東西"; }
    fi
    echo
    _v="${_v//$'\e[I'/}"; _v="${_v//$'\e[O'/}"
    printf -v "$1" '%s' "$_v"
}

# ---- setup / teardown --------------------------------------------------------

r_cleanup() {
    local s
    [[ -n "$R_WORK" && -d "$R_WORK" ]] || return 0
    for s in "$R_WORK"/cm-*; do [[ -S "$s" ]] && ssh -o ControlPath="$s" -O exit _ >/dev/null 2>&1; done
    rm -rf "$R_WORK"
}

r_init() {
    [[ -n "$R_BUNDLE_DIR" && -d "$R_BUNDLE_DIR/modules" ]] || r_die "找不到 ubuntu-init 目錄:$R_BUNDLE_DIR"
    command -v ssh >/dev/null || r_die "這台電腦沒有 ssh"
    command -v tar >/dev/null || r_die "這台電腦沒有 tar"
    local v; v="$(ssh -V 2>&1)"
    [[ "$v" =~ OpenSSH_([0-9]+)\.([0-9]+) ]] || r_die "看不懂 ssh 版本:$v"
    { [[ "${BASH_REMATCH[1]}" -gt 8 ]] || { [[ "${BASH_REMATCH[1]}" -eq 8 ]] && [[ "${BASH_REMATCH[2]}" -ge 4 ]]; }; } \
        || r_die "這台電腦需要 OpenSSH 8.4 以上(SSH_ASKPASS_REQUIRE),目前是 $v"
    R_WORK="$(mktemp -d "${TMPDIR:-/tmp}/ubuntu-init.XXXXXX")"; chmod 700 "$R_WORK"
    trap r_cleanup EXIT
    printf '#!/bin/sh\nexec cat "$PW_FILE"\n' > "$R_WORK/askpass"; chmod 700 "$R_WORK/askpass"
}

# ---- ssh plumbing --------------------------------------------------------------

r_ssh_resolve() { ssh -G "$1" 2>/dev/null | awk -v f="$2" '$1==f {print $2; exit}'; }

_r_so() {
    _R_SO=(-o "ControlPath=$R_WORK/cm-$1")
    [[ -z "${T_USER[$1]}" ]] || _R_SO+=(-o "User=${T_USER[$1]}")
    _R_SO+=(-o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new
        -o "PreferredAuthentications=publickey,password,keyboard-interactive"
        -o NumberOfPasswordPrompts=1)
}
r_open() {
    _r_so "$1"
    SSH_ASKPASS="$R_WORK/askpass" SSH_ASKPASS_REQUIRE=force PW_FILE="$R_WORK/pw.$1" \
        ssh "${_R_SO[@]}" -o ControlMaster=yes -o ControlPersist=30m -fN "${T_HOST[$1]}" </dev/null
}
r_ssh()    { local i="$1"; shift; _r_so "$i"; ssh -n "${_R_SO[@]}" -o ControlMaster=no -o BatchMode=yes "${T_HOST[$i]}" "$@"; }
r_ssh_in() { local i="$1"; shift; _r_so "$i"; ssh    "${_R_SO[@]}" -o ControlMaster=no -o BatchMode=yes "${T_HOST[$i]}" "$@"; }

# ---- hosts ---------------------------------------------------------------------

# r_add_host ARG: 0 = added, 1 = retry (empty password), 2 = bad argument
r_add_host() {
    local arg h u="" pw i rh ru
    arg="$(echo "$1" | xargs)"
    if [[ "$arg" == *@* ]]; then u="${arg%@*}"; h="${arg##*@}"; else h="$arg"; fi
    [[ "$h" =~ ^[A-Za-z0-9._-]+$ ]] || { r_warn "位址不正確:$h"; return 2; }
    [[ -z "$u" ]] || r_valid_login "$u" || { r_warn "SSH 帳號不正確:$u"; return 2; }
    rh="$(r_ssh_resolve "$h" hostname || true)"; rh="${rh:-$h}"
    ru="${u:-$(r_ssh_resolve "$h" user || true)}"; ru="${ru:-$(id -un)}"
    [[ "$rh" == "$h" ]] || r_log "$h -> $ru@$rh(來自 ssh 設定)"
    r_read_secret pw "$ru@$rh 的密碼(SSH 登入與 sudo 共用):"
    [[ -n "$pw" ]] || { r_warn "密碼是空的"; return 1; }
    i=${#T_HOST[@]}
    T_HOST+=("$h"); T_USER+=("$u"); T_SHOW+=("$ru@$rh"); T_SUDO+=(""); T_INFO+=("")
    ( umask 077; printf '%s\n' "$pw" > "$R_WORK/pw.$i" )
}

# r_pick_target: asked when no --host/--local was given (interactive only).
# Enter = this machine (returns 1); otherwise the host is kept in R_FIRST_HOST.
r_pick_target() {
    printf '%s\n' "【目標機器】要在哪台機器執行?遠端請輸入有 sudo 權限的帳號"
    r_read R_FIRST_HOST "目標機器 [SSH_USER@]IP(直接按 Enter = 這台本機):"
    R_FIRST_HOST="$(echo "$R_FIRST_HOST" | xargs)"
    [[ -n "$R_FIRST_HOST" ]]
}

r_ask_hosts() {
    local h more rc
    if [[ -z "$R_FIRST_HOST" ]]; then
        printf '\n%s\n' "【目標機器】輸入目標機器上有 sudo 權限的帳號"
    fi
    if [[ ${#R_ARG_HOSTS[@]} -gt 0 ]]; then
        for h in "${R_ARG_HOSTS[@]}"; do
            [[ -n "$(echo "$h" | xargs)" ]] || continue
            while :; do
                rc=0; r_add_host "$h" || rc=$?
                [[ "$rc" -eq 0 ]] && break
                [[ "$rc" -eq 2 ]] && r_die "--host 不正確:$h"
            done
        done
        [[ ${#T_HOST[@]} -gt 0 ]] || r_die "--host 沒有指定任何機器"
        return
    fi
    while :; do
        if [[ -n "$R_FIRST_HOST" ]]; then h="$R_FIRST_HOST"; R_FIRST_HOST=""
        else r_read h "目標機器 [SSH_USER@]IP:"; fi
        [[ -n "$h" ]] || continue
        # empty password -> ask again for the same host; bad address -> new host
        while :; do rc=0; r_add_host "$h" || rc=$?; [[ "$rc" -eq 1 ]] || break; done
        [[ "$rc" -eq 0 ]] || continue
        r_read more "還要加其他機器嗎?[y/N] "
        [[ "$more" =~ ^[Yy]$ ]] || break
    done
}

# ---- privileged execution -------------------------------------------------------

# r_sudo INDEX CMD: run CMD as root on that host. The caller's stdin is passed
# to CMD. For password sudo, the password line goes first and `sudo -k` forces
# sudo to really read it, so it can never leak into CMD's stdin.
r_sudo() {
    local i="$1" cmd="$2"
    case "${T_SUDO[$i]}" in
        root)     r_ssh_in "$i" "$cmd" ;;
        nopasswd) r_ssh_in "$i" "sudo -n $cmd" ;;
        password) { cat "$R_WORK/pw.$i"; cat; } | r_ssh_in "$i" "sudo -k -S -p '' $cmd" ;;
        *)        r_die "內部錯誤:${T_SHOW[$i]} 尚未檢查 sudo" ;;
    esac
}

# r_run INDEX SCRIPT ARGS...: copy the bundle to a private temp dir on the
# host, run SCRIPT as root with ARGS (caller's stdin -> SCRIPT), remove the dir.
r_run() {
    local i="$1" script="$2"; shift 2
    local rdir rc=0 cmd x
    rdir="$(r_ssh "$i" 'umask 077; mktemp -d /tmp/ubuntu-init.XXXXXX')" || { echo "無法在遠端建立暫存目錄"; return 1; }
    if ! tar -C "$R_BUNDLE_DIR" -cf - create-docker-user.sh delete-docker-user.sh rename-user.sh modules \
            | r_ssh_in "$i" "tar -C '$rdir' -xf -"; then
        r_ssh "$i" "rm -rf '$rdir'" || true
        echo "無法把腳本複製到遠端"; return 1
    fi
    cmd="bash $(printf '%q' "$rdir/$script")"
    for x in "$@"; do cmd+=" $(printf '%q' "$x")"; done
    r_sudo "$i" "$cmd" || rc=$?
    r_ssh "$i" "rm -rf '$rdir'" || true
    return "$rc"
}

# r_precheck INDEX: log in, find out how to become root. Sets R_REASON on failure.
r_precheck() {
    local i="$1"
    R_REASON=""
    r_open "$i" || { R_REASON="SSH 登入失敗"; return 1; }
    if [[ "$(r_ssh "$i" 'id -u' 2>/dev/null)" == "0" ]]; then
        T_SUDO[i]=root
    elif r_ssh "$i" 'sudo -k -n true' >/dev/null 2>&1; then
        T_SUDO[i]=nopasswd
    elif r_ssh_in "$i" "sudo -k -S -p '' true" < "$R_WORK/pw.$i" >/dev/null 2>&1; then
        T_SUDO[i]=password
    else
        R_REASON="${T_SHOW[$i]%@*} 無法使用 sudo(密碼錯誤或沒有 sudo 權限)"; return 1
    fi
}

# r_survey_all SCRIPT ARGS...: precheck every host and run SCRIPT --survey ARGS
# (read-only). Fills R_OK (indices), R_BAD ("host:reason") and T_INFO.
r_survey_all() {
    local script="$1"; shift
    local i out
    R_OK=(); R_BAD=()
    echo
    for i in "${!T_HOST[@]}"; do
        r_log "檢查 ${T_SHOW[$i]}"
        if ! r_precheck "$i"; then R_BAD+=("${T_SHOW[$i]}:$R_REASON"); continue; fi
        if out="$(r_run "$i" "$script" --survey "$@" </dev/null 2>&1)"; then
            T_INFO[i]="$out"; R_OK+=("$i")
        else
            R_BAD+=("${T_SHOW[$i]}:$(printf '%s\n' "$out" | sed '/^[[:space:]]*$/d' | tail -n1 | sed 's/^錯誤://')")
        fi
    done
    if [[ ${#R_OK[@]} -eq 0 ]]; then
        for i in "${R_BAD[@]}"; do echo "  跳過    $i"; done
        r_die "沒有可以執行的機器,沒有修改任何東西"
    fi
}

# r_info INDEX KEY: value of a "KEY=value" line from that host's survey
r_info() { printf '%s\n' "${T_INFO[$1]}" | sed -n "s/^$2=//p" | head -n1; }

# r_print_summary TITLE: survey details (lines starting with two spaces) per host
r_print_summary() {
    local i b
    echo; echo "================ 摘要:$1 ================"
    for i in "${R_OK[@]}"; do
        echo " ${T_SHOW[$i]}"
        printf '%s\n' "${T_INFO[$i]}" | grep '^  ' | sed 's/^/ /' || true
    done
    for b in "${R_BAD[@]}"; do echo " 跳過 $b"; done
    echo "=========================================================="
}

# r_apply INDEX SCRIPT ARGS... (stdin -> SCRIPT): run one host, record the result
r_apply() {
    local i="$1"; shift
    echo; r_log "========== ${T_SHOW[$i]} =========="
    if r_run "$i" "$@"; then R_RESULTS+=("完成    ${T_SHOW[$i]}")
    else R_RESULTS+=("失敗    ${T_SHOW[$i]}"); R_FAILED=1; fi
}

r_print_results() {
    local x
    echo; r_log "結果"
    for x in "${R_RESULTS[@]}"; do echo "  $x"; done
    for x in "${R_BAD[@]}";     do echo "  跳過    $x"; done
    [[ "$R_FAILED" -eq 0 && ${#R_BAD[@]} -eq 0 ]]
}
