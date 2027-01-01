#!/bin/bash
#
# run-tests.sh
# Test suite for ubuntu-init: create-docker-user.sh, delete-docker-user.sh,
# rename-user.sh, and the modules/ they call. Every test runs inside a
# throwaway `ubuntu:24.04` container (via `docker run --rm`) so it never
# touches this machine's real users.
#
# Usage:
#   ./run-tests.sh              # run everything
#   ./run-tests.sh <pattern>    # only run tests whose name matches (grep -E)
#
# Requires: docker (to run the disposable test containers), python3 is
# installed inside the container on demand to verify password hashes via
# the crypt module (there's no reliable CLI for yescrypt/sha512 hash
# comparison otherwise).
#

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="ubuntu:24.04"
FILTER="${1:-}"

PASS=0
FAIL=0
FAILED_NAMES=()

# Run `docker run --rm` with ubuntu-init mounted read-only at /scripts,
# executing the given bash -c body inside.
run_in_container() {
    docker run --rm -v "$SCRIPT_DIR:/scripts:ro" "${2:-$IMAGE}" bash -c "$1"
}

# assert_test <name> <body>
# body is a bash script run inside a fresh container. It must `set -e` and
# end by printing a line starting with "RESULT:PASS" or "RESULT:FAIL:<why>".
assert_test() {
    local name="$1"
    local body="$2"
    local image="${3:-$IMAGE}"

    if [[ -n "$FILTER" ]] && ! [[ "$name" =~ $FILTER ]]; then
        return 0
    fi

    printf '=== %s ===\n' "$name"
    local out
    out="$(run_in_container "set -e; $body" "$image" 2>&1)"
    local result_line
    result_line="$(printf '%s\n' "$out" | grep -E '^RESULT:' | tail -n1)"

    if [[ "$result_line" == "RESULT:PASS" ]]; then
        echo "  PASS"
        PASS=$((PASS + 1))
    else
        echo "  FAIL"
        printf '%s\n' "$out" | sed 's/^/    | /'
        FAIL=$((FAIL + 1))
        FAILED_NAMES+=("$name")
    fi
}

# ---- create-docker-user.sh --------------------------------------------------

assert_test "create_basic_user_gets_docker_only" '
groupadd docker 2>/dev/null || true
printf "Passw0rd!\nPassw0rd!\n" | /scripts/create-docker-user.sh alice user >/dev/null
GRPS=$(id -nG alice)
if [[ "$GRPS" == *docker* && "$GRPS" != *sudo* ]]; then
    echo "RESULT:PASS"
else
    echo "groups=$GRPS"
    echo "RESULT:FAIL:expected docker but not sudo"
fi
'

assert_test "create_admin_role_gets_docker_and_sudo" '
groupadd docker 2>/dev/null || true
groupadd sudo 2>/dev/null || true
printf "Passw0rd!\nPassw0rd!\n" | /scripts/create-docker-user.sh bob admin >/dev/null
GRPS=$(id -nG bob)
if [[ "$GRPS" == *docker* && "$GRPS" == *sudo* ]]; then
    echo "RESULT:PASS"
else
    echo "groups=$GRPS"
    echo "RESULT:FAIL:expected docker and sudo"
fi
'

assert_test "create_missing_docker_group_is_nonfatal" '
# No docker group on the host at all: user creation must still succeed.
printf "Passw0rd!\nPassw0rd!\n" | /scripts/create-docker-user.sh carol user >/dev/null
if id carol &>/dev/null; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:user was not created when docker group was missing"
fi
'

assert_test "create_then_install_docker_later_backfills_group" '
printf "Passw0rd!\nPassw0rd!\n" | /scripts/create-docker-user.sh dave user >/dev/null
groupadd docker 2>/dev/null || true
printf "n\n" | /scripts/create-docker-user.sh dave user >/dev/null
GRPS=$(id -nG dave)
if [[ "$GRPS" == *docker* ]]; then
    echo "RESULT:PASS"
else
    echo "groups=$GRPS"
    echo "RESULT:FAIL:re-run after installing docker did not backfill the group"
fi
'

