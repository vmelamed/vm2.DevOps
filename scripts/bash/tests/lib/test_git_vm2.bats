#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Characterization tests for scripts/bash/lib/_git.vm2.sh, as it behaves TODAY -- written before
# the tier-4 predicate/validator convention refactor so the refactor has a safety net.
#
# __validate_repo_root/resolve_vm2_repos chain into ensure_fresh_git_state, which can perform a
# real `git fetch` when it decides local metadata is stale. To keep these tests deterministic
# and network-free, the "full success path" scenarios build a throwaway LOCAL-ONLY repo (no
# origin remote at all) -- should_fetch_for_latest_stable_tag safely short-circuits to "no fetch
# needed" the moment it can't resolve a remote-tracking ref, with zero network activity. Only
# formal argument validation is exercised against the real vm2.DevOps/vm2.Templates repos.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'
load '../helpers/clone_repo'

# ShellCheck can't see that '../helpers/setup' transplants these into this file's scope at load
# time. '-g' is required (see feedback_bats_declare_g_readonly memory for the root cause).
declare -gx lib_dir
declare -gx err_invalid_arguments
declare -gx err_argument_value
declare -gx err_invalid_nameref
declare -gx err_invalid_path
declare -gx err_not_directory
declare -gx err_invalid_branch
declare -gx err_invalid_branch_name
declare -gx err_not_found
declare -gx err_repo_with_no_ci
declare -gx err_repo_not_in_vm2_repos
declare -gx err_behind_latest_stable_tag
declare -gx err_no_stable_tag

setup() {
    _repo_root="$(cd "$lib_dir/../../.." && pwd)"
}

# Builds a minimal local-only (no origin remote) git repo with CI config and one stable tag, so
# __validate_repo_root's full logic can be exercised without any network activity.
_make_local_repo() {
    make_sandbox_repo --ci --tag v1.0.0 "$1"
}

# --- __validate_repo_root --------------------------------------------------------------------------

@test "__validate_repo_root: bug-exits with the wrong argument count" {
    # NOTE: __validate_repo_root() requires at least 2 arguments (repo name + vm2_repos parent);
    # this used to assume a 1-arg call falls through to a graceful "not found" runtime error (9),
    # but the arity check itself now correctly rejects fewer than 2 arguments as a caller bug.
    run __validate_repo_root "vm2.DevOps"
    assert_failure "$err_invalid_arguments"
}

@test "__validate_repo_root: bug-exits on an empty repo name" {
    run __validate_repo_root "" "$_repo_root/.."
    assert_failure "$err_argument_value"
}

@test "__validate_repo_root: bug-exits on a non-existent vm2_repos parent directory" {
    run __validate_repo_root "vm2.DevOps" "/definitely/not/a/real/path"
    assert_failure "$err_not_directory"
}

@test "__validate_repo_root: bug-exits on an invalid branch name" {
    run __validate_repo_root "vm2.DevOps" "$_repo_root/.." "..bad..branch.."
    assert_failure "$err_invalid_branch_name"
}

@test "__validate_repo_root: fails with err_not_found for a repo that doesn't exist anywhere" {
    run __validate_repo_root "definitely-not-a-real-repo-xyz" "$_repo_root/.."
    assert_failure "$err_not_found"
}

@test "__validate_repo_root: fails with err_repo_with_no_ci for a repo with no .github/workflows" {
    run bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        parent='$BATS_TEST_TMPDIR/norepo-parent'
        mkdir -p \"\$parent/some-repo\"
        git -C \"\$parent/some-repo\" init --quiet --initial-branch=main
        git -C \"\$parent/some-repo\" config user.email t@t.local
        git -C \"\$parent/some-repo\" config user.name t
        echo hi > \"\$parent/some-repo/f.txt\"
        git -C \"\$parent/some-repo\" add -A
        git -C \"\$parent/some-repo\" commit --quiet -m 'chore: init'
        __validate_repo_root some-repo \"\$parent\"
    "
    assert_failure "$err_repo_with_no_ci"
}

@test "__validate_repo_root: fails with err_invalid_branch when the repo is on the wrong branch" {
    local parent="$BATS_TEST_TMPDIR/wrongbranch-parent"
    mkdir -p "$parent"
    _make_local_repo "$parent/some-repo"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; __validate_repo_root some-repo '$parent' not-main"
    assert_failure "$err_invalid_branch"
}

