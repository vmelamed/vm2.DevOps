#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Tests for scripts/bash/lib/_git.gh.sh: GitHub naming rules, the repo state, get_repo_state, and the transient-failure
# predicate for 'gh' (on its own, and as execute_with_retry's --classify).
#
# No test calls GitHub: get_repo_state runs either with full_info=false, or against a fake 'gh' on the PATH (see
# _fake_gh). Repositories are throw-away 'git init's under $BATS_TEST_TMPDIR, except for a few read-only checks
# against the actual vm2.DevOps repository.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'
load '../helpers/clone_repo'

# ShellCheck can't see that '../helpers/setup' transplants these into this file's scope at load
# time. '-g' is required (see feedback_bats_declare_g_readonly memory for the root cause).
declare -gx lib_dir
declare -gx failure
declare -gx negative
declare -gx err_unsafe_argument
declare -gx err_invalid_arguments
declare -gx err_invalid_nameref
declare -gx err_argument_value
declare -gx err_argument_type
declare -gx err_not_directory
declare -gx err_root_not_repo_name
declare -gx err_logic_error
declare -gx err_tool_error
declare -gx err_not_found
declare -gx err_access_denied
declare -gx err_tool_unauthenticated
declare -gx err_invalid_branch
declare -gx err_invalid_repo
declare -gx err_invalid_repo_name

setup() {
    _repo_root="$(cd "$lib_dir/../../.." && pwd)"
    # Hermetic git: ignore the developer's ~/.gitconfig. E.g. a 'url.git@github.com:.insteadOf https://github.com/'
    # rule makes 'git remote get-url' return SSH URLs for HTTPS remotes, which once hid an HTTPS-only bug in
    # get_repo_state (the '.git' suffix was stripped for SSH only) -- the tests passed locally for the wrong reason.
    export GIT_CONFIG_GLOBAL=/dev/null
}

# --- is_valid_gh_repo_owner / is_valid_gh_repo_name / is_valid_gh_repo_description --------------

@test "is_valid_gh_repo_owner: accepts a valid owner, rejects an empty or invalid one" {
    run is_valid_gh_repo_owner ""
    assert_failure 4
    run is_valid_gh_repo_owner "vmelamed"
    assert_success
    run is_valid_gh_repo_owner "-leading-hyphen"
    assert_failure 4
}

@test "is_gh_repo_owner: 1 to 39 ASCII letters, digits, or hyphens, starting and ending with a letter or a digit" {
    local _owner
    for _owner in a 7 ab a-b "$(printf 'a%.0s' {1..39})"; do
        is_gh_repo_owner "$_owner" || fail "expected '$_owner' to be a valid owner"
    done
    for _owner in "" - a- -a a_b a.b "$(printf 'a%.0s' {1..40})" ä; do
        ! is_gh_repo_owner "$_owner" || fail "expected '$_owner' to be an invalid owner"
    done
}

@test "is_valid_gh_repo_owner: bug-exits with the wrong argument count" {
    run is_valid_gh_repo_owner
    assert_failure "$err_invalid_arguments"
}

@test "is_valid_gh_repo_name: rejects empty, rejects .git suffix, accepts a valid name" {
    run is_valid_gh_repo_name ""
    assert_failure "$err_invalid_repo_name"
    run is_valid_gh_repo_name "vm2.DevOps.git"
    assert_failure "$err_invalid_repo_name"
    run is_valid_gh_repo_name "vm2.DevOps"
    assert_success
}

@test "is_gh_repo_name: starts with an ASCII letter or digit, then up to 99 letters, digits, '.', '_', or '-'" {
    local _name
    for _name in a 2fa-tools vm2.DevOps a_b-c.d "$(printf 'a%.0s' {1..100})"; do
        is_gh_repo_name "$_name" || fail "expected '$_name' to be a valid repository name"
    done
    for _name in "" vm2.DevOps.git "a b" "$(printf 'a%.0s' {1..101})" ä; do
        ! is_gh_repo_name "$_name" || fail "expected '$_name' to be an invalid repository name"
    done
}

@test "is_valid_gh_repo_description: enforces the 3-350 character range" {
    run is_valid_gh_repo_description "ab"
    assert_failure 4
    run is_valid_gh_repo_description "A valid description"
    assert_success
    run is_valid_gh_repo_description "$(printf 'a%.0s' {1..351})"
    assert_failure 4
}

# --- initialize_repo_state -----------------------------------------------------------------------

@test "initialize_repo_state: populates every predefined key with an empty string" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; for k in \"\${!state[@]}\"; do echo \"\$k=[\${state[\$k]}]\"; done | sort"
    assert_success
    assert_line "name=[]"
    assert_line "owner=[]"
    assert_line "full_name=[]"
    assert_line "repo_id=[]"
    assert_line "default_branch=[]"
    assert_line "root=[]"
    assert_line "url=[]"
}

@test "initialize_repo_state: bug-exits on a non-associative-array argument" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -a arr=(); initialize_repo_state arr"
    assert_failure "$err_invalid_nameref"
}

# --- get_repo_state (local git only, full_info=false to avoid network calls) --------------------

@test "get_repo_state: populates local fields for the real vm2.DevOps repo, without calling the GitHub API" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$_repo_root' state false; echo \"root=[\${state[root]}]\"; echo \"owner=[\${state[owner]}]\"; echo \"name=[\${state[name]}]\"; echo \"repo_id=[\${state[repo_id]}]\""
    assert_success
    assert_output --partial "root=[$_repo_root]"
    assert_output --partial "name=[vm2.DevOps]"
    assert_output --partial "repo_id=[]"
}

