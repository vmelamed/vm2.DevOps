#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Characterization tests for scripts/bash/src/diff-shared.functions.sh, as it behaves TODAY.
#
# These files are designed to be 'source'd from diff-shared.sh, after core.sh has already established
# script_name/script_dir/lib_dir as readonly globals. They are exercised the same way as the scripts/bash/lib/*.sh
# characterization tests: each test spawns a fresh, ambient-environment-free ('env -i HOME="$HOME" PATH=...') bash
# subshell that sources core.sh and then the file(s) under test, so every test starts from a pristine, deterministic state.
#
# diff-shared.sh proper (the top-level orchestrator) is not exercised end-to-end here -- it is an interactive tool that
# shells out to real diff/merge tools and prompts the user via 'confirm'/'choose'. Its logic lives almost entirely in the
# functions tested in test_diff_shared_*.bats; the top-level script itself is a thin driver loop over them.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

# ShellCheck can't see that '../helpers/setup' transplants these into this file's scope at load
# time. '-g' is required (see feedback_bats_declare_g_readonly memory for the root cause).
declare -gx lib_dir
declare -gx err_invalid_arguments
declare -gx err_invalid_nameref
declare -gx err_not_directory
declare -gx err_not_file
declare -gx err_not_found
declare -gx err_logic_error
declare -gx err_argument_type
declare -gx positive

# shared_equal/shared_not_equal are defined in diff-shared.functions.sh itself, not core.sh, so ../helpers/setup does not
# transplant them into this outer scope -- only the fresh env -i subshell _ds() spawns per test actually sources that file.
# Assertions against these two outcomes therefore use their literal values (2 and 3, per diff-shared.functions.sh)
# directly.

_src_dir="$(cd "$lib_dir/../src" && pwd)"

# Sources core.sh, then diff-shared.configuration.sh, diff-shared.functions.sh, and diff-shared.summary.sh inside a fresh
# env -i subshell, then runs the caller-supplied bash snippet.
_ds() {
    env -i HOME="$HOME" PATH="/usr/local/bin:/usr/bin:/bin" bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        source '$_src_dir/diff-shared.configuration.sh'
        source '$_src_dir/diff-shared.functions.sh'
        source '$_src_dir/diff-shared.summary.sh'
        diff_only=false     # as diff-shared.args.sh initializes it
        $1
    "
}

_make_ci_repo() {
    local _dir="$1"
    mkdir -p "$_dir/.github/workflows"
    git -C "$_dir" init --quiet --initial-branch=main
    git -C "$_dir" config user.email "test@test.local"
    git -C "$_dir" config user.name "test"
    echo "name: CI" > "$_dir/.github/workflows/ci.yaml"
    git -C "$_dir" add -A
    git -C "$_dir" commit --quiet -m "chore: init"
}

# =====================================================================================
# are_different()
# =====================================================================================

declare -gx BATS_TEST_TMPDIR

@test "are_different: bug-exits with the wrong argument count" {
    # arg1 also fails its own existence check (the file doesn't exist), so err_not_file --
    # not the arity code -- is the "last" bug reported.
    run _ds "are_different '$BATS_TEST_TMPDIR/a'"
    assert_failure "$err_not_file"
}

@test "are_different: bug-exits when either file does not exist" {
    touch "$BATS_TEST_TMPDIR/a.txt"
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/missing.txt' copy false"
    assert_failure "$err_not_file"
}

@test "are_different: bug-exits on an unknown action or a non-boolean hold flag" {
    touch "$BATS_TEST_TMPDIR/a.txt" "$BATS_TEST_TMPDIR/b.txt"
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' 'not an action' false"
    assert_failure "$err_argument_type"
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' copy notabool"
    assert_failure "$err_argument_type"
}

@test "are_different: returns failure (negative) and counts 'identical' for two identical files" {
    echo "same" > "$BATS_TEST_TMPDIR/a.txt"
    echo "same" > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "declare -i summary_identical_count=0 summary_diff_count=0
             are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' copy false
             echo \"RC=\$?\"
             declare -p summary_identical_count summary_diff_count"
    assert_success
    assert_output --partial "RC=1"
    assert_output --partial 'summary_identical_count="1"'
    assert_output --partial 'summary_diff_count="0"'
}