@test "__validate_repo_root: succeeds for a well-formed local-only repo on the expected branch" {
    local parent="$BATS_TEST_TMPDIR/good-parent"
    mkdir -p "$parent"
    _make_local_repo "$parent/some-repo"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; __validate_repo_root some-repo '$parent' main"
    assert_success
}

# Step 5 (on or after the tag of the latest stable release): HEAD on the tag is covered by the test above.
@test "__validate_repo_root: succeeds when HEAD is after the tag of the latest stable release" {
    local parent="$BATS_TEST_TMPDIR/after-parent"
    mkdir -p "$parent"
    _make_local_repo "$parent/some-repo"
    git -C "$parent/some-repo" commit --quiet --allow-empty -m "fix: after the release"
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; __validate_repo_root some-repo '$parent' main"
    assert_success
}

@test "__validate_repo_root: fails with err_behind_latest_stable_tag when HEAD is behind the tag of the latest stable release" {
    local parent="$BATS_TEST_TMPDIR/behind-parent"
    mkdir -p "$parent"
    _make_local_repo "$parent/some-repo"
    git -C "$parent/some-repo" commit --quiet --allow-empty -m "feat: the next release"
    git -C "$parent/some-repo" tag v1.1.0
    git -C "$parent/some-repo" reset --quiet --hard HEAD~1                  # main is back on v1.0.0; v1.1.0 stays
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; __validate_repo_root some-repo '$parent' main"
    assert_failure "$err_behind_latest_stable_tag"
    assert_output --partial "is behind the tag of the latest stable release"
}

@test "__validate_repo_root: fails with err_no_stable_tag (not 'behind') when the repo has only a prerelease tag" {
    local parent="$BATS_TEST_TMPDIR/notag-parent"
    mkdir -p "$parent"
    _make_local_repo "$parent/some-repo"
    git -C "$parent/some-repo" tag --delete v1.0.0 > /dev/null
    git -C "$parent/some-repo" tag v1.0.0-preview.1
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; __validate_repo_root some-repo '$parent' main"
    assert_failure "$err_no_stable_tag"
    assert_output --partial "has no tag that marks a stable release"
    refute_output --partial "behind"
}

# --- resolve_vm2_repos (formal validation only -- the real success path hits real repos) --------
#
# NOTE: this doc comment and several tests below previously assumed a signature of (directory,
# output-nameref, devops-branch, SoT-branch) -- 1 to 4 arguments, directory first. That does not
# match either the current implementation or the real call sites (setup-repo.sh, diff-shared.sh),
# which both pass the output nameref FIRST. See the summary note.
#
# resolve_vm2_repos() takes 1 to 3 positional arguments: the output nameref variable name (which
# the caller must pre-declare, holding an optional existing vm2_repos directory path or empty),
# and two optional branch names ($2 for vm2.DevOps, $3 for vm2.Templates/SoT) that override the
# "current branch" default -- e.g. diff-shared.sh's --not-main passes '' for both (accept
# whatever branch each repo is on), while setup-repo.sh always passes 'main' 'main'.

@test "resolve_vm2_repos: bug-exits with too many arguments" {
    # NOTE: 'a' must be a real pre-declared variable, or a second bug (arg-1 nameref) accumulates
    # alongside the intended arity bug, and exit_if_has_bugs reports the LAST one recorded
    # (err_invalid_nameref), not this test's intended err_invalid_arguments.
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare a=''; resolve_vm2_repos a 'b' 'c' 'd'"
    assert_failure "$err_invalid_arguments"
}

@test "resolve_vm2_repos: accepts 2 or 3 arguments without an arity bug" {
    # an invalid branch name still fails for the branch-validation reason, not an arity mismatch --
    # proving 2 and 3 arguments are both within the valid 1-3 range.
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; source '$lib_dir/_git.vm2.sh'; declare vm2_repos=''; resolve_vm2_repos vm2_repos '..bad..branch..'"
    assert_failure "$err_invalid_branch_name"
    assert_output --partial "Invalid branch name '..bad..branch..': it must be a valid refname."

    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; source '$lib_dir/_git.vm2.sh'; declare vm2_repos=''; resolve_vm2_repos vm2_repos '' '..bad..branch..'"
    assert_failure "$err_invalid_branch_name"
    assert_output --partial "Invalid branch name '..bad..branch..': it must be a valid refname."
}

