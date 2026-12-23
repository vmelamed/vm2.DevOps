#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Tests for scripts/bash/src/update-packages.args.sh (with update-packages.usage.sh).
#
# Like test_diff_shared_args.bats (the reference): each test spawns a fresh, ambient-environment-free bash that sources
# core.sh and the files under test. resolve_arguments() needs real git repositories, so the tests build a hermetic,
# local-only $VM2_REPOS under $BATS_TEST_TMPDIR (_make_vm2_repos) -- they never read the real ~/repos/vm2.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

declare BATS_TEST_TMPDIR

# ShellCheck can't see that '../helpers/setup' transplants these into this file's scope at load time.
declare -gx lib_dir

_src_dir="$(cd "$lib_dir/../src" && pwd)"

# The target repository must be in $vm2_repositories (resolve_arguments checks it); the fixture only borrows the name.
_target='vm2.Ulid'

# Sources core.sh, then update-packages.functions.sh, update-packages.args.sh, and update-packages.usage.sh inside a fresh
# env -i subshell, then runs the caller-supplied bash snippet. 'dpp_file_name' is a constant of update-packages.sh itself.
_ua() {
    env -i HOME="$HOME" PATH="/usr/local/bin:/usr/bin:/bin" bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        declare -xr dpp_file_name='Directory.Packages.props'
        source '$_src_dir/update-packages.functions.sh'
        source '$_src_dir/update-packages.args.sh'
        source '$_src_dir/update-packages.usage.sh'
        $1
    "
}

setup() {
    # canonical: resolve_vm2_repos() and resolve_repo_root() return realpath-ed paths
    _tmp=$(realpath "$BATS_TEST_TMPDIR")
    _vm2="$_tmp/vm2"
}

# A local-only (no origin remote) git repository on 'main', with CI configured and one stable tag.
_make_repo() {
    make_sandbox_repo --ci --tag v1.0.0 "$1"
}

# $1: the PackageVersion line of the target's Directory.Packages.props (default: a well-formed one)
_make_vm2_repos() {
    local _package_line=${1:-'        <PackageVersion Include="xunit.v3" Version="3.2.2" />'}

    _make_repo "$_vm2/vm2.DevOps"
    _make_repo "$_vm2/vm2.Templates"
    mkdir -p "$_vm2/vm2.Templates/templates/AddNewPackage/content"
    _make_repo "$_vm2/$_target"
    printf '<Project>\n    <ItemGroup>\n%s\n    </ItemGroup>\n</Project>\n' "$_package_line" > "$_vm2/$_target/Directory.Packages.props"
}

# =====================================================================================
# resolve_arguments(): the summary file
# =====================================================================================

@test "resolve_arguments: without --summary-file, creates a temporary summary file with the header and removes it on exit" {
    _make_vm2_repos

    run _ua "vm2_repos='$_vm2'
             target_repos=([$_target]='')
             resolve_arguments
             echo \"summary_file=\$summary_file\"
             head -n 1 \"\$summary_file\""

    assert_success
    assert_output --regexp 'summary_file=/tmp/update-packages-summary-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]+\.md'
    assert_output --partial '# Update Packages Summary'
    refute_output --partial 'ERROR'

    local _file
    _file=$(grep -o 'summary_file=.*' <<< "$output")
    _file=${_file#summary_file=}
    [[ ! -e $_file ]] || fail "the temporary summary file '$_file' was not removed on exit"
}

@test "resolve_arguments: with --summary-file, writes the header to that file" {
    _make_vm2_repos

    run _ua "vm2_repos='$_vm2'
             target_repos=([$_target]='')
             summary_file='$_tmp/summary.md'
             resolve_arguments
             echo \"summary_file=\$summary_file\""

    assert_success
    assert_output --partial "summary_file=$_tmp/summary.md"
    run head -n 1 "$_tmp/summary.md"
    assert_output '# Update Packages Summary'
}

@test "resolve_arguments: an invalid --summary-file is reported once, and no temporary file replaces it" {
    _make_vm2_repos
    local _long_name
    _long_name=$(printf 'a%.0s' {1..300})      # longer than NAME_MAX (255): pathchk rejects it

    run _ua "vm2_repos='$_vm2'
             target_repos=([$_target]='')
             summary_file='$_tmp/$_long_name.md'
             resolve_arguments"

    assert_failure
    assert_equal "$(grep -c 'Invalid summary file path' <<< "$output")" 1
    refute_output --partial '/tmp/update-packages-summary-'
}

# =====================================================================================
# resolve_arguments(): Directory.Packages.props validation
# =====================================================================================

@test "resolve_arguments: an invalid PackageVersion line is reported once, and no summary file is created" {
    _make_vm2_repos '        <PackageVersion Version="3.2.2" Include="xunit.v3" />'

    run _ua "vm2_repos='$_vm2'
             target_repos=([$_target]='')
             resolve_arguments
             echo \"errors=\$(get_errors) summary_file='\$summary_file'\""

    assert_success
    assert_equal "$(grep -c 'ERROR:' <<< "$output")" 1
    assert_output --partial 'unsupported PackageVersion format'
    refute_output --partial 'Invalid package lines'
    assert_output --partial "errors=1 summary_file=''"
}

# =====================================================================================
# parse_arguments(): --allow-major
# =====================================================================================

@test "parse_arguments: new major versions are held back by default" {
    run _ua "parse_arguments vm2.Ulid; echo \"allow_major=\$allow_major\""
    assert_success
    assert_output "allow_major=false"
}

@test "parse_arguments: --allow-major and -am allow new major versions" {
    run _ua "parse_arguments vm2.Ulid --allow-major; echo \"allow_major=\$allow_major\""
    assert_success
    assert_output "allow_major=true"
    run _ua "parse_arguments -am vm2.Ulid; echo \"allow_major=\$allow_major\""
    assert_success
    assert_output "allow_major=true"
}