@test "are_different: returns success (positive) and counts 'diff' for two different files" {
    echo "one" > "$BATS_TEST_TMPDIR/a.txt"
    echo "two" > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "declare -i summary_identical_count=0 summary_diff_count=0
             are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' copy false
             echo \"RC=\$?\"
             declare -p summary_identical_count summary_diff_count"
    assert_success
    assert_output --partial "RC=0"
    assert_output --partial 'summary_diff_count="1"'
    assert_output --partial 'summary_identical_count="0"'
}

@test "are_different: returns \$shared_equal when the files differ but their shared blocks match" {
    printf 'private A\n<<<===\nshared 1\nshared 2\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/a.txt"
    printf 'DIFFERENT private A\n<<<===\nshared 1\nshared 2\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' 'copy shared' false"
    assert_failure 2 # $shared_equal
}

@test "are_different: returns \$shared_not_equal when the files differ and their shared blocks also differ" {
    printf 'private A\n<<<===\nshared 1\nshared 2\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/a.txt"
    printf 'private A\n<<<===\nCHANGED shared 1\nshared 2\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' 'copy shared' false"
    assert_failure 3 # $shared_not_equal
}

@test "are_different: works under 'set -u', as in the real script (regression: undeclared _rc on the success path)" {
    printf 'private A\n<<<===\nshared 1\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/a.txt"
    printf 'DIFFERENT private A\n<<<===\nshared 1\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "declare -i summary_shared_identical_count=0
             declare vm2_repos=''
             set -u
             are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' 'copy shared' false"
    assert_failure 2 # $shared_equal
    refute_output --partial "unbound variable"
}

@test "are_different: falls back to plain \$positive and warns when a marker is missing from either file and the action is 'copy shared'" {
    # $positive is 0/success -- are_different()'s normal "different" outcome -- so, like the
    # existing 'returns success (positive)' test above, this asserts success plus an explicit
    # RC echo, not assert_failure.
    printf 'private A\n<<<===\nshared 1\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/a.txt"
    printf 'no markers at all here\n' > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' 'copy shared' false
             echo \"RC=\$?\""
    assert_success
    assert_output --partial "RC=0"
    assert_output --partial "Failed to find a single, well-formed shared-content marker pair"
}

@test "are_different: falls back to plain \$positive silently (no warning) when the action is not about shared blocks" {
    # Almost no file has markers, so for the actions that don't understand shared blocks at all
    # (plain 'copy'/'merge'/'ignore') the warning would otherwise fire on every such file.
    printf 'private A\n<<<===\nshared 1\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/a.txt"
    printf 'no markers at all here\n' > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' copy false
             echo \"RC=\$?\""
    assert_success
    assert_output --partial "RC=0"
    refute_output --partial "WARN"
}

@test "are_different: runs the diff tool only for the actions that ask the user, and never for a held file or with --diff" {
    echo "one" > "$BATS_TEST_TMPDIR/a.txt"
    echo "two" > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "diff_command='echo DIFF_TOOL'
             for diff_only in false true; do
                 for action in \"\${valid_actions[@]}\"; do
                     for hold in false true; do
                         out=\$(are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' \"\$action\" \$hold 2>/dev/null)
                         [[ \$out != *DIFF_TOOL* ]] || echo \"shown: \$action/hold=\$hold/diff_only=\$diff_only\"
                     done
                 done
             done"
    assert_success
    assert_output "shown: merge or copy/hold=false/diff_only=false
shown: ask to merge/hold=false/diff_only=false
shown: ask to copy/hold=false/diff_only=false
shown: ask to copy shared/hold=false/diff_only=false"
}

@test "are_different: compares a held file only as a whole, even when its shared block matches (by design)" {
    printf 'private A\n<<<===\nshared 1\n===>>>\n' > "$BATS_TEST_TMPDIR/a.txt"
    printf 'DIFFERENT private A\n<<<===\nshared 1\n===>>>\n' > "$BATS_TEST_TMPDIR/b.txt"
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' 'copy shared' false"
    assert_failure 2 # $shared_equal: the fixture's shared blocks do match
    run _ds "are_different '$BATS_TEST_TMPDIR/a.txt' '$BATS_TEST_TMPDIR/b.txt' 'copy shared' true"
    assert_success   # $positive: different
    refute_output --partial "marker"
}

# =====================================================================================
# __find_shared_markers() / get_shared_block()
# =====================================================================================

@test "get_shared_block: extracts the content strictly between the marker lines" {
    printf 'private A\n<<<===\nshared 1\nshared 2\n===>>>\nprivate B\n' > "$BATS_TEST_TMPDIR/f.txt"
    run _ds "declare content
             get_shared_block '$BATS_TEST_TMPDIR/f.txt' content
             echo \"RC=\$?\"
             printf '[%s]' \"\$content\""
    assert_success
    assert_output --partial "RC=0"
    assert_output --partial "[shared 1
shared 2]"
}