@test "resolve_vm2_repos: fails when the pre-set directory value does not exist" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; source '$lib_dir/_git.vm2.sh'; declare vm2_repos='/definitely/not/a/real/path'; resolve_vm2_repos vm2_repos"
    assert_failure "$err_not_directory"
    assert_output --partial "Invalid vm2 repositories directory '/definitely/not/a/real/path': it does not exist."
}

@test "resolve_vm2_repos: bug-exits on an undefined output variable name" {
    run resolve_vm2_repos "not_a_defined_var"
    assert_failure "$err_invalid_nameref"
}

@test "resolve_vm2_repos: rejects an invalid branch name in argument 2 (devops branch)" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; source '$lib_dir/_git.vm2.sh'; declare vm2_repos=''; resolve_vm2_repos vm2_repos '..bad..branch..'"
    assert_failure "$err_invalid_branch_name"
    assert_output --partial "Invalid branch name '..bad..branch..': it must be a valid refname."
}

@test "resolve_vm2_repos: rejects an invalid branch name in argument 3 (SoT/vm2.Templates branch)" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; source '$lib_dir/_git.vm2.sh'; declare vm2_repos=''; resolve_vm2_repos vm2_repos '' '..bad..branch..'"
    assert_failure "$err_invalid_branch_name"
    assert_output --partial "Invalid branch name '..bad..branch..': it must be a valid refname."
}

@test "resolve_vm2_repos: an empty branch name in argument 2 or 3 is accepted (means 'current branch')" {
    # empty string is explicitly allowed (skips is_valid_branch_name) -- only reaches the directory
    # error, never a branch-related error.
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; source '$lib_dir/_git.vm2.sh'; declare vm2_repos='/definitely/not/a/real/path'; resolve_vm2_repos vm2_repos '' ''"
    assert_failure "$err_not_directory"
    assert_output --partial "Invalid vm2 repositories directory '/definitely/not/a/real/path': it does not exist."
    refute_output --partial "valid branch name"
}

# --- __search_repo_dir (real, read-only against the vm2.DevOps checkout) --------------------------

@test "__search_repo_dir: finds a known real subdirectory inside a Git repository" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare found=''; __search_repo_dir '$_repo_root/..' 'vm2.DevOps/scripts/bash/lib' found; realpath -e \"\$found\""
    assert_success
    assert_output "$lib_dir"
}

@test "__search_repo_dir: fails with err_not_found for a name that doesn't exist" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare found=''; __search_repo_dir '$_repo_root/..' 'definitely-not-a-real-subdir-xyz' found"
    assert_failure 9
}

@test "__search_repo_dir: bug-exits with the wrong argument count" {
    run __search_repo_dir "$_repo_root"
    assert_failure "$err_invalid_arguments"
}

@test "__search_repo_dir: bug-exits on a non-existent search root" {
    # NOTE: 'found' must be a real pre-declared variable, or a second bug (arg-3 nameref)
    # accumulates alongside the intended err_not_directory bug and overrides it as the "last"
    # recorded bug (err_invalid_nameref).
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare found=''; __search_repo_dir '/definitely/not/a/real/path' 'foo' found"
    assert_failure "$err_not_directory"
}

# --- resolve_repo_root (real, read-only) ----------------------------------------------------------

@test "resolve_repo_root: resolves the vm2.DevOps repo root and found directory" {
    # Argument 1 MUST be a *resolved* vm2_repos (the contract: real callers pass resolve_vm2_repos' output, which is
    # normalized with 'realpath -e') -- so normalize '$_repo_root/..' here the same way, rather than pass it raw.
    local repos
    repos=$(realpath -e "$_repo_root/..")
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare root='' found=''; resolve_repo_root '$repos' 'vm2.DevOps' root found; realpath -e \"\$root\"; realpath -e \"\$found\""
    assert_success
    assert_line "$_repo_root"
    [[ $(echo "$output" | wc -l) -eq 2 ]]
}