@test "get_repo_state: bug-exits on a non-existent directory" {
    # NOTE: 'state' must be a real pre-declared associative array, or a second bug (arg-2
    # nameref) accumulates alongside the intended arg-1 directory bug, and exit_if_has_bugs
    # reports the LAST one recorded (err_invalid_nameref), not this test's intended
    # err_not_directory.
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '/definitely/not/a/real/path' state false"
    assert_failure "$err_not_directory"
}

@test "get_repo_state: bug-exits with the wrong argument count" {
    run get_repo_state "$_repo_root"
    assert_failure "$err_invalid_arguments"
}

# --- get_repo_state: the repository-identity convention (directory name == GitHub repository name) --
# Each test builds a throw-away local repo under $BATS_TEST_TMPDIR -- 'git init' plus an 'origin' URL is all
# get_repo_state needs with full_info=false (no commits, no network).

# Creates the directory $1 under $BATS_TEST_TMPDIR as a git working tree, with the remote 'origin' set to $2 if given.
_make_repo() {
    # shellcheck disable=SC2154 # BATS_TEST_TMPDIR is set by bats for each test at run time
    local _dir="$BATS_TEST_TMPDIR/$1"
    mkdir -p "$_dir"
    git -C "$_dir" init -q
    [[ -z ${2:-} ]] || git -C "$_dir" remote add origin "$2"
    echo "$_dir"
}

# Runs get_repo_state on $1 (full_info=false) and prints its exit code and the resolved repository name, owner, and
# full name.
_run_get_repo_state() {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$1' state false; echo \"rc=[\$?] name=[\${state[name]}] owner=[\${state[owner]}] full_name=[\${state[full_name]}]\""
}

@test "get_repo_state: succeeds when the directory name matches the GitHub repository name (HTTPS URL with .git)" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample.git)"
    assert_success
    assert_output --partial "rc=[0] name=[vm2.Sample]"
}

@test "get_repo_state: succeeds when the directory name matches the GitHub repository name (HTTPS URL without .git)" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample)"
    assert_success
    assert_output --partial "rc=[0] name=[vm2.Sample]"
}

@test "get_repo_state: succeeds when the directory name matches the GitHub repository name (SSH URL)" {
    _run_get_repo_state "$(_make_repo vm2.Sample git@github.com:vmelamed/vm2.Sample.git)"
    assert_success
    assert_output --partial "rc=[0] name=[vm2.Sample]"
}

@test "get_repo_state: returns err_root_not_repo_name and reports an error when the names differ" {
    _run_get_repo_state "$(_make_repo vm2.Renamed https://github.com/vmelamed/vm2.Sample.git)"
    assert_output --partial "rc=[$err_root_not_repo_name] name=[vm2.Sample]"
    assert_output --partial "The root directory name 'vm2.Renamed' does not match the repository name 'vm2.Sample'"
}

@test "get_repo_state: compares the names case-sensitively (the convention says 'including case')" {
    _run_get_repo_state "$(_make_repo vm2.sample https://github.com/vmelamed/vm2.Sample.git)"
    assert_output --partial "rc=[$err_root_not_repo_name] name=[vm2.Sample]"
}

@test "get_repo_state: succeeds with an empty name for a repo without a remote (e.g. before setup-repo.sh)" {
    _run_get_repo_state "$(_make_repo vm2.NoRemote)"
    assert_success
    assert_output --partial "rc=[0] name=[]"
}

# --- has_local_repo / has_remote_repo / has_github_remote ---------------------------------------

@test "has_local_repo / has_remote_repo: true for the real vm2.DevOps repo state" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$_repo_root' state false; has_local_repo state"
    assert_success
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$_repo_root' state false; has_remote_repo state"
    assert_success
}

@test "has_local_repo: false for a freshly-initialized (empty) repo state" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; has_local_repo state"
    assert_failure "$failure"
}

@test "has_remote_repo: false for a local repository without a remote (regression: tested the root, not the URL)" {
    local _repo
    _repo="$(_make_repo vm2.NoRemote)"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$_repo' state false; has_local_repo state && ! has_remote_repo state"
    assert_success
}

@test "get_repo_state: records the origin URL" {
    local _repo
    _repo="$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample.git)"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$_repo' state false; echo \"url=[\${state[url]}]\""
    assert_success
    assert_output "url=[https://github.com/vmelamed/vm2.Sample.git]"
}

# Runs get_repo_state (full_info=false) on a repo vm2.Sample with the origin $1 and prints the recorded URL and name.
_run_get_repo_state_url() {
    local _repo
    _repo="$(_make_repo vm2.Sample "$1")"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$_repo' state false; echo \"rc=[\$?] url=[\${state[url]}] name=[\${state[name]}]\""
}

@test "get_repo_state: never records the credentials of an HTTPS URL (user and password)" {
    _run_get_repo_state_url https://user:s3cr3t@github.com/vmelamed/vm2.Sample.git
    assert_success
    assert_output "rc=[0] url=[https://github.com/vmelamed/vm2.Sample.git] name=[vm2.Sample]"
    refute_output --partial "s3cr3t"
}

@test "get_repo_state: never records the credentials of an HTTPS URL (a token as the user name)" {
    _run_get_repo_state_url https://ghp_FAKEtoken0123456789@github.com/vmelamed/vm2.Sample
    assert_success
    assert_output "rc=[0] url=[https://github.com/vmelamed/vm2.Sample] name=[vm2.Sample]"
}

@test "get_repo_state: keeps the user of an ssh:// URL -- it is the login, not a secret" {
    _run_get_repo_state_url ssh://git@ssh.github.com:443/vmelamed/vm2.Sample.git
    assert_success
    assert_output "rc=[0] url=[ssh://git@ssh.github.com:443/vmelamed/vm2.Sample.git] name=[vm2.Sample]"
}