@test "get_shared_block: ignores trailing descriptive text on the marker lines" {
    printf 'private A\n# <<<=== Beginning of shared content\nshared 1\n# ===>>> End of shared content\nprivate B\n' > "$BATS_TEST_TMPDIR/f.txt"
    run _ds "declare content
             get_shared_block '$BATS_TEST_TMPDIR/f.txt' content
             printf '[%s]' \"\$content\""
    assert_success
    assert_output "[shared 1]"
}

@test "get_shared_block: fails (not a bug) when a marker is missing" {
    printf 'no markers here\n' > "$BATS_TEST_TMPDIR/f.txt"
    run _ds "declare content
             get_shared_block '$BATS_TEST_TMPDIR/f.txt' content
             echo \"RC=\$?\""
    assert_success
    assert_output --partial "RC=1"
}

@test "get_shared_block: fails when there is more than one begin or end marker" {
    printf -- '<<<===\na\n===>>>\n<<<===\nb\n===>>>\n' > "$BATS_TEST_TMPDIR/f.txt"
    run _ds "declare content
             get_shared_block '$BATS_TEST_TMPDIR/f.txt' content
             echo \"RC=\$?\""
    assert_success
    assert_output --partial "RC=1"
}

@test "get_shared_block: bug-exits with the wrong argument count" {
    # arg1's own existence check also fires (the file exists here, so only the arity bug fires).
    touch "$BATS_TEST_TMPDIR/f.txt"
    run _ds "get_shared_block '$BATS_TEST_TMPDIR/f.txt'"
    assert_failure "$err_invalid_arguments"
}

# =====================================================================================
# merge()
# =====================================================================================

@test "merge: bug-exits with the wrong argument count" {
    # arg1 also fails its own existence check (the file doesn't exist), so err_not_file --
    # not the arity code -- is the "last" bug reported.
    run _ds "merge '$BATS_TEST_TMPDIR/a.txt'"
    assert_failure "$err_not_file"
}

@test "merge: returns success and counts 'merged' when the merge command changes the target file" {
    echo "sot content" > "$BATS_TEST_TMPDIR/sot.txt"
    echo "target content" > "$BATS_TEST_TMPDIR/target.txt"
    run _ds "declare -i summary_merged_count=0 summary_not_merged_count=0
             merge_command='cp \"\$REMOTE\" \"\$MERGED\"'
             merge '$BATS_TEST_TMPDIR/sot.txt' '$BATS_TEST_TMPDIR/target.txt'
             echo \"RC=\$?\"
             declare -p summary_merged_count summary_not_merged_count
             cat '$BATS_TEST_TMPDIR/target.txt'"
    assert_success
    assert_output --partial "RC=0"
    assert_output --partial 'summary_merged_count="1"'
    assert_output --partial "sot content"
}

@test "merge: returns failure and counts 'not merged' when the target file is unchanged" {
    echo "sot content" > "$BATS_TEST_TMPDIR/sot.txt"
    echo "target content" > "$BATS_TEST_TMPDIR/target.txt"
    run _ds "declare -i summary_merged_count=0 summary_not_merged_count=0
             merge_command='true'
             merge '$BATS_TEST_TMPDIR/sot.txt' '$BATS_TEST_TMPDIR/target.txt'
             echo \"RC=\$?\"
             declare -p summary_not_merged_count"
    assert_success
    assert_output --partial "RC=1"
    assert_output --partial 'summary_not_merged_count="1"'
}

# =====================================================================================
# copy_file()
# =====================================================================================

@test "copy_file: bug-exits with the wrong argument count" {
    touch "$BATS_TEST_TMPDIR/a.txt"
    run _ds "copy_file '$BATS_TEST_TMPDIR/a.txt'"
    assert_failure "$err_invalid_arguments"
}