# The repository-identity convention: every clone lives DIRECTLY under $VM2_REPOS. HOME is pointed into the sandbox so
# resolve_repo_root's fallback search under $HOME can never wander into the developer's real repositories.

@test "resolve_repo_root: accepts a repository directly under vm2_repos" {
    local parent
    mkdir -p "$BATS_TEST_TMPDIR/direct-parent" "$BATS_TEST_TMPDIR/home"
    parent=$(realpath -e "$BATS_TEST_TMPDIR/direct-parent")
    _make_local_repo "$parent/vm2.Direct"
    run env HOME="$BATS_TEST_TMPDIR/home" bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare root='' found=''; resolve_repo_root '$parent' 'vm2.Direct' root found; echo \"root=[\$root]\""
    assert_success
    assert_output --partial "root=[$parent/vm2.Direct]"
}

@test "resolve_repo_root: rejects a repository nested deeper than directly under vm2_repos (err_repo_not_in_vm2_repos)" {
    local parent
    mkdir -p "$BATS_TEST_TMPDIR/nested-parent" "$BATS_TEST_TMPDIR/home"
    parent=$(realpath -e "$BATS_TEST_TMPDIR/nested-parent")
    _make_local_repo "$parent/nested/vm2.Nested"
    run env HOME="$BATS_TEST_TMPDIR/home" bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare root='' found=''; resolve_repo_root '$parent' 'vm2.Nested' root found"
    assert_failure "$err_repo_not_in_vm2_repos"
    assert_output --partial "is not under the expected VM2 repositories directory"
}

@test "resolve_repo_root: bug-exits with the wrong argument count" {
    # NOTE: 'root' must be a real pre-declared variable, or a second bug (arg-3 nameref)
    # accumulates alongside the intended arity bug, and exit_if_has_bugs reports the LAST one
    # recorded (err_invalid_nameref), not this test's intended err_invalid_arguments.
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare root=''; resolve_repo_root '$_repo_root/..' 'vm2.DevOps' root"
    assert_failure "$err_invalid_arguments"
}

# --- get_vm2_sot_path -------------------------------------------------------------------------

@test "get_vm2_sot_path: bug-exits when the vm2_repos parent argument is empty (regression: was compounding two bugs for one problem)" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare sot=''; get_vm2_sot_path '' sot AddNewPackage"
    assert_failure "$err_invalid_path"
    output_lines_count=$(grep -c "🪲" <<< "$output")
    [[ $output_lines_count -eq 1 ]]
}

@test "get_vm2_sot_path: fails on a non-existent vm2_repos directory" {
    # NOTE: 'sot' must be a real pre-declared variable, or a second bug (arg-3 nameref)
    # accumulates and overrides the intended runtime err_not_directory outcome.
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare sot=''; get_vm2_sot_path '/definitely/not/a/real/path' sot AddNewPackage"
    assert_failure "$err_not_directory"
}

@test "get_vm2_sot_path: resolves the SoT path when it exists on disk" {
    run bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        parent='$BATS_TEST_TMPDIR/sot-parent'
        mkdir -p \"\$parent/vm2.Templates/templates/AddNewPackage/content\"
        declare sot=''
        get_vm2_sot_path \"\$parent\" sot AddNewPackage
        echo \"\$sot\"
    "
    assert_success
    assert_output "$BATS_TEST_TMPDIR/sot-parent/vm2.Templates/templates/AddNewPackage/content"
}

@test "get_vm2_sot_path: resolves the SoT path when it exists on disk and the source of truth is not specified" {
    run bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        parent='$BATS_TEST_TMPDIR/sot-parent'
        mkdir -p \"\$parent/vm2.Templates/templates/AddNewPackage/content\"
        declare sot=''
        get_vm2_sot_path \"\$parent\" sot
        echo \"\$sot\"
    "
    assert_success
    assert_output "$BATS_TEST_TMPDIR/sot-parent/vm2.Templates/templates/AddNewPackage/content"
}

@test "get_vm2_sot_path: fails when the SoT directory does not exist" {
    run bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        parent='$BATS_TEST_TMPDIR/sot-parent-missing'
        mkdir -p \"\$parent\"
        declare sot=''
        get_vm2_sot_path \"\$parent\" sot AddNewPackage
    "
    assert_failure "$err_not_directory"
}

