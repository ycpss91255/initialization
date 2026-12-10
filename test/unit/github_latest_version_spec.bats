#!/usr/bin/env bats
# test/unit/github_latest_version_spec.bats
#
# Tests for get_github_pkg_latest_version (issue #472).
#
# A lookup failure used to call log_fatal, which exits 1 in the current shell, so
# a caller's `|| fallback` never ran and `2>/dev/null` callers printed nothing.
# The function now logs the reason and returns 1, and names an exhausted GitHub
# API rate limit explicitly.
#
# Strategy: `curl` is a PATH shim that prints a canned body and then the HTTP
# status, in the same shape `curl -w $'\n%{http_code}'` produces. Nothing here
# touches the network (ADR-0004). Assertions are plain bash, so the file runs
# under bats-core alone, without the bats-support/bats-assert bundle that the
# test-tools image bakes at /usr/lib/bats.

load "${BATS_TEST_DIRNAME}/../helper/common"

setup() {
    setup_test_env
    export LOG_LEVEL="ERROR"
    export LOG_COLOR="false"

    STUB_BIN="${INIT_UBUNTU_TEST_SCRATCH}/bin"
    mkdir -p "${STUB_BIN}"
    export PATH="${STUB_BIN}:${PATH}"

    VERSION=""
}

teardown() {
    teardown_test_env
}

# _curl_stub <body> <http-code>
_curl_stub() {
    printf '#!/usr/bin/env bash\nprintf "%%s\\n%%s" %q "%s"\n' "$1" "$2" > "${STUB_BIN}/curl"
    chmod +x "${STUB_BIN}/curl"
}

@test "a rate-limited lookup names the limit and returns 1 instead of exiting" {
    _curl_stub '{"message":"API rate limit exceeded"}' 403

    run bash -c "source '${LIB_DIR}/general.sh'
        get_github_pkg_latest_version VERSION 'jesseduffield/lazygit' || echo \"rc=\$?\"
        echo \"after=\${VERSION}\""

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"rate limit reached"* ]]
    [[ "${output}" == *"rc=1"* ]]
    [[ "${output}" == *"after="* ]]
}

@test "a 200 answer still fills the caller's variable and returns 0" {
    _curl_stub '{"tag_name":"v1.4.2"}' 200

    run bash -c "source '${LIB_DIR}/general.sh'
        get_github_pkg_latest_version VERSION 'jesseduffield/lazygit' || echo \"rc=\$?\"
        echo \"after=\${VERSION}\""

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"after=1.4.2"* ]]
    [[ "${output}" != *"rc="* ]]
}

@test "a non-200 answer reports the status and returns 1" {
    _curl_stub '{"message":"Not Found"}' 404

    run bash -c "source '${LIB_DIR}/general.sh'
        get_github_pkg_latest_version VERSION 'jesseduffield/does-not-exist' || echo \"rc=\$?\"
        echo after"

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"HTTP 404"* ]]
    [[ "${output}" == *"rc=1"* ]]
    [[ "${output}" == *"after"* ]]
}

@test "an invalid repository name returns 1 instead of exiting" {
    run bash -c "source '${LIB_DIR}/general.sh'
        get_github_pkg_latest_version VERSION 'lazygit' || echo \"rc=\$?\"
        echo after"

    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Invalid GitHub repository format"* ]]
    [[ "${output}" == *"rc=1"* ]]
    [[ "${output}" == *"after"* ]]
}