@test "copy_file: bug-exits when the source file does not exist" {
    run _ds "copy_file '$BATS_TEST_TMPDIR/missing.txt' '$BATS_TEST_TMPDIR/dest.txt'"
    assert_failure "$err_not_file"
}

@test "copy_file: creates the destination directory and copies the file, counting the copy" {
    echo "content" > "$BATS_TEST_TMPDIR/src.txt"
    run _ds "declare -i summary_copied_count=0
             copy_file '$BATS_TEST_TMPDIR/src.txt' '$BATS_TEST_TMPDIR/newdir/dest.txt'
             declare -p summary_copied_count
             cat '$BATS_TEST_TMPDIR/newdir/dest.txt'"
    assert_success
    assert_output --partial 'summary_copied_count="1"'
    assert_output --partial "content"
}

@test "copy_file: in dry-run mode, prints what it would do and does not touch the filesystem" {
    echo "content" > "$BATS_TEST_TMPDIR/src.txt"
    run _ds "set_dry_run
             copy_file '$BATS_TEST_TMPDIR/src.txt' '$BATS_TEST_TMPDIR/dryrundir/dest.txt'
             [[ -e '$BATS_TEST_TMPDIR/dryrundir' ]] && echo EXISTS || echo NOT-CREATED"
    assert_success
    assert_output --partial "dry-run\$ mkdir -p"
    assert_output --partial "dry-run\$ cp"
    assert_output --partial "NOT-CREATED"
}

# =====================================================================================
# copy_shared_block()
# =====================================================================================

@test "copy_shared_block: bug-exits with the wrong argument count" {
    touch "$BATS_TEST_TMPDIR/a.txt"
    run _ds "copy_shared_block '$BATS_TEST_TMPDIR/a.txt'"
    assert_failure "$err_invalid_arguments"
}

@test "copy_shared_block: bug-exits when the source file does not exist" {
    touch "$BATS_TEST_TMPDIR/dest.txt"
    run _ds "copy_shared_block '$BATS_TEST_TMPDIR/missing.txt' '$BATS_TEST_TMPDIR/dest.txt'"
    assert_failure "$err_not_file"
}

@test "copy_shared_block: bug-exits (err_logic_error) when either file lacks well-formed markers" {
    printf -- '<<<===\nshared\n===>>>\n' > "$BATS_TEST_TMPDIR/src.txt"
    printf 'no markers here\n' > "$BATS_TEST_TMPDIR/dest.txt"
    run _ds "copy_shared_block '$BATS_TEST_TMPDIR/src.txt' '$BATS_TEST_TMPDIR/dest.txt'"
    assert_failure "$err_logic_error"
}

@test "copy_shared_block: splices the SoT's shared block into the target, leaving everything else untouched" {
    printf 'sot private A\n<<<===\nnew shared 1\nnew shared 2\n===>>>\nsot private B\n' > "$BATS_TEST_TMPDIR/src.txt"
    printf 'target private A\n# <<<=== begin\nold shared\n# ===>>> end\ntarget private B\n' > "$BATS_TEST_TMPDIR/dest.txt"
    run _ds "declare -i summary_copied_count=0 summary_shared_copied_count=0
             copy_shared_block '$BATS_TEST_TMPDIR/src.txt' '$BATS_TEST_TMPDIR/dest.txt'
             declare -p summary_copied_count summary_shared_copied_count
             cat '$BATS_TEST_TMPDIR/dest.txt'"
    assert_success
    assert_output --partial 'summary_copied_count="0"'
    assert_output --partial 'summary_shared_copied_count="1"'
    assert_output --partial "target private A"
    assert_output --partial "# <<<=== begin"
    assert_output --partial "new shared 1"
    assert_output --partial "new shared 2"
    assert_output --partial "# ===>>> end"
    assert_output --partial "target private B"
    refute_output --partial "old shared"
}

@test "copy_shared_block: works under 'set -u', as in the real script (regression: undeclared _rc on the success path)" {
    printf 'a\n<<<===\nnew shared\n===>>>\nb\n' > "$BATS_TEST_TMPDIR/src.txt"
    printf 'x\n<<<===\nold shared\n===>>>\ny\n' > "$BATS_TEST_TMPDIR/dest.txt"
    run _ds "declare -i summary_shared_copied_count=0
             declare vm2_repos=''
             set -u
             copy_shared_block '$BATS_TEST_TMPDIR/src.txt' '$BATS_TEST_TMPDIR/dest.txt'"
    assert_success
    refute_output --partial "unbound variable"
    run grep -c "new shared" "$BATS_TEST_TMPDIR/dest.txt"
    assert_output "1"
}