assert_test "create_password_backspace_correction_works" '
apt-get update -qq >/dev/null && apt-get install -y -qq python3 >/dev/null
groupadd docker 2>/dev/null || true
# types: a b X <backspace> c d  ->  should end up as "abcd"
printf "abX\x7fcd\nabX\x7fcd\n" | /scripts/create-docker-user.sh erin user >/dev/null
HASH=$(grep "^erin:" /etc/shadow | cut -d: -f2)
MATCH=$(python3 -c "import crypt; print(crypt.crypt(\"abcd\", \"$HASH\") == \"$HASH\")" 2>/dev/null)
if [[ "$MATCH" == "True" ]]; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:password after backspace correction was not abcd"
fi
'

assert_test "create_existing_user_default_keeps_password" '
groupadd docker 2>/dev/null || true
printf "Passw0rd!\nPassw0rd!\n" | /scripts/create-docker-user.sh frank user >/dev/null
HASH_BEFORE=$(grep "^frank:" /etc/shadow | cut -d: -f2)
printf "n\n" | /scripts/create-docker-user.sh frank user >/dev/null
HASH_AFTER=$(grep "^frank:" /etc/shadow | cut -d: -f2)
if [[ "$HASH_BEFORE" == "$HASH_AFTER" ]]; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:password hash changed even though the user answered N"
fi
'

assert_test "create_invalid_role_rejected" '
groupadd docker 2>/dev/null || true
if /scripts/create-docker-user.sh grace bogus </dev/null; then
    echo "RESULT:FAIL:invalid role should have been rejected"
else
    echo "RESULT:PASS"
fi
'

# ---- delete-docker-user.sh ---------------------------------------------------

assert_test "delete_removes_user_and_home" '
groupadd docker 2>/dev/null || true
printf "Passw0rd!\nPassw0rd!\n" | /scripts/create-docker-user.sh henry user >/dev/null
printf "henry\n" | /scripts/delete-docker-user.sh henry >/dev/null
if id henry &>/dev/null; then
    echo "RESULT:FAIL:user still exists after delete"
elif [[ -d /home/henry ]]; then
    echo "RESULT:FAIL:home directory still exists after delete"
else
    echo "RESULT:PASS"
fi
'

assert_test "delete_refuses_system_account" '
if /scripts/delete-docker-user.sh root </dev/null; then
    echo "RESULT:FAIL:should have refused to delete a UID<1000 account"
else
    echo "RESULT:PASS"
fi
'

assert_test "delete_wrong_confirmation_aborts" '
groupadd docker 2>/dev/null || true
printf "Passw0rd!\nPassw0rd!\n" | /scripts/create-docker-user.sh ivan user >/dev/null
printf "not-ivan\n" | /scripts/delete-docker-user.sh ivan >/dev/null || true
if id ivan &>/dev/null; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:user was deleted despite mismatched confirmation"
fi
'

# ---- rename-user.sh ------------------------------------------------------------

assert_test "rename_preserves_uid_groups_password_and_home_contents" '
groupadd sudo 2>/dev/null || true
useradd -m -s /bin/bash user
usermod -aG sudo,adm user
mkdir -p /home/user/desktop
echo "hello" > /home/user/desktop/note.txt
echo "user:MyPassw0rd" | chpasswd
OLD_UID=$(id -u user)
OLD_HASH=$(grep "^user:" /etc/shadow | cut -d: -f2)

printf "myuser\n" | /scripts/rename-user.sh user myuser >/dev/null

NEW_UID=$(id -u myuser 2>/dev/null || echo "MISSING")
NEW_HASH=$(grep "^myuser:" /etc/shadow | cut -d: -f2 2>/dev/null)
GRPS=$(id -nG myuser 2>/dev/null)
CONTENT=$(cat /home/myuser/desktop/note.txt 2>/dev/null)

if id user &>/dev/null; then
    echo "RESULT:FAIL:old username user still exists"
elif [[ "$NEW_UID" != "$OLD_UID" ]]; then
    echo "RESULT:FAIL:uid changed ($OLD_UID -> $NEW_UID)"
elif [[ "$NEW_HASH" != "$OLD_HASH" ]]; then
    echo "RESULT:FAIL:password hash changed"
elif [[ "$GRPS" != *sudo* || "$GRPS" != *adm* ]]; then
    echo "groups=$GRPS"
    echo "RESULT:FAIL:groups not preserved"