@test "get_repo_state: keeps the user of an scp-like SSH URL" {
    _run_get_repo_state_url git@github.com:vmelamed/vm2.Sample.git
    assert_success
    assert_output "rc=[0] url=[git@github.com:vmelamed/vm2.Sample.git] name=[vm2.Sample]"
}

@test "print_repo_state: does not print the credentials of the origin URL" {
    local _repo
    _repo="$(_make_repo vm2.Sample https://user:s3cr3t@github.com/vmelamed/vm2.Sample.git)"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$_repo' state false; print_repo_state state"
    assert_success
    assert_output --partial "url: https://github.com/vmelamed/vm2.Sample.git"
    refute_output --partial "s3cr3t"
}

@test "has_github_remote: false without full repo-id info (full_info=false never populates it)" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$_repo_root' state false; has_github_remote state"
    assert_failure "$failure"
}

# --- read_repo_state / print_repo_state ----------------------------------------------------------

@test "read_repo_state: deserializes key=value lines into the repo state" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); read_repo_state state < <(printf 'owner=acme\nname=widget\n'); echo \"owner=[\${state[owner]}] name=[\${state[name]}]\""
    assert_success
    assert_output "owner=[acme] name=[widget]"
}

@test "print_repo_state: prints every predefined key" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; state[owner]=acme; print_repo_state state"
    assert_success
    assert_output --partial "owner: acme"
    assert_output --partial "root:"
}

@test "print_repo_state: bug-exits with the wrong argument count (regression: was missing exit_if_has_bugs)" {
    run print_repo_state
    assert_failure "$err_invalid_arguments"
    run print_repo_state a b
    assert_failure "$err_invalid_nameref"
}

# --- gh_failure: the predicate on its own ------------------------------------------------------------------
# $1 = exit code, $2 = the command's stdout, $3 = its stderr. Prints "transient" or "persistent".
_is_transient_gh() {
    printf '%s' "$2" > "$BATS_TEST_TMPDIR/out"
    printf '%s\n' "$3" > "$BATS_TEST_TMPDIR/err"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 gh_failure $1 '$BATS_TEST_TMPDIR/out' '$BATS_TEST_TMPDIR/err' && echo transient || echo persistent"
}

@test "gh_failure: bug-exits with the wrong argument count, or on an exit code that is not a failure" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; gh_failure 1 '$BATS_TEST_TMPDIR'"
    assert_failure
    assert_output --partial "gh_failure() requires 3 arguments"
    : > "$BATS_TEST_TMPDIR/f"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; gh_failure 0 '$BATS_TEST_TMPDIR/f' '$BATS_TEST_TMPDIR/f'"
    assert_failure
    assert_output --partial "gh_failure()"
}

# $1 = exit code, $2 = the command's stdout, $3 = its stderr. Prints "code=<the classifier's return value>".
_classify_gh() {
    printf '%s' "$2" > "$BATS_TEST_TMPDIR/out"
    printf '%s\n' "$3" > "$BATS_TEST_TMPDIR/err"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 gh_failure $1 '$BATS_TEST_TMPDIR/out' '$BATS_TEST_TMPDIR/err'; echo \"code=\$?\""
}

@test "gh_failure: an HTTP 401, 403, or 404 (JSON body or message) returns the code a caller can branch on" {
    _classify_gh 1 '{"message":"Bad credentials","status":"401"}' 'gh: Bad credentials (HTTP 401)'
    assert_output "code=$err_tool_unauthenticated"
    _classify_gh 1 '{"message":"Resource not accessible by integration","status":"403"}' 'gh: Resource not accessible by integration (HTTP 403)'
    assert_output "code=$err_access_denied"
    _classify_gh 1 '{"message":"Not Found","status":"404"}' 'gh: Not Found (HTTP 404)'
    assert_output "code=$err_not_found"
    _classify_gh 1 '' 'gh: Not Found (HTTP 404)'                         # a plain 'gh' command: the status is in the message
    assert_output "code=$err_not_found"
    _classify_gh 1 '' 'HTTP 403: Resource not accessible by integration'
    assert_output "code=$err_access_denied"
}

@test "gh_failure: any other persistent failure, 501 included, returns err_tool_error" {
    _classify_gh 1 '{"message":"Validation Failed","status":"422"}' 'gh: Validation Failed (HTTP 422)'
    assert_output "code=$err_tool_error"
    _classify_gh 1 '{"message":"Not Implemented","status":"501"}' 'gh: Not Implemented (HTTP 501)'
    assert_output "code=$err_tool_error"
    _classify_gh 1 '' 'unknown command "frobnicate" for "gh"'
    assert_output "code=$err_tool_error"
}

@test "gh_failure: a transient failure returns 0" {
    _classify_gh 1 '{"message":"Service Unavailable","status":"503"}' 'gh: Service Unavailable (HTTP 503)'
    assert_output "code=0"
    _classify_gh 1 '' 'error connecting to api.github.com: network is unreachable'
    assert_output "code=0"
}

@test "gh_failure: a JSON body's HTTP status decides: 425, 429, and 5xx are transient, anything else is not" {
    local _status
    for _status in 425 429 500 502 503 504; do
        _is_transient_gh 1 "{\"message\":\"x\",\"status\":\"$_status\"}" 'gh: x'
        assert_output "transient"
    done
    for _status in 400 401 403 404 422; do
        _is_transient_gh 1 "{\"message\":\"x\",\"status\":\"$_status\"}" 'gh: timeout'   # the status wins over stderr
        assert_output "persistent"
    done
}