@test "copy_shared_block: in dry-run mode, prints what it would do and does not touch the target file" {
    printf -- '<<<===\nnew shared\n===>>>\n' > "$BATS_TEST_TMPDIR/src.txt"
    printf -- 'target A\n<<<===\nold shared\n===>>>\ntarget B\n' > "$BATS_TEST_TMPDIR/dest.txt"
    run _ds "set_dry_run
             copy_shared_block '$BATS_TEST_TMPDIR/src.txt' '$BATS_TEST_TMPDIR/dest.txt'
             cat '$BATS_TEST_TMPDIR/dest.txt'"
    assert_success
    assert_output --partial "dry-run\$ cp"
    assert_output --partial "old shared"
    refute_output --partial "new shared"
}

# =====================================================================================
# resolve_target()
# =====================================================================================

@test "resolve_target: bug-exits with the wrong argument count" {
    run _ds "declare root='' path=''; resolve_target '$BATS_TEST_TMPDIR' 'r' root"
    assert_failure "$err_invalid_arguments"
}

@test "resolve_target: bug-exits when the vm2-repos parent argument is not a directory" {
    run _ds "declare root='' path=''; resolve_target '/definitely/not/a/real/path' 'r' root path"
    assert_failure "$err_not_directory"
}

@test "resolve_target: bug-exits on undefined output nameref variables" {
    run _ds "resolve_target '$BATS_TEST_TMPDIR' 'r' not_a_var_1 not_a_var_2"
    assert_failure "$err_invalid_nameref"
}

@test "resolve_target: fails with err_not_found for a repo name that doesn't exist anywhere" {
    run _ds "declare root='' path=''; resolve_target '$BATS_TEST_TMPDIR' 'no-such-repo' root path"
    assert_failure "$err_not_found"
}

@test "resolve_target: resolves a well-formed local git repo with CI configured" {
    mkdir -p "$BATS_TEST_TMPDIR/parent"
    _make_ci_repo "$BATS_TEST_TMPDIR/parent/goodrepo"
    run _ds "declare root='' path=''
             resolve_target '$BATS_TEST_TMPDIR/parent' 'goodrepo' root path
             echo \"RC=\$?\"
             declare -p root path"
    assert_success
    assert_output --partial "RC=0"
    assert_output --partial "root=\"$BATS_TEST_TMPDIR/parent/goodrepo\""
}

@test "resolve_target: warns and succeeds for a directory with CI configured that isn't a git repo yet" {
    mkdir -p "$BATS_TEST_TMPDIR/parent/nocirepo/.github/workflows"
    echo "name: CI" > "$BATS_TEST_TMPDIR/parent/nocirepo/.github/workflows/ci.yaml"
    run _ds "declare root='' path=''
             resolve_target '$BATS_TEST_TMPDIR/parent' 'nocirepo' root path
             echo \"RC=\$?\""
    assert_success
    assert_output --partial "not a git repository yet"
    assert_output --partial "RC=0"
}


# =====================================================================================
# validate_sot_versions()
# =====================================================================================
#
# The SoT is a fake '$VM2_REPOS' tree with only the two files the function reads (global.json, Directory.Build.props).
# 'curl' and 'dotnet' are stubs placed first on the PATH: 'curl' prints the fixture index '$BATS_TEST_TMPDIR/index.json'
# (or fails like 'curl -f' on a 404 when there is none), and 'dotnet --list-sdks' lists '$BATS_TEST_TMPDIR/sdks.txt'.
# Every success test asserts the message it expects, so a function that silently skips its checks cannot pass.

declare -gx err_dotnet_version
declare -gx err_logic_error