@test "get_vm2_sot_path: bug with not enough arguments" {
    run get_vm2_sot_path
    assert_failure "$err_invalid_arguments"
}

@test "get_vm2_sot_path: bug with extra arguments" {
    local _repo_dir
    run get_vm2_sot_path "$_repo_root" _repo_dir "AddNewPackage" "foo" "bar"
    assert_failure "$err_invalid_arguments"
}

# get_artifacts_path() no longer lives in _git.vm2.sh -- it moved to _dotnet.sh as a thin wrapper
# over get_msbuild_property() (see test_dotnet_args.bats and test_dotnet.bats for its coverage).

# --- get_devops_parent -----------------------------------------------------------------------

@test "get_devops_parent: resolves the parent directory of the real vm2.DevOps checkout" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; get_devops_parent"
    assert_success
    assert_output "$(dirname "$_repo_root")"
}

@test "get_devops_parent: memoizes the result across repeated calls in the same process" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; get_devops_parent; get_devops_parent"
    assert_success
    assert_line --index 0 "$(dirname "$_repo_root")"
    assert_line --index 1 "$(dirname "$_repo_root")"
}

# --- classify_repo ----------------------------------------------------------------------------------

_classify() {
    local mode='' reason=''
    classify_repo "$BATS_TEST_TMPDIR/clone" mode reason
    echo "$mode"
}

@test "classify_repo: publish for a clean repository on main, identical to origin/main" {
    _clone_repo
    run _classify
    assert_success
    assert_output "publish"
}

@test "classify_repo: skip when there are uncommitted changes" {
    _clone_repo
    echo dirty >> "$BATS_TEST_TMPDIR/clone/file.txt"
    run _classify
    assert_output "skip"
}

@test "classify_repo: inplace when the current branch is not main" {
    _clone_repo
    git -C "$BATS_TEST_TMPDIR/clone" switch -q -c feature
    run _classify
    assert_output "inplace"
}

@test "classify_repo: inplace when main has a local commit that origin does not have" {
    _clone_repo
    echo two > "$BATS_TEST_TMPDIR/clone/other.txt"
    git -C "$BATS_TEST_TMPDIR/clone" add -A && git -C "$BATS_TEST_TMPDIR/clone" commit -q -m local
    run _classify
    assert_output "inplace"
}

@test "classify_repo: inplace when there is no origin remote" {
    _clone_repo
    git -C "$BATS_TEST_TMPDIR/clone" remote remove origin
    run _classify
    assert_output "inplace"
}

@test "classify_repo: skip when there is an untracked file" {
    _clone_repo
    echo new > "$BATS_TEST_TMPDIR/clone/new.txt"
    run _classify
    assert_output "skip"
}

@test "classify_repo: inplace when origin/main has a commit that main does not have" {
    _clone_repo
    git -C "$BATS_TEST_TMPDIR/seed" commit -q --allow-empty -m remote
    git -C "$BATS_TEST_TMPDIR/seed" push -q "$BATS_TEST_TMPDIR/origin.git" main
    run _classify
    assert_output "inplace"
}

@test "classify_repo: the reason names the current branch" {
    _clone_repo
    git -C "$BATS_TEST_TMPDIR/clone" switch -q -c feature
    local mode='' reason=''
    classify_repo "$BATS_TEST_TMPDIR/clone" mode reason
    assert_equal "$reason" "on branch 'feature', not 'main'; edited in place, nothing committed"
}

@test "classify_repo: inplace for a directory that is not a Git repository yet, and the reason says so" {
    mkdir -p "$BATS_TEST_TMPDIR/project/.github/workflows"
    echo one > "$BATS_TEST_TMPDIR/project/file.txt"
    local mode='' reason=''
    classify_repo "$BATS_TEST_TMPDIR/project" mode reason
    assert_equal "$mode" "inplace"
    assert_equal "$reason" "not a Git repository; edited in place, nothing committed"
}

@test "classify_repo: bug-exits with the wrong argument count" {
    run classify_repo "$BATS_TEST_TMPDIR"
    assert_failure "$err_invalid_arguments"
}