@test "gh_failure: without a JSON body, an HTTP 5xx, 425, or 429 in stderr is transient, a 4xx is not" {
    _is_transient_gh 1 '' 'gh: Bad Gateway (HTTP 502)'
    assert_output "transient"
    _is_transient_gh 1 '' 'gh: Too Many Requests (HTTP 429)'
    assert_output "transient"
    _is_transient_gh 1 '' 'gh: Not Found (HTTP 404)'
    assert_output "persistent"
}

@test "gh_failure: a number like 500 elsewhere in stderr (a run ID) is not taken for an HTTP status" {
    _is_transient_gh 1 '' 'gh: Not Found (HTTP 404): https://api.github.com/repos/o/n/actions/runs/15004291234/artifacts'
    assert_output "persistent"
}

@test "gh_failure: messages about a rate limit, a timeout, the connection, the network, or DNS are transient" {
    local _message
    for _message in 'API rate limit exceeded' 'i/o timeout' 'connection refused' 'network is unreachable' \
                    'dns lookup failed' 'server error' 'service temporarily unavailable' 'please try again'; do
        _is_transient_gh 1 '' "gh: $_message"
        assert_output "transient"
    done
}

@test "gh_failure: an authentication failure is not transient" {
    _is_transient_gh 4 '' 'gh: authentication required: run gh auth login'
    assert_output "persistent"
}

@test "gh_failure: stdout that is not a JSON object (plain text, an array) falls back to stderr, silently" {
    _is_transient_gh 1 'not json' 'gh: network is unreachable'
    assert_output "transient"
    _is_transient_gh 1 '[{"id":1}]' 'gh: Not Found (HTTP 404)'
    assert_output "persistent"
    refute_output --partial "jq:"
}

# --- execute_with_retry --classify gh_failure, against a scripted fake 'gh' ----------------------------
# The fake logs every call's arguments to $BATS_TEST_TMPDIR/gh.log and plays one scripted response per call: for the
# N-th call, the exit code, stdout, and stderr come from the files $BATS_TEST_TMPDIR/gh.N.{rc,out,err} (missing files:
# exit 0, no output). The delay is 0, so a retry costs no time.

_scripted_gh() {
    local _bin="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$_bin"
    cat > "$_bin/gh" <<EOF
#!/usr/bin/env bash
_dir='$BATS_TEST_TMPDIR'
echo "\$*" >> "\$_dir/gh.log"
_n=\$(wc -l < "\$_dir/gh.log")
[[ -f "\$_dir/gh.\$_n.out" ]] && cat "\$_dir/gh.\$_n.out"
[[ -f "\$_dir/gh.\$_n.err" ]] && cat "\$_dir/gh.\$_n.err" >&2
exit "\$(cat "\$_dir/gh.\$_n.rc" 2>/dev/null || echo 0)"
EOF
    chmod +x "$_bin/gh"
    echo "$_bin"
}

# $1 = the call number, $2 = its exit code, $3 = its stdout, $4 = its stderr
_gh_response() {
    echo "$2" > "$BATS_TEST_TMPDIR/gh.$1.rc"
    printf '%s' "$3" > "$BATS_TEST_TMPDIR/gh.$1.out"
    printf '%s\n' "$4" > "$BATS_TEST_TMPDIR/gh.$1.err"
}

# Runs $1 (bash code) with the scripted 'gh' first on the PATH, then prints the exit code, the error count, and the
# number of 'gh' calls.
_run_scripted_gh() {
    local _bin
    _bin="$(_scripted_gh)"
    run bash -c "export PATH='$_bin':\"\$PATH\"; source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 $1; _rc=\$?
                 echo \"rc=[\$_rc] errors=[\$(get_errors)] calls=[\$(cat '$BATS_TEST_TMPDIR/gh.log' 2>/dev/null | wc -l)]\""
}

@test "execute_with_retry, gh: in a dry run, a --query runs, so the caller gets real data" {
    _gh_response 1 0 'real-data' ''
    _run_scripted_gh "set_dry_run; x=\$(execute_with_retry --delay 0 --query --classify gh_failure gh repo view); echo \"captured=[\$x]\""
    assert_output --partial "captured=[real-data]"
    assert_output --partial "calls=[1]"
}

@test "execute_with_retry, gh: in a dry run, a command that is not a --query is only printed, quoted with %q" {
    _run_scripted_gh "set_dry_run; execute_with_retry --delay 0 --classify gh_failure gh repo create 'my repo' --public"
    assert_output --partial 'dry-run$ gh repo create my\ repo --public'
    assert_output --partial "rc=[0] errors=[0] calls=[0]"
}

@test "execute_with_retry, gh: --quiet discards the command's stdout, not its stderr" {
    _gh_response 1 0 'to-stdout' 'to-stderr'
    _run_scripted_gh "execute_with_retry --delay 0 --quiet --classify gh_failure gh repo view"
    refute_output --partial "to-stdout"
    assert_output --partial "to-stderr"
    assert_output --partial "rc=[0]"
}

@test "execute_with_retry, gh: takes the switches in any order, and passes everything after them to gh unchanged" {
    _run_scripted_gh "set_dry_run; execute_with_retry --delay 0 --quiet --query --classify gh_failure gh repo view --json name; execute_with_retry --delay 0 --query --quiet --classify gh_failure gh pr list"
    assert_output --partial "calls=[2]"
    run cat "$BATS_TEST_TMPDIR/gh.log"
    assert_output $'repo view --json name\npr list'
}

@test "execute_with_retry, gh: retries a transient failure (HTTP 503), and succeeds" {
    _gh_response 1 1 '' 'gh: Service Unavailable (HTTP 503)'
    _gh_response 2 0 'ok' ''
    _run_scripted_gh "execute_with_retry --delay 0 --classify gh_failure gh repo view"
    assert_output --partial "Transient command failure after attempt 1/3 (1). Retrying in 0s:"
    assert_output --partial "rc=[0] errors=[0] calls=[2]"
}