# Creates the fake SoT and the stubs.
#   $1 - the SDK version in the SoT's global.json
#   $2 - the TFM in the SoT's Directory.Build.props
#   $3 - the installed SDKs, space-separated (default: $1)
_vsv_setup() {
    local _content="$BATS_TEST_TMPDIR/repos/vm2.Templates/templates/AddNewPackage/content"
    mkdir -p "$_content" "$BATS_TEST_TMPDIR/bin"
    printf '{ "sdk": { "version": "%s", "rollForward": "disable" } }\n' "$1" > "$_content/global.json"
    printf '<Project>\n  <PropertyGroup>\n    <TargetFramework>%s</TargetFramework>\n  </PropertyGroup>\n</Project>\n' "$2" \
        > "$_content/Directory.Build.props"

    : > "$BATS_TEST_TMPDIR/sdks.txt"
    local _sdk
    for _sdk in ${3:-$1}; do
        printf '%s [/usr/share/dotnet/sdk]\n' "$_sdk" >> "$BATS_TEST_TMPDIR/sdks.txt"
    done

    cat > "$BATS_TEST_TMPDIR/bin/curl" <<STUB
#!/bin/bash
[[ -s '$BATS_TEST_TMPDIR/index.json' ]] || { echo 'curl: (22) The requested URL returned error: 404' >&2; exit 22; }
cat '$BATS_TEST_TMPDIR/index.json'
STUB
    cat > "$BATS_TEST_TMPDIR/bin/dotnet" <<STUB
#!/bin/bash
[[ \$1 == --list-sdks ]] || exit 1
cat '$BATS_TEST_TMPDIR/sdks.txt'
STUB
    chmod +x "$BATS_TEST_TMPDIR/bin/curl" "$BATS_TEST_TMPDIR/bin/dotnet"
}

# Writes the fixture release index from 'channel:latest-sdk[:support-phase]' entries, newest channel first, like the
# real index (support-phase defaults to 'active').
_vsv_index() {
    local _entries=() _e _channel _sdk _phase
    for _e in "$@"; do
        IFS=: read -r _channel _sdk _phase <<< "$_e"
        _entries+=("$(printf '{"channel-version":"%s","latest-sdk":"%s","support-phase":"%s"}' "$_channel" "$_sdk" "${_phase:-active}")")
    done
    local IFS=,
    printf '{"$schema":"https://example.invalid/schema.json","releases-index":[%s]}\n' "${_entries[*]}" > "$BATS_TEST_TMPDIR/index.json"
}

# Runs validate_sot_versions on the fake SoT, with the stubs first on the PATH and no TTY (so 'confirm' takes its
# default), then prints the error count, so a test can tell "reported and continued" from "nothing happened".
_vsv() {
    env -i HOME="$HOME" PATH="$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        source '$_src_dir/diff-shared.functions.sh'
        validate_sot_versions '$BATS_TEST_TMPDIR/repos'
        echo \"rc=\$? errors=\$(get_errors)\"
    " < /dev/null
}

@test "validate_sot_versions: bug-exits with the wrong argument count" {
    run _ds 'validate_sot_versions'
    assert_failure "$err_invalid_arguments"
}

@test "validate_sot_versions: bug-exits when the vm2 repositories directory does not exist" {
    run _ds 'validate_sot_versions /definitely/not/a/real/path'
    assert_failure
    assert_output --partial "/definitely/not/a/real/path"
}

@test "validate_sot_versions: fails when the SDK and the TFM are on different channels" {
    _vsv_setup 10.0.404 net11.0
    _vsv_index 11.0:11.0.100 10.0:10.0.404
    run _vsv
    assert_failure
    assert_output --partial "must match"
    assert_output --partial "SDK version: '10.0.404'"
    assert_output --partial "channel version: '11.0'"
}

@test "validate_sot_versions: fails when the SoT SDK is not installed" {
    _vsv_setup 10.0.404 net10.0 "10.0.300 9.0.100"
    _vsv_index 10.0:10.0.404
    run _vsv
    assert_failure "$err_dotnet_version"
    assert_output --partial "'10.0.404' is not installed"
}

@test "validate_sot_versions: reports the SoT on the latest channel and the latest SDK" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.404
    run _vsv
    assert_success
    assert_output --partial "The SoT channel version is the same as the latest active .NET channel version"
    assert_output --partial "The SoT SDK version is on the latest active .NET SDK"
    assert_output --partial "rc=0 errors=0"
    refute_output --partial "post-mortem"
}

@test "validate_sot_versions: warns when a newer SDK is available on the SoT channel" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.405
    run _vsv
    assert_success
    assert_output --partial "A newer .NET SDK version is available (SoT SDK version: '10.0.404', latest active .NET SDK version: '10.0.405')"
    assert_output --partial "rc=0 errors=0"
}