elif [[ "$CONTENT" != "hello" ]]; then
    echo "RESULT:FAIL:home directory contents lost"
else
    echo "RESULT:PASS"
fi
'

assert_test "rename_refuses_existing_target_name" '
useradd -m -s /bin/bash existing
useradd -m -s /bin/bash target
if /scripts/rename-user.sh existing target </dev/null; then
    echo "RESULT:FAIL:should refuse when target name already exists"
else
    echo "RESULT:PASS"
fi
'

assert_test "rename_refuses_system_account" '
if /scripts/rename-user.sh daemon newdaemon </dev/null; then
    echo "RESULT:FAIL:should refuse UID<1000 accounts"
else
    echo "RESULT:PASS"
fi
'

assert_test "rename_refuses_self_via_sudo_user" '
useradd -m -s /bin/bash selfie
if SUDO_USER=selfie /scripts/rename-user.sh selfie selfie2 </dev/null; then
    echo "RESULT:FAIL:should refuse renaming the account running the script"
else
    echo "RESULT:PASS"
fi
'

assert_test "rename_with_active_process_asks_then_kills_and_renames" '
useradd -m -s /bin/bash busy
echo "busy:pw" | chpasswd
su -s /bin/bash -c "sleep 300 &" busy
sleep 0.3
printf "busyrenamed\ny\n" | /scripts/rename-user.sh busy busyrenamed >/dev/null
if id busyrenamed &>/dev/null && ! pgrep -u busyrenamed &>/dev/null; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:rename with active process did not complete cleanly"
fi
'

# ---- modules/ standalone usability ---------------------------------------------

assert_test "module_set_password_standalone" '
apt-get update -qq >/dev/null && apt-get install -y -qq python3 >/dev/null
useradd -m -s /bin/bash judy
printf "NewPass1\nNewPass1\n" | /scripts/modules/set-password.sh judy >/dev/null
HASH=$(grep "^judy:" /etc/shadow | cut -d: -f2)
MATCH=$(python3 -c "import crypt; print(crypt.crypt(\"NewPass1\", \"$HASH\") == \"$HASH\")" 2>/dev/null)
if [[ "$MATCH" == "True" ]]; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:standalone set-password.sh did not set the expected password"
fi
'

assert_test "module_grant_docker_access_standalone" '
groupadd docker 2>/dev/null || true
useradd -m -s /bin/bash kevin
/scripts/modules/grant-docker-access.sh kevin >/dev/null
GRPS=$(id -nG kevin)
if [[ "$GRPS" == *docker* ]]; then
    echo "RESULT:PASS"
else
    echo "groups=$GRPS"
    echo "RESULT:FAIL:standalone grant-docker-access.sh did not add the docker group"
fi
'

assert_test "module_grant_docker_access_missing_group_nonfatal" '
useradd -m -s /bin/bash larry
if /scripts/modules/grant-docker-access.sh larry; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:grant-docker-access.sh should not fail when the docker group is missing"
fi
'

assert_test "module_grant_sudo_access_standalone_additive_only" '
groupadd sudo 2>/dev/null || true
useradd -m -s /bin/bash mallory
/scripts/modules/grant-sudo-access.sh mallory >/dev/null
GRPS=$(id -nG mallory)
if [[ "$GRPS" == *sudo* ]]; then
    echo "RESULT:PASS"
else
    echo "groups=$GRPS"
    echo "RESULT:FAIL:standalone grant-sudo-access.sh did not add the sudo group"
fi
'

assert_test "module_grant_sudo_access_does_not_touch_docker" '
groupadd docker 2>/dev/null || true
groupadd sudo 2>/dev/null || true
useradd -m -s /bin/bash nancy
usermod -aG docker nancy
/scripts/modules/grant-sudo-access.sh nancy >/dev/null
GRPS=$(id -nG nancy)
if [[ "$GRPS" == *docker* && "$GRPS" == *sudo* ]]; then
    echo "RESULT:PASS"
else
    echo "groups=$GRPS"
    echo "RESULT:FAIL:grant-sudo-access.sh should not have removed the pre-existing docker membership"
fi
'

# ---- shared password prompt (modules/common.sh) ---------------------------------