@test "execute_with_retry, gh: returns err_tool_error after exhausting the attempts, without reporting an error" {
    _gh_response 1 1 '' 'gh: Service Unavailable (HTTP 503)'
    _gh_response 2 1 '' 'gh: Service Unavailable (HTTP 503)'
    _run_scripted_gh "execute_with_retry --attempts 2 --delay 0 --classify gh_failure gh repo view"
    refute_output --partial "ERROR"
    assert_output --partial "rc=[$err_tool_error] errors=[0] calls=[2]"
}

@test "execute_with_retry, gh: does not retry a non-transient failure (HTTP 404); returns err_not_found, without an error" {
    _gh_response 1 1 '' 'gh: Not Found (HTTP 404)'
    _run_scripted_gh "execute_with_retry --delay 0 --classify gh_failure gh run view 42"
    assert_output --partial "gh: Not Found (HTTP 404)"
    refute_output --partial "ERROR"
    assert_output --partial "rc=[$err_not_found] errors=[0] calls=[1]"
}

@test "execute_with_retry, gh: a number like 500 inside a non-transient message (a run ID) is not mistaken for HTTP 500" {
    _gh_response 1 1 '' 'gh: Not Found (HTTP 404): https://api.github.com/repos/o/n/actions/runs/15004291234/artifacts'
    _run_scripted_gh "execute_with_retry --delay 0 --classify gh_failure gh run download 15004291234"
    assert_output --partial "calls=[1]"
}

@test "execute_with_retry, gh api: calls 'gh api' with the route and its arguments" {
    _gh_response 1 0 '42' ''
    _run_scripted_gh "x=\$(execute_with_retry --delay 0 --query --classify gh_failure gh api repos/acme/x --jq .id); echo \"captured=[\$x]\""
    assert_output --partial "captured=[42]"
    run cat "$BATS_TEST_TMPDIR/gh.log"
    assert_output "api repos/acme/x --jq .id"
}

@test "execute_with_retry, gh api: in a dry run, a request that is not a --query is only printed" {
    _run_scripted_gh "set_dry_run; execute_with_retry --delay 0 --classify gh_failure gh api -X PATCH repos/acme/x -F delete_branch_on_merge=true"
    assert_output --partial 'dry-run$ gh api -X PATCH repos/acme/x -F delete_branch_on_merge=true'
    assert_output --partial "rc=[0] errors=[0] calls=[0]"
}

@test "execute_with_retry, gh api: retries on a transient JSON status (503), and succeeds" {
    _gh_response 1 1 '{"message":"Service Unavailable","status":"503"}' 'gh: Service Unavailable (HTTP 503)'
    _gh_response 2 0 '{"id":42}' ''
    _run_scripted_gh "execute_with_retry --delay 0 --query --classify gh_failure gh api repos/acme/x"
    assert_output --partial '{"id":42}'
    assert_output --partial "rc=[0] errors=[0] calls=[2]"
}

@test "execute_with_retry, gh api: does not retry a non-transient JSON status (404); returns err_not_found, without an error" {
    _gh_response 1 1 '{"message":"Not Found","status":"404"}' 'gh: Not Found (HTTP 404)'
    _run_scripted_gh "execute_with_retry --delay 0 --query --classify gh_failure gh api repos/acme/x/contents/benchmarks"
    refute_output --partial "ERROR"
    assert_output --partial "rc=[$err_not_found] errors=[0] calls=[1]"
}

@test "execute_with_retry, gh api: the JSON status decides, not numbers in stderr" {
    # the JSON body says 404 (not transient); a stderr that mentions '500' (e.g. in a URL) must not make it a retry
    _gh_response 1 1 '{"message":"Not Found","status":"404"}' 'gh: Not Found (HTTP 404): repos/o/n/actions/runs/15004291234'
    _run_scripted_gh "execute_with_retry --delay 0 --query --classify gh_failure gh api repos/o/n/actions/runs/15004291234"
    assert_output --partial "calls=[1]"
}

@test "execute_with_retry, gh api: without a JSON body, a network error in stderr is retried" {
    _gh_response 1 1 'not json' 'error connecting to api.github.com: network is unreachable'
    _gh_response 2 0 '{"id":42}' ''
    _run_scripted_gh "execute_with_retry --delay 0 --query --classify gh_failure gh api repos/acme/x"
    assert_output --partial "rc=[0] errors=[0] calls=[2]"
}


# --- get_repo_state: the forms of a GitHub remote URL ----------------------------------------------------------------
# Only owner and name matter: everything before 'github.com' and the optional port, '.git', and trailing '/' are
# accepted. An origin that is not GitHub is not an error: get_repo_state succeeds with the GitHub fields empty.

@test "get_repo_state: accepts an SSH URL without .git" {
    _run_get_repo_state "$(_make_repo vm2.Sample git@github.com:vmelamed/vm2.Sample)"
    assert_success
    assert_output "rc=[0] name=[vm2.Sample] owner=[vmelamed] full_name=[vmelamed/vm2.Sample]"
}

@test "get_repo_state: accepts an ssh:// URL with a port (GitHub's SSH over the HTTPS port)" {
    _run_get_repo_state "$(_make_repo vm2.Sample ssh://git@ssh.github.com:443/vmelamed/vm2.Sample.git)"
    assert_success
    assert_output "rc=[0] name=[vm2.Sample] owner=[vmelamed] full_name=[vmelamed/vm2.Sample]"
}