@test "validate_sot_versions: reports an SoT SDK ahead of the latest SDK" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.300
    run _vsv
    assert_success
    assert_output --partial "The SoT SDK version is ahead (prerelease?) of the latest active .NET SDK"
}

@test "validate_sot_versions: warns when the SoT is on the oldest of several active channels" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 11.0:11.0.100 10.0:10.0.404
    run _vsv
    assert_success
    assert_output --partial "The SoT channel version is the oldest active .NET channel"
    assert_output --partial "The SoT SDK version is on the latest active .NET SDK"
}

@test "validate_sot_versions: warns when the SoT is between active channels" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 11.0:11.0.100 10.0:10.0.404 9.0:9.0.300
    run _vsv
    assert_success
    assert_output --partial "There is a later active .NET channel"
}

@test "validate_sot_versions: reports an SoT ahead of every active channel and skips the SDK check" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 9.0:9.0.300 8.0:8.0.400:eol
    run _vsv
    assert_success
    assert_output --partial "The SoT channel version is ahead (prerelease?) of the latest active .NET channel version"
    refute_output --partial "SoT SDK"
    assert_output --partial "rc=0 errors=0"
}

@test "validate_sot_versions: warns when the SoT is older than every active channel and skips the SDK check" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 12.0:12.0.100 11.0:11.0.100 10.0:10.0.404:eol
    run _vsv
    assert_success
    assert_output --partial "The SoT channel version is not on an active .NET channel"
    refute_output --partial "SoT SDK"
    assert_output --partial "rc=0 errors=0"
}

@test "validate_sot_versions: reports an index with no active channel, and proceeds by default" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.404:eol
    run _vsv
    assert_success
    assert_output --partial "lists no active channels"
    assert_output --partial "problems while obtaining the .NET releases index"
    assert_output --partial "rc=0 errors=0"
}

@test "validate_sot_versions: reports a failed download of the index, and proceeds by default" {
    _vsv_setup 10.0.404 net10.0
    run _vsv
    assert_success
    assert_output --partial "Failed to download the .NET release index"
    assert_output --partial "problems while obtaining the .NET releases index"
    assert_output --partial "rc=0 errors=0" # the user chose to proceed: the error must not stop the next gate
}

# =====================================================================================
# validate_repo_versions()
# =====================================================================================
#
# Reuses the validate_sot_versions() fixtures: the fake SoT and the 'curl'/'dotnet' stubs from '_vsv_setup', the index
# from '_vsv_index'. The SoT is always 10.0.404 on net10.0 and validated first, as in diff-shared.sh. The repository is
# a second fake tree, '$BATS_TEST_TMPDIR/repos/vm2.Test'.

declare -gx err_dotnet_version

# Creates the fake repository.
#   $1 - the SDK version in the repository's global.json
#   $2 - the TFM in the repository's Directory.Build.props; '-' for no Directory.Build.props
_vrv_repo() {
    local _repo="$BATS_TEST_TMPDIR/repos/vm2.Test"
    mkdir -p "$_repo"
    printf '{ "sdk": { "version": "%s", "rollForward": "disable" } }\n' "$1" > "$_repo/global.json"
    [[ $2 == - ]] ||
        printf '<Project>\n  <PropertyGroup>\n    <TargetFramework>%s</TargetFramework>\n  </PropertyGroup>\n</Project>\n' "$2" \
            > "$_repo/Directory.Build.props"
}

# Validates the SoT, then the fake repository, and prints the return code, the error count, and the flag, so a test
# can tell "skip the toolchain files" (rc=0, copy=false) from "skip the repository" (rc!=0).
_vrv() {
    env -i HOME="$HOME" PATH="$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        source '$_src_dir/diff-shared.functions.sh'
        validate_sot_versions '$BATS_TEST_TMPDIR/repos'
        declare copy=unset
        declare -i rc=0
        validate_repo_versions '$BATS_TEST_TMPDIR/repos/vm2.Test' copy || rc=\$?
        echo \"rc=\$rc errors=\$(get_errors) copy=\$copy\"
    " < /dev/null
}

@test "validate_repo_versions: bug-exits with the wrong argument count" {
    run _ds "validate_repo_versions '$BATS_TEST_TMPDIR'"
    assert_failure
    assert_output --partial "requires 2 arguments (provided 1)"
}