assert_test "create_password_mismatch_asks_again" '
groupadd docker 2>/dev/null || true
printf "first1\nother2\nfinal3\nfinal3\n" | /scripts/create-docker-user.sh kim user >/dev/null
h=$(getent shadow kim | cut -d: -f2)
if [[ -n "$h" ]] && perl -e "exit(crypt(\$ARGV[0], \$ARGV[1]) eq \$ARGV[1] ? 0 : 1)" final3 "$h"; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:after a mismatch the second, matching pair should be used"
fi
'

assert_test "module_set_password_mismatch_fails_without_change" '
useradd -m -s /bin/bash leo && echo "leo:OldPw1" | chpasswd
before=$(getent shadow leo | cut -d: -f2)
rc=0; printf "aaa1\nbbb2\n" | /scripts/modules/set-password.sh leo >/dev/null 2>&1 || rc=$?
after=$(getent shadow leo | cut -d: -f2)
if [[ $rc -ne 0 && "$before" == "$after" ]]; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:rc=$rc, mismatch must fail and keep the old password"
fi
'

# ---- --help / option handling ---------------------------------------------------
# Run as a non-root user in a container that has no sudo: if a script reached
# self-elevation it would fail with "沒有安裝 sudo", so a clean exit 0 proves
# --help is handled before elevation (i.e. never asks for a sudo password).

for s in create-docker-user.sh delete-docker-user.sh rename-user.sh; do
    assert_test "help_${s%.sh}_before_sudo" '
for opt in --help -h; do
    out=$(su nobody -s /bin/bash -c "/scripts/'"$s"' $opt" 2>&1) || { echo "$out"; echo "RESULT:FAIL:$opt exited non-zero"; exit 0; }
    [[ "$out" == *用法* ]] || { echo "$out"; echo "RESULT:FAIL:$opt did not print usage"; exit 0; }
    [[ "$out" != *需要\ root\ 權限* ]] || { echo "$out"; echo "RESULT:FAIL:$opt tried to self-elevate"; exit 0; }
done
echo "RESULT:PASS"
'

    assert_test "unknown_option_${s%.sh}_rejected" '
rc=0; out=$(su nobody -s /bin/bash -c "/scripts/'"$s"' --bogus" 2>&1) || rc=$?
if [[ $rc -eq 2 && "$out" == *未知的參數* ]]; then
    echo "RESULT:PASS"
else
    echo "rc=$rc"; echo "$out"
    echo "RESULT:FAIL:expected exit 2 with 未知的參數"
fi
'
done

# ---- delete: leftovers that deluser --remove-home skips -------------------------
# deluser only collects regular files / symlinks / dirs, so a socket or FIFO in
# the home dir survives and the home dir is left behind. The script must clean
# it up and report both the account and the home dir as removed.

assert_test "delete_removes_home_with_socket_and_fifo" '
apt-get update -qq >/dev/null 2>&1
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq adduser perl >/dev/null 2>&1
command -v deluser >/dev/null || { echo "RESULT:FAIL:deluser not installed"; exit 0; }
useradd -m -s /bin/bash sockuser
su sockuser -c "mkdir -p ~/.codex/ctl && mkfifo ~/.codex/pipe &&
    perl -MIO::Socket::UNIX -e \"IO::Socket::UNIX->new(Type=>SOCK_STREAM,Local=>\\\$ENV{HOME}.q{/.codex/ctl/s.sock},Listen=>1) or die\""
[[ -S /home/sockuser/.codex/ctl/s.sock && -p /home/sockuser/.codex/pipe ]] || { echo "RESULT:FAIL:fixture not created"; exit 0; }
rc=0; out=$(printf "sockuser\n" | /scripts/delete-docker-user.sh sockuser 2>&1) || rc=$?
if [[ $rc -eq 0 && ! -e /home/sockuser ]] && ! id sockuser &>/dev/null; then
    echo "RESULT:PASS"
else
    echo "rc=$rc"; echo "$out"; find /home/sockuser 2>/dev/null
    echo "RESULT:FAIL:home dir or account left behind"
fi
'

# ---- remote mode (--host) -------------------------------------------------------
# One container plays both sides: the scripts run as the "PC" and ssh into
# admin@127.0.0.1 (password auth, sudo with password) inside the same container.