@test "get_repo_state: accepts an HTTPS URL with a user name" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://someone@github.com/vmelamed/vm2.Sample.git)"
    assert_success
    assert_output "rc=[0] name=[vm2.Sample] owner=[vmelamed] full_name=[vmelamed/vm2.Sample]"
}

@test "get_repo_state: accepts an HTTPS URL with a trailing slash" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample/)"
    assert_success
    assert_output "rc=[0] name=[vm2.Sample] owner=[vmelamed] full_name=[vmelamed/vm2.Sample]"
}

@test "get_repo_state: accepts the longest repository name (100 characters) followed by .git (regression)" {
    # The name pattern stops at 100 characters, so only the explicit '(\.git)?' in the URL regex can take the suffix.
    local _name
    _name="r$(printf 'x%.0s' {1..99})"
    _run_get_repo_state "$(_make_repo "$_name" "https://github.com/vmelamed/$_name.git")"
    assert_success
    assert_output "rc=[0] name=[$_name] owner=[vmelamed] full_name=[vmelamed/$_name]"
}

@test "get_repo_state: strips .git from the name when the name pattern swallows it" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample.git)"
    assert_success
    assert_output "rc=[0] name=[vm2.Sample] owner=[vmelamed] full_name=[vmelamed/vm2.Sample]"
}

@test "get_repo_state: treats a host other than GitHub as 'not GitHub', not as an error" {
    _run_get_repo_state "$(_make_repo vm2.Sample git@gitlab.com:vmelamed/vm2.Sample.git)"
    assert_success
    assert_output "rc=[0] name=[] owner=[] full_name=[]"
}

@test "get_repo_state: treats a host that merely ends in github.com as 'not GitHub'" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://notgithub.com/vmelamed/vm2.Sample.git)"
    assert_success
    assert_output "rc=[0] name=[] owner=[] full_name=[]"
}

@test "get_repo_state: treats a URL with an extra path segment as 'not GitHub'" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample/tree)"
    assert_success
    assert_output "rc=[0] name=[] owner=[] full_name=[]"
}

@test "get_repo_state: treats a URL with github.com in its path as 'not GitHub' (regression: a mirror matched)" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://mirror.example/github.com/vmelamed/vm2.Sample.git)"
    assert_success
    assert_output "rc=[0] name=[] owner=[] full_name=[]"
}

@test "get_repo_state: treats a local path remote with a github.com directory as 'not GitHub'" {
    _run_get_repo_state "$(_make_repo vm2.Sample /srv/github.com/vmelamed/vm2.Sample)"
    assert_success
    assert_output "rc=[0] name=[] owner=[] full_name=[]"
}

@test "get_repo_state: treats a host that merely starts with github.com as 'not GitHub'" {
    _run_get_repo_state "$(_make_repo vm2.Sample https://github.com.evil.com/vmelamed/vm2.Sample)"
    assert_success
    assert_output "rc=[0] name=[] owner=[] full_name=[]"
}

@test "get_repo_state: treats github.com/owner/name without a scheme as a relative local path, not GitHub (regression)" {
    # Git reads 'host:path' as the scp-like form only when a ':' comes before the first '/'; otherwise it is a local path.
    _run_get_repo_state "$(_make_repo vm2.Sample github.com/vmelamed/vm2.Sample.git)"
    assert_success
    assert_output "rc=[0] name=[] owner=[] full_name=[]"
}

@test "get_repo_state: treats user@github.com/owner/name without a scheme as a relative local path, not GitHub" {
    _run_get_repo_state "$(_make_repo vm2.Sample git@github.com/vmelamed/vm2.Sample)"
    assert_success
    assert_output "rc=[0] name=[] owner=[] full_name=[]"
}

@test "get_repo_state: accepts the scp-like form without a user (github.com:owner/name)" {
    _run_get_repo_state "$(_make_repo vm2.Sample github.com:vmelamed/vm2.Sample)"
    assert_success
    assert_output "rc=[0] name=[vm2.Sample] owner=[vmelamed] full_name=[vmelamed/vm2.Sample]"
}


# --- get_repo_state: reusing one state variable ------------------------------------------------------------------------

@test "get_repo_state: a reused state starts empty -- nothing from the previous repository survives an early return" {
    local _github _local
    _github="$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample.git)"
    _local="$(_make_repo vm2.NoRemote)"
    # The GitHub fields are set by hand: full_info=false never fetches them.
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        declare -A state=()
        get_repo_state '$_github' state false
        state[repo_id]=42; state[default_branch]=main
        get_repo_state '$_local' state false
        echo \"root=[\${state[root]}] url=[\${state[url]}] name=[\${state[name]}] repo_id=[\${state[repo_id]}] default_branch=[\${state[default_branch]}]\"
        has_github_remote state && echo 'github remote' || echo 'no github remote'"
    assert_success
    assert_line "root=[$_local] url=[] name=[] repo_id=[] default_branch=[]"
    assert_line "no github remote"
}

# --- is_repo_state_initialized ---------------------------------------------------------------------------------------

@test "is_repo_state_initialized: true after initialize_repo_state, also with an extra key" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; is_repo_state_initialized state && state[extra]=x && is_repo_state_initialized state"
    assert_success
}

@test "is_repo_state_initialized: false for an empty array, and for a state with a predefined key missing" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); is_repo_state_initialized state"
    assert_failure "$failure"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; unset 'state[repo_id]'; state[extra]=x; is_repo_state_initialized state"
    assert_failure "$failure"
}

@test "is_repo_state_initialized: tests the keys, not the values (regression: '-v \${state[key]}' tested the values)" {
    # A value that is the name of an existing variable once made the predicate true by accident.
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; state[default_branch]=PATH; is_repo_state_initialized state"
    assert_success
}