@test "validate_repo_versions: bug-exits when the repository directory does not exist" {
    run _ds "declare copy; validate_repo_versions /definitely/not/a/real/path copy"
    assert_failure
    assert_output --partial "requires argument 1"
    assert_output --partial "/definitely/not/a/real/path"
}

@test "validate_repo_versions: bug-exits when argument 2 is not a variable name" {
    run _ds "validate_repo_versions '$BATS_TEST_TMPDIR' 'not a name'"
    assert_failure
    assert_output --partial "requires argument 2"
}

@test "validate_repo_versions: bug-exits when validate_sot_versions() was not called first" {
    run _ds "declare copy; validate_repo_versions '$BATS_TEST_TMPDIR' copy"
    assert_failure "$err_logic_error"
    assert_output --partial "requires 'validate_sot_versions()' to be called first"
}

@test "validate_repo_versions: copies the toolchain files when the channel and the SDK match the SoT" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.404
    _vrv_repo 10.0.404 net10.0
    run _vrv
    assert_success
    assert_output --partial "The channel version of the repository 'vm2.Test' is the same as the SoT .NET channel version"
    assert_output --partial "The .NET SDK version of the repository 'vm2.Test' is the same as the SoT .NET SDK version"
    assert_output --partial "rc=0 errors=0 copy=true"
}

@test "validate_repo_versions: skips the toolchain files when the repository's SDK differs from the SoT's" {
    _vsv_setup 10.0.404 net10.0 "10.0.404 10.0.300"
    _vsv_index 10.0:10.0.404
    _vrv_repo 10.0.300 net10.0
    run _vrv
    assert_success
    assert_output --partial "is not equal to the SoT .NET SDK version (repository .NET SDK: '10.0.300', SoT .NET SDK: '10.0.404')"
    assert_output --partial "will not be copied"
    assert_output --partial "rc=0 errors=0 copy=false"
}

@test "validate_repo_versions: skips the toolchain files when the repository is behind the SoT's channel" {
    _vsv_setup 10.0.404 net10.0 "10.0.404 9.0.300"
    _vsv_index 10.0:10.0.404 9.0:9.0.300
    _vrv_repo 9.0.300 net9.0
    run _vrv
    assert_success
    assert_output --partial "is behind the SoT .NET channel version (repository channel: '9.0', SoT channel: '10.0')"
    refute_output --partial "is not equal to the SoT .NET SDK version"
    assert_output --partial "rc=0 errors=0 copy=false"
}

@test "validate_repo_versions: skips the toolchain files when the repository is ahead of the SoT's channel" {
    _vsv_setup 10.0.404 net10.0 "10.0.404 11.0.100"
    _vsv_index 10.0:10.0.404
    _vrv_repo 11.0.100 net11.0
    run _vrv
    assert_success
    assert_output --partial "is ahead of the SoT .NET channel (repository channel: '11.0', SoT channel: '10.0')"
    refute_output --partial "is not equal to the SoT .NET SDK version"
    assert_output --partial "rc=0 errors=0 copy=false"
}

@test "validate_repo_versions: fails when the repository's SDK is not installed" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.404
    _vrv_repo 10.0.300 net10.0
    run _vrv
    assert_success
    assert_output --partial "The .NET SDK version '10.0.300' of the repository 'vm2.Test' is not installed."
    assert_output --partial "rc=$err_dotnet_version errors=1 copy=false"
}

@test "validate_repo_versions: fails when the repository's SDK and TFM are on different channels" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.404
    _vrv_repo 10.0.404 net9.0
    run _vrv
    assert_success
    assert_output --partial "must match (repository SDK version: '10.0.404', channel: '9.0')"
    assert_output --partial "rc=$err_logic_error errors=1 copy=false"
}

@test "validate_repo_versions: fails when the repository has no Directory.Build.props" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.404
    _vrv_repo 10.0.404 -
    run _vrv
    assert_success
    assert_output --partial "Directory.Build.props"
    assert_output --partial "rc=$err_not_file errors=1 copy=false"
}

@test "validate_repo_versions: holds the toolchain files of a repository without any (e.g. vm2.DevOps)" {
    _vsv_setup 10.0.404 net10.0
    _vsv_index 10.0:10.0.404
    mkdir -p "$BATS_TEST_TMPDIR/repos/vm2.Test"
    run _vrv
    assert_success
    assert_output --partial "rc=0 errors=0 copy=false"
    refute_output --partial "ERROR"
}