REMOTE_BASE="${REMOTE_BASE:-ubuntu:24.04}"   # e.g. REMOTE_BASE=ubuntu:22.04 ./run-tests.sh remote_
REMOTE_IMAGE="ubuntu-init-test-sshd:${REMOTE_BASE#*:}"
REMOTE_SETUP='
mkdir -p /run/sshd && /usr/sbin/sshd
useradd -m -s /bin/bash admin && echo "admin:AdminPw1" | chpasswd && usermod -aG sudo admin
groupadd docker 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do (exec 3<>/dev/tcp/127.0.0.1/22) 2>/dev/null && break; sleep 0.3; done
# pw_ok USER PASSWORD: the stored hash matches PASSWORD
pw_ok() { local h; h=$(getent shadow "$1" | cut -d: -f2); perl -e "exit(crypt(\$ARGV[0], \$ARGV[1]) eq \$ARGV[1] ? 0 : 1)" "$2" "$h"; }
'

remote_wanted() {
    # build the sshd image only if at least one remote_* test will run
    [[ -z "$FILTER" || "$FILTER" == *remote* ]]
}

if remote_wanted; then
    echo "=== (building $REMOTE_IMAGE) ==="
    docker build -q --build-arg REMOTE_BASE="$REMOTE_BASE" -t "$REMOTE_IMAGE" - >/dev/null <<'DOCKERFILE' || { echo "  docker build failed"; exit 1; }