@test "is_repo_state_initialized: true for a readonly state -- it only reads the array" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; readonly state; is_repo_state_initialized state"
    assert_success
}

# --- get_gh_repo_state / get_repo_state with full_info=true, against a fake 'gh' ------------------------------------
# The fake replaces 'gh' on the PATH. It prints $2 (the result of the jq query, as GitHub would produce it) and exits
# with $1; with a non-zero exit code, it prints $3 to stderr. A 'Not Found'-like message is not transient, so the retry
# wrapper does not retry (and does not sleep).

_fake_gh() {
    local _bin="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$_bin"
    {
        echo '#!/usr/bin/env bash'
        printf 'printf %%s %q\n' "$2"
        printf 'printf %%s %q >&2\n' "${3:-}"
        printf 'exit %d\n' "$1"
    } > "$_bin/gh"
    chmod +x "$_bin/gh"
    echo "$_bin"
}

# The jq query's output for vmelamed/$1 (default: vm2.Sample), with the owner $2 (default: vmelamed).
_gh_repo_state_output() {
    local _name=${1:-vm2.Sample} _owner=${2:-vmelamed}
    printf 'owner=%s\nname=%s\nfull_name=%s/%s\nrepo_id=123456\ndefault_branch=trunk\n' "$_owner" "$_name" "$_owner" "$_name"
}

# Runs get_repo_state on $2 with full_info=true and the fake 'gh' in the directory $1 first on the PATH.
_run_get_repo_state_full() {
    run bash -c "export PATH='$1':\"\$PATH\"; source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_repo_state '$2' state; echo \"rc=[\$?] full_name=[\${state[full_name]}] repo_id=[\${state[repo_id]}] default_branch=[\${state[default_branch]}] root=[\${state[root]}]\""
}

@test "get_repo_state: full_info fills in the GitHub fields and keeps the local ones" {
    local _repo
    _repo="$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample.git)"
    _run_get_repo_state_full "$(_fake_gh 0 "$(_gh_repo_state_output)")" "$_repo"
    assert_success
    assert_line "rc=[0] full_name=[vmelamed/vm2.Sample] repo_id=[123456] default_branch=[trunk] root=[$_repo]"
}

@test "get_repo_state: full_info reports a repository that GitHub knows under another name (renamed or transferred)" {
    # GitHub follows the redirect of a renamed repository and returns its new name.
    local _repo
    _repo="$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample.git)"
    _run_get_repo_state_full "$(_fake_gh 0 "$(_gh_repo_state_output vm2.Renamed)")" "$_repo"
    assert_output --partial "rc=[$err_logic_error]"
    assert_output --partial "do not match the properties on GitHub"
}

@test "get_repo_state: full_info reports an owner whose case differs from GitHub's" {
    # GitHub resolves names case-insensitively, but returns them in their canonical case.
    local _repo
    _repo="$(_make_repo vm2.Sample https://github.com/VMelamed/vm2.Sample.git)"
    _run_get_repo_state_full "$(_fake_gh 0 "$(_gh_repo_state_output)")" "$_repo"
    assert_output --partial "rc=[$err_logic_error]"
}

@test "get_repo_state: full_info fails with err_tool_error when the GitHub API call fails, and leaves the GitHub fields empty" {
    local _repo
    _repo="$(_make_repo vm2.Sample https://github.com/vmelamed/vm2.Sample.git)"
    _run_get_repo_state_full "$(_fake_gh 1 '' 'gh: Not Found (HTTP 404)')" "$_repo"
    assert_output --partial "rc=[$err_tool_error] full_name=[vmelamed/vm2.Sample] repo_id=[] default_branch=[]"
}

@test "get_gh_repo_state: ignores an empty API result, e.g. a dry run (regression: assigned the empty key '')" {
    run bash -c "export PATH='$(_fake_gh 0 '')':\"\$PATH\"; source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; get_gh_repo_state vmelamed/vm2.Sample state; echo \"rc=[\$?] repo_id=[\${state[repo_id]}]\""
    assert_success
    assert_line "rc=[0] repo_id=[]"
}

@test "get_gh_repo_state: bug-exits on a state that is not initialized" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); get_gh_repo_state vmelamed/vm2.Sample state"
    assert_failure "$err_invalid_nameref"
}

@test "get_gh_repo_state: bug-exits on a readonly state" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A state=(); initialize_repo_state state; readonly state; get_gh_repo_state vmelamed/vm2.Sample state"
    assert_failure "$err_invalid_nameref"
    assert_output --partial "requires argument 2 to name an initialized, writable associative array"
}

# --- get_gh_repo_property --------------------------------------------------------------------------------------------

@test "get_gh_repo_property: prints the property's value from the API" {
    run bash -c "export PATH='$(_fake_gh 0 trunk)':\"\$PATH\"; source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; get_gh_repo_property vmelamed/vm2.Sample default_branch"
    assert_success
    assert_output "trunk"
}

@test "get_gh_repo_property: fails with err_tool_error when the API call fails (regression: _rc was not declared)" {
    run bash -c "export PATH='$(_fake_gh 1 '' 'gh: Not Found (HTTP 404)')':\"\$PATH\"; set -u; source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; get_gh_repo_property vmelamed/vm2.Sample default_branch"
    assert_failure "$err_tool_error"
}

@test "get_gh_repo_property: bug-exits on an invalid full name or property name" {
    run get_gh_repo_property not-a-full-name default_branch
    assert_failure "$err_argument_value"
    run get_gh_repo_property vmelamed/vm2.Sample 'x; rm -rf'
    assert_failure "$err_argument_value"
}

# --- is_valid_gh_visibility -----------------------------------------------------------------------

@test "is_valid_gh_visibility: accepts public and private, rejects any other value, capitalized ones included" {
    run is_valid_gh_visibility "public"
    assert_success
    assert_output ""
    run is_valid_gh_visibility "Public"
    assert_failure "$err_argument_value"
    assert_output --partial "Invalid repository visibility 'Public': use one of public,private."
}

# --- is_valid_gh_runner_os ------------------------------------------------------------------------

@test "is_valid_gh_runner_os: accepts a known runner, rejects an unknown one with an 'Invalid runner OS' error" {
    run is_valid_gh_runner_os "ubuntu-latest"
    assert_success
    assert_output ""
    run is_valid_gh_runner_os "not-a-real-runner"
    assert_failure "$err_argument_value"
    assert_output --partial "Invalid runner OS 'not-a-real-runner': use one of ubuntu-latest,"
}

@test "is_valid_gh_runner_os: rejects retired runners and a capitalized label" {
    local runner
    for runner in "ubuntu-20.04" "windows-2019" "Ubuntu-latest"; do
        run is_valid_gh_runner_os "$runner"
        assert_failure "$err_argument_value"
        assert_output --partial "Invalid runner OS '$runner'"
    done
}

# --- is_valid_gh_reason / is_safe_gh_reason ------------------------------------------------------

@test "is_valid_gh_reason: checks only the length: accepts 200 characters, even command-like text" {
    run is_valid_gh_reason "$(printf 'a%.0s' {1..200})"
    assert_success
    run is_valid_gh_reason "--force"
    assert_success
}

@test "is_valid_gh_reason: rejects a reason longer than 200 characters" {
    run is_valid_gh_reason "$(printf 'a%.0s' {1..201})"
    assert_failure "$err_argument_value"
    assert_output --partial "The reason is too long."
}

@test "is_safe_gh_reason: accepts a normal sentence with spaces" {
    run is_safe_gh_reason "Emergency hotfix release"
    assert_success
}

@test "is_safe_gh_reason: rejects a reason that looks like a command or path" {
    run is_safe_gh_reason "--force"
    assert_failure "$err_unsafe_argument"
    run is_safe_gh_reason "/etc/passwd"
    assert_failure "$err_unsafe_argument"
    run is_safe_gh_reason "../secrets"
    assert_failure "$err_unsafe_argument"
}

@test "is_safe_gh_reason: rejects a reason longer than 200 characters" {
    run is_safe_gh_reason "$(printf 'a%.0s' {1..201})"
    assert_failure "$err_argument_value"
}

# --- is_valid_gh_secret_name ----------------------------------------------------------------------

@test "is_valid_gh_secret_name: accepts letters, digits, and underscores not starting with a digit" {
    local name
    for name in "NUGET_API_KEY" "_private" "a1"; do
        run is_valid_gh_secret_name "$name"
        assert_success
        assert_output ""
    done
}

@test "is_valid_gh_secret_name: rejects a leading digit, other characters, and the GITHUB_ prefix in any case" {
    local name
    for name in "1KEY" "MY-KEY" "MY KEY" "GITHUB_TOKEN" "github_token"; do
        run is_valid_gh_secret_name "$name"
        assert_failure "$err_argument_value"
        assert_output --partial "Invalid secret name '$name':"
    done
}

# --- open_pull_request ----------------------------------------------------------------------------

# A fake 'gh' that records its arguments, answers 'pr list' with $1, and 'pr create' with $2; an empty $2 makes it fail.
_fake_gh_pr() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<FAKE
#!/usr/bin/env bash
printf '%s\n' "\$@" >> '$BATS_TEST_TMPDIR/gh.txt'
case "\$2" in
    list   ) echo '$1' ;;
    create ) [[ -n '$2' ]] && echo '$2' || { echo 'no permission' >&2; exit 1; } ;;
esac
FAKE
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

_open_pr() {
    local url='unset' _rc=0
    open_pull_request "$BATS_TEST_TMPDIR" deps/test "the title" "the body" url || _rc=$?
    echo "url=$url"
    return "$_rc"
}

@test "open_pull_request: creates the pull request with the title and the body, and returns its URL" {
    _fake_gh_pr "" "https://github.com/o/r/pull/1"
    run _open_pr
    assert_success
    assert_line "url=https://github.com/o/r/pull/1"
    run cat "$BATS_TEST_TMPDIR/gh.txt"
    assert_line "create"
    assert_line "the title"
    assert_line "the body"
    refute_line "--reviewer"
}

@test "open_pull_request: returns the open pull request of the branch instead of creating another one" {
    _fake_gh_pr "https://github.com/o/r/pull/7" "https://github.com/o/r/pull/8"
    run _open_pr
    assert_success
    assert_line "url=https://github.com/o/r/pull/7"
    run cat "$BATS_TEST_TMPDIR/gh.txt"
    refute_line "create"
}

@test "open_pull_request: fails, and shows why, when 'gh' cannot create the pull request" {
    _fake_gh_pr "" ""
    run _open_pr
    assert_failure "$err_tool_error"
    assert_line --partial "no permission"
    assert_line "url="
}

@test "open_pull_request: a dry run prints the command and creates nothing" {
    _fake_gh_pr "" "https://github.com/o/r/pull/1"
    set_dry_run
    run _open_pr
    assert_success
    assert_output --partial "gh pr create --head deps/test"
    assert_line "url="
    run cat "$BATS_TEST_TMPDIR/gh.txt"
    refute_line "create"
}

@test "open_pull_request: bug-exits with the wrong argument count" {
    run open_pull_request "$BATS_TEST_TMPDIR" deps/test
    assert_failure "$err_invalid_arguments"
}