ARG REMOTE_BASE
FROM ${REMOTE_BASE}
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
        openssh-server openssh-client sudo adduser perl expect >/dev/null \
    && rm -rf /var/lib/apt/lists/*
DOCKERFILE

    assert_test "remote_create_sends_new_password_via_stdin" "$REMOTE_SETUP"'
rc=0; out=$(printf "UserPw9!\nUserPw9!\nAdminPw1\n" | /scripts/create-docker-user.sh --user carol --role user --host admin@127.0.0.1 --yes 2>&1) || rc=$?
G=$(id -nG carol)
if [[ $rc -eq 0 && "$out" == *"完成    admin@127.0.0.1"* && "$G" == *docker* && "$G" != *sudo* ]] && pw_ok carol "UserPw9!" && ! ls -d /tmp/ubuntu-init.* 2>/dev/null; then
    echo "RESULT:PASS"
else
    echo "groups=$G"; ls -d /tmp/ubuntu-init.* 2>/dev/null || true
    echo "RESULT:FAIL:carol not created correctly, wrong password, or temp dir left behind"
fi
' "$REMOTE_IMAGE"

    # With NOPASSWD sudo the SSH password must NOT be fed to the script's stdin
    # (it would otherwise become the new user's password).
    assert_test "remote_create_with_nopasswd_sudo_keeps_password_right" "$REMOTE_SETUP"'
echo "admin ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-admin && chmod 440 /etc/sudoers.d/90-admin
printf "UserPw9!\nUserPw9!\nAdminPw1\n" | /scripts/create-docker-user.sh --user dave --role admin --host admin@127.0.0.1 --yes
G=$(id -nG dave)
if [[ "$G" == *docker* && "$G" == *sudo* ]] && pw_ok dave "UserPw9!" && ! pw_ok dave "AdminPw1"; then
    echo "RESULT:PASS"
else
    echo "groups=$G"
    echo "RESULT:FAIL:dave got the wrong password or groups"
fi
' "$REMOTE_IMAGE"

    assert_test "remote_create_existing_user_keeps_password_by_default" "$REMOTE_SETUP"'
useradd -m -s /bin/bash erin && echo "erin:OldPw1" | chpasswd
printf "NewPw1\nNewPw1\nAdminPw1\n\ny\n" | /scripts/create-docker-user.sh --user erin --role user --host admin@127.0.0.1
if pw_ok erin "OldPw1" && id -nG erin | grep -qw docker; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:existing user password changed or docker group missing"
fi
' "$REMOTE_IMAGE"

    assert_test "remote_create_existing_user_applies_password_when_confirmed" "$REMOTE_SETUP"'
useradd -m -s /bin/bash ivan && echo "ivan:OldPw1" | chpasswd
printf "NewPw1\nNewPw1\nAdminPw1\ny\ny\n" | /scripts/create-docker-user.sh --user ivan --role user --host admin@127.0.0.1
if pw_ok ivan "NewPw1" && ! pw_ok ivan "OldPw1"; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:confirmed password change was not applied"
fi
' "$REMOTE_IMAGE"

    assert_test "remote_delete_removes_user_and_socket_leftovers" "$REMOTE_SETUP"'
useradd -m -s /bin/bash victim
su victim -c "mkdir -p ~/.codex/ctl && mkfifo ~/.codex/pipe &&
    perl -MIO::Socket::UNIX -e \"IO::Socket::UNIX->new(Type=>SOCK_STREAM,Local=>\\\$ENV{HOME}.q{/.codex/ctl/s.sock},Listen=>1) or die\""
printf "AdminPw1\nvictim\n" | /scripts/delete-docker-user.sh --user victim --host admin@127.0.0.1
if ! id victim &>/dev/null && [[ ! -e /home/victim ]]; then
    echo "RESULT:PASS"
else
    find /home/victim 2>/dev/null || true
    echo "RESULT:FAIL:victim or its home dir still exists"
fi
' "$REMOTE_IMAGE"

    assert_test "remote_delete_wrong_confirmation_changes_nothing" "$REMOTE_SETUP"'
useradd -m -s /bin/bash keeper
rc=0; printf "AdminPw1\nnope\n" | /scripts/delete-docker-user.sh keeper --host admin@127.0.0.1 || rc=$?
if [[ $rc -ne 0 ]] && id keeper &>/dev/null && [[ -d /home/keeper ]]; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:rc=$rc, keeper should be untouched"
fi
' "$REMOTE_IMAGE"

    assert_test "remote_delete_refuses_the_ssh_account_itself" "$REMOTE_SETUP"'
rc=0; out=$(printf "AdminPw1\nadmin\n" | /scripts/delete-docker-user.sh --user admin --host admin@127.0.0.1 2>&1) || rc=$?
if [[ $rc -ne 0 ]] && id admin &>/dev/null && [[ "$out" == *拒絕刪除* ]]; then
    echo "RESULT:PASS"
else
    echo "$out"
    echo "RESULT:FAIL:rc=$rc, deleting the SSH account must be refused"
fi
' "$REMOTE_IMAGE"

    assert_test "remote_wrong_ssh_password_changes_nothing" "$REMOTE_SETUP"'
useradd -m -s /bin/bash keeper2
rc=0; out=$(printf "WrongPw\nkeeper2\n" | /scripts/delete-docker-user.sh --user keeper2 --host admin@127.0.0.1 --yes 2>&1) || rc=$?
if [[ $rc -ne 0 ]] && id keeper2 &>/dev/null && [[ "$out" == *沒有修改任何東西* ]]; then
    echo "RESULT:PASS"
else
    echo "$out"
    echo "RESULT:FAIL:rc=$rc, a failed login must not change anything"
fi
' "$REMOTE_IMAGE"

    # Running out of input (EOF) must abort, not loop forever on "ask until valid".
    assert_test "remote_eof_on_input_aborts_without_changes" "$REMOTE_SETUP"'
rc=0; out=$(printf "AdminPw1\n" | timeout 60 /scripts/create-docker-user.sh --user frank --role user --host admin@127.0.0.1 2>&1) || rc=$?
if [[ $rc -ne 0 && $rc -ne 124 ]] && ! id frank &>/dev/null && [[ "$out" == *EOF* ]]; then
    echo "RESULT:PASS"
else
    echo "$out" | tail -n 5
    echo "RESULT:FAIL:rc=$rc (124 = hung), frank must not be created"
fi
' "$REMOTE_IMAGE"

    assert_test "remote_rename_keeps_uid_and_kills_processes_after_confirm" "$REMOTE_SETUP"'
useradd -m -s /bin/bash olduser && usermod -aG docker olduser
OLD_UID=$(id -u olduser)
su olduser -c "nohup sleep 300 >/dev/null 2>&1 &"
sleep 0.5
printf "AdminPw1\nnewuser\ny\n" | /scripts/rename-user.sh --from olduser --to newuser --host admin@127.0.0.1
if [[ "$(id -u newuser)" == "$OLD_UID" ]] && id -nG newuser | grep -qw docker && [[ -d /home/newuser ]] && ! id olduser &>/dev/null; then
    echo "RESULT:PASS"
else
    id newuser || true
    echo "RESULT:FAIL:rename did not preserve uid/groups/home"
fi
' "$REMOTE_IMAGE"

    # ---- no --host on a real terminal: ask for the target (driven by expect,
    # since flush_stdin drops input that is typed ahead of a prompt) ----------

    # Enter = this machine. As a non-root user the script re-execs via sudo; the
    # re-exec must NOT ask for the target again (the next prompt must be the
    # username, otherwise expect times out).
    assert_test "remote_tty_enter_means_local_and_sudo_reexec_does_not_ask_again" "$REMOTE_SETUP"'
export LANG=C.UTF-8
cat > /tmp/t.exp <<"EXP"
set timeout 20
proc step {pat ans} {
    expect {
        -ex $pat { send "$ans\r" }
        timeout  { puts "\nTIMEOUT waiting for: $pat"; exit 1 }
        eof      { puts "\nEOF (script ended) waiting for: $pat"; exit 1 }
    }
}
spawn su --pty admin -c "/scripts/create-docker-user.sh"
step "直接按 Enter = 這台本機" ""
step "password for admin" "AdminPw1"
step "請輸入要建立的使用者名稱" "gina"
step "請輸入選項" "1"
step "的密碼" "GinaPw1"
step "請再次確認密碼" "GinaPw1"
expect {
    eof     {}
    timeout { puts "\nTIMEOUT at end"; exit 1 }
}
EXP
rc=0; expect /tmp/t.exp || rc=$?
if [[ $rc -eq 0 ]] && id -nG gina | grep -qw docker && pw_ok gina "GinaPw1"; then
    echo "RESULT:PASS"
else
    echo "RESULT:FAIL:rc=$rc, local interactive create did not complete"
fi
' "$REMOTE_IMAGE"

    # Typing a host = remote mode, then "add more hosts?" like the ldap scripts.
    assert_test "remote_tty_typed_host_goes_remote" "$REMOTE_SETUP"'
export LANG=C.UTF-8
cat > /tmp/t.exp <<"EXP"
set timeout 30
proc step {pat ans} {
    expect {
        -ex $pat { send "$ans\r" }
        timeout  { puts "\nTIMEOUT waiting for: $pat"; exit 1 }
        eof      { puts "\nEOF (script ended) waiting for: $pat"; exit 1 }
    }
}
spawn /scripts/create-docker-user.sh
step "直接按 Enter = 這台本機" "admin@127.0.0.1"
step "使用者名稱:" "hank"
step "請輸入選項" "2"
step "的密碼:" "HankPw1"
# the new account password is echoed as one * per character (modules/common.sh)
expect {
    -ex "*******" {}
    timeout { puts "\nTIMEOUT: no starred echo for the new password"; exit 1 }
}
step "請再次確認密碼" "HankPw1"
step "的密碼(SSH 登入與 sudo 共用)" "AdminPw1"
step "還要加其他機器嗎" "n"
step "確定要在以上機器執行嗎" "y"
expect {
    -ex "完成    admin@127.0.0.1" {}
    timeout { puts "\nTIMEOUT waiting for result"; exit 1 }
    eof     { puts "\nEOF before result"; exit 1 }
}
expect eof
EXP
rc=0; expect /tmp/t.exp || rc=$?
G=$(id -nG hank 2>/dev/null || true)
if [[ $rc -eq 0 && "$G" == *docker* && "$G" == *sudo* ]] && pw_ok hank "HankPw1"; then
    echo "RESULT:PASS"
else
    echo "groups=$G"
    echo "RESULT:FAIL:rc=$rc, interactive remote create did not complete"
fi
' "$REMOTE_IMAGE"
fi

# ---- summary --------------------------------------------------------------------

echo
echo "================================================================"
echo "PASS=$PASS  FAIL=$FAIL"
if [[ "$FAIL" -gt 0 ]]; then
    echo "Failed tests:"
    for n in "${FAILED_NAMES[@]}"; do
        echo "  - $n"
    done
    exit 1
fi
echo "全部通過。"
