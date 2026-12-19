#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# End-to-end tests for scripts/bash/src/diff-shared.sh: the repository and file loops, the error counts in the summary, and
# the exit code. The functions it calls have their own tests (test_diff_shared_{args,configuration,functions}.bats).
#
# Each test runs the real script on a hermetic, local-only $VM2_REPOS under $BATS_TEST_TMPDIR, with 'curl' and 'dotnet'
# stubs first on the PATH: no network, no real SDK, and never the real ~/repos/vm2.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

declare BATS_TEST_TMPDIR
declare -gx lib_dir

_src_dir="$(cd "$lib_dir/../src" && pwd)"

setup() {
    _tmp=$(realpath "$BATS_TEST_TMPDIR")
    _vm2="$_tmp/vm2"
    _content="$_vm2/vm2.Templates/templates/AddNewPackage/content"
    _summary="$_tmp/summary.md"

    mkdir -p "$_tmp/bin" "$_content"
    cat > "$_tmp/bin/curl" <<'STUB'
#!/bin/bash
echo '{"releases-index":[{"channel-version":"10.0","latest-sdk":"10.0.404","support-phase":"active"}]}'
STUB
    cat > "$_tmp/bin/dotnet" <<'STUB'
#!/bin/bash
if [[ $1 == restore ]]; then
    here=$(dirname "$(dirname "$(realpath "$0")")")
    echo "$PWD: $2" >> "$here/restored.log"
    [[ ! -e $here/fail-restore || $PWD != */"$(cat "$here/fail-restore")" ]]
    exit
fi
[[ $1 == --list-sdks ]] || exit 1
echo '10.0.404 [/usr/share/dotnet/sdk]'
STUB
    # the diff and the merge tool: the first leaves a trace, the second does what MERGE_TOOL says
    cat > "$_tmp/bin/fake-diff" <<STUB
#!/bin/bash
echo launched >> '$_tmp/diff-tool.log'
STUB
    cat > "$_tmp/bin/fake-merge" <<STUB
#!/bin/bash
[[ ! -e '$_tmp/do-merge' ]] || cp "\$1" "\$2"
STUB
    chmod +x "$_tmp/bin/"*

    cp "$_src_dir"/diff-shared.{config,custom}.schema.json "$_content/"
    _versions "$_content" 10.0.404
}

# Writes the files that hold the .NET versions of a repository.
_versions() {
    printf '{ "sdk": { "version": "%s", "rollForward": "disable" } }\n' "$2" > "$1/global.json"
    printf '<Project>\n  <PropertyGroup>\n    <TargetFramework>net10.0</TargetFramework>\n  </PropertyGroup>\n</Project>\n' \
        > "$1/Directory.Build.props"
}

# Writes the SoT configuration from 'file:action[:isToolchain]' entries, and an SoT file for each of them.
_config() {
    local _e _file _action _toolchain _sep=''
    {
        printf '{"diff":{"tool":"fake-diff","command":"fake-diff"},'
        # shellcheck disable=SC2016 # the variables must stay literal: the script expands them
        printf '"merge":{"tool":"fake-merge","command":"fake-merge \\"$REMOTE\\" \\"$LOCAL\\""},"files":['
        for _e in "$@"; do
            IFS=: read -r _file _action _toolchain <<< "$_e"
            # shellcheck disable=SC2016
            printf '%s{"sourceFile":"${vm2_repos}/${vm2_sot_shared}/%s","targetFile":"${target_repo_path}/%s","action":"%s","isToolchain":%s}' \
                "$_sep" "$_file" "$_file" "$_action" "${_toolchain:-false}"
            _sep=','
            mkdir -p "$(dirname "$_content/$_file")"
            [[ -e $_content/$_file ]] || echo "SoT $_file" > "$_content/$_file"
        done
        printf ']}\n'
    } > "$_content/diff-shared.config.json"
}

# Commits a directory as a git repository on 'main', with CI configured and one stable tag.
_commit() {
    mkdir -p "$1/.github/workflows"
    echo "name: CI" > "$1/.github/workflows/CI.yaml"
    git -C "$1" init --quiet --initial-branch=main
    git -C "$1" config user.email "test@test.local"
    git -C "$1" config user.name "test"
    git -C "$1" add -A
    git -C "$1" commit --quiet -m "chore: initial commit"
    git -C "$1" tag v1.0.0
}

# Creates a target repository: $1 - its name, $2 - its SDK version, $3... - files with their own content.
_target() {
    local _dir="$_vm2/$1" _sdk=$2 _file
    shift 2
    mkdir -p "$_dir"
    _versions "$_dir" "$_sdk"
    for _file in "$@"; do
        echo "target $_file" > "$_dir/$_file"
    done
    _commit "$_dir"
}

# Runs the script. The answers to its questions come from $_answers; with '--quiet' it takes the defaults.
_run() {
    _commit "$_vm2/vm2.DevOps"
    _commit "$_vm2/vm2.Templates"
    run env -i HOME="$HOME" PATH="$_tmp/bin:/usr/local/bin:/usr/bin:/bin" \
        "$_src_dir/diff-shared.sh" --vm2-repos "$_vm2" --summary-file "$_summary" "$@" <<< "${_answers:-}"
}

# Asserts a count in the summary: $1 - the name, $2 - the expected number.
_assert_count() {
    run grep -E "\\b$1\\b.*\\b$2\\b" "$_summary"
    assert_success
}

# Asserts that the summary has a line for the file $1 that ends with the result $2.
_assert_result() {
    run grep -E "\\| $1 \\|.*\\| *$2 \\|$" "$_summary"
    assert_success
}

@test "diff-shared: exits with 0 and counts no failures when everything is copied" {
    _config a.txt:copy new.txt:copy
    _target vm2.A 10.0.404 a.txt
    _run --quiet vm2.A
    assert_success
    _assert_result a.txt copied
    _assert_result new.txt copied
    _assert_count "Failed Repos" 0
    _assert_count "Failed Files" 0
    _assert_count "Copied" 2
    run cat "$_vm2/vm2.A/a.txt"
    assert_output "SoT a.txt"
}

@test "diff-shared: a failed copy fails the run, but not the files and the repositories after it" {
    _config a.txt:copy b.txt:copy
    _target vm2.A 10.0.404 a.txt b.txt
    _target vm2.B 10.0.404 a.txt b.txt
    chmod a-w "$_vm2/vm2.A/a.txt"
    _run --quiet vm2.A vm2.B
    assert_failure 1
    _assert_result a.txt "copy failed"
    _assert_count "Failed Repos" 1
    _assert_count "Failed Files" 1
    _assert_count "Copied" 3
    run cat "$_vm2/vm2.A/b.txt" "$_vm2/vm2.B/a.txt" "$_vm2/vm2.B/b.txt"
    assert_output "SoT b.txt
SoT a.txt
SoT b.txt"
}

@test "diff-shared: a failed copy of a file that is missing in the last repository fails the run" {
    _config dir/a.txt:copy
    _target vm2.A 10.0.404 dir      # 'dir' is a file there, so the directory cannot be created
    _run --quiet vm2.A
    assert_failure 1
    _assert_result a.txt "copy failed"
    _assert_count "Failed Repos" 1
    _assert_count "Failed Files" 1
}

@test "diff-shared: skips a repository with invalid versions, says which one, processes the rest, and fails" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    _target vm2.B 9.0.100 a.txt     # the SDK does not match the TFM net10.0
    _target vm2.C 10.0.404 a.txt
    chmod a-w "$_vm2/vm2.A/a.txt"
    _run --quiet vm2.A vm2.B vm2.C
    assert_failure 1
    assert_output --partial "Skipping repository in '$_vm2/vm2.B'."
    _assert_count "Failed Repos" 2  # the skipped repository must not clear the failure of the one before it
    _assert_count "Failed Files" 1
    run cat "$_vm2/vm2.B/a.txt" "$_vm2/vm2.C/a.txt"
    assert_output "target a.txt
SoT a.txt"
}

@test "diff-shared: 'not merged' is the user's choice, not an error" {
    _config a.txt:merge
    _target vm2.A 10.0.404 a.txt
    _run --quiet vm2.A
    assert_success
    _assert_result a.txt "not merged"
    _assert_count "Failed Files" 0
}

@test "diff-shared: reports the result of every action that merges" {
    _config a.txt:merge "b.txt:ask to merge" "c.txt:merge or copy" "d.txt:copy shared" "e.txt:ask to copy shared"
    _target vm2.A 10.0.404 a.txt b.txt c.txt d.txt e.txt
    touch "$_tmp/do-merge"
    _answers=$'y\n2\ny\n' _run vm2.A
    assert_success
    local _file
    for _file in a b c d e; do
        _assert_result "$_file.txt" merged
    done
}

@test "diff-shared: holds the toolchain files when the SDK versions differ, and copies the others" {
    _config global.json:copy:true a.txt:copy
    echo '10.0.403 [/usr/share/dotnet/sdk]' > "$_tmp/more-sdks"
    echo "cat '$_tmp/more-sdks'" >> "$_tmp/bin/dotnet"
    _target vm2.A 10.0.403 a.txt
    _run --quiet vm2.A
    assert_success
    _assert_result global.json held
    _assert_result a.txt copied
    run cat "$_vm2/vm2.A/global.json"
    assert_output --partial '"10.0.403"'
}

@test "diff-shared: --diff changes nothing and does not launch the diff tool" {
    _config "a.txt:ask to merge" "b.txt:merge or copy" c.txt:copy
    _target vm2.A 10.0.404 a.txt b.txt c.txt
    _run --quiet --diff vm2.A
    assert_success
    _assert_result a.txt "ask to merge"
    run git -C "$_vm2/vm2.A" status --short
    assert_output ""
    [[ ! -e $_tmp/diff-tool.log ]]
}

# Writes a file with a shared block: $1 - the path, $2 - the content of the block, $3 - the content outside of it.
_shared() {
    mkdir -p "$(dirname "$1")"
    printf '%s\n# <<<=== shared\n%s\n# ===>>> shared\n' "$3" "$2" > "$1"
}

@test "diff-shared: counts a declined copy of a shared block as 'Shared Skipped', not as 'Shared Copied'" {
    _shared "$_content/a.txt" "SoT block" "SoT own"
    _shared "$_content/b.txt" "SoT block" "SoT own"
    _config "a.txt:ask to copy shared" "b.txt:ask to copy shared"
    _shared "$_vm2/vm2.A/a.txt" "old block" "A own"
    _shared "$_vm2/vm2.A/b.txt" "old block" "A own"
    _target vm2.A 10.0.404
    _answers=$'n\ny\n' _run vm2.A
    assert_success
    _assert_result a.txt "skipped shared"
    _assert_result b.txt "copied shared"
    _assert_count "Shared Skipped" 1
    _assert_count "Shared Copied" 1
    _assert_count "Skipped" 0
    run grep -c "old block" "$_vm2/vm2.A/a.txt" "$_vm2/vm2.A/b.txt"
    assert_output "$_vm2/vm2.A/a.txt:1
$_vm2/vm2.A/b.txt:0"
}

# --- regenerating the lock files ------------------------------------------------------------------

# Creates a target repository with one project: $1 - its name, $2... - files with their own content.
_target_with_project() {
    mkdir -p "$_vm2/$1/src/App"
    echo '<Project />' > "$_vm2/$1/src/App/App.csproj"
    _target "$1" 10.0.404 "${@:2}"
}

# Asserts the restores that ran, in the form '<current directory>: <project>', for the repositories in the arguments.
_assert_restored() {
    local _repo _expected=''
    for _repo in "$@"; do
        _expected+="$_vm2/$_repo: $_vm2/$_repo/src/App/App.csproj"$'\n'
    done
    run cat "$_tmp/restored.log"
    assert_success
    assert_output "${_expected%$'\n'}"
}

@test "diff-shared: copying a file that affects the lock files restores the projects, from the repository's own directory" {
    _config Directory.Packages.props:copy:true
    _target_with_project vm2.A Directory.Packages.props
    _run --quiet vm2.A
    assert_success
    _assert_restored vm2.A      # 'dotnet' picks the SDK from the global.json of the current directory
}

@test "diff-shared: copying a missing file that affects the lock files restores the projects" {
    _config Directory.Packages.props:copy:true
    _target_with_project vm2.A
    _run --quiet vm2.A
    assert_success
    _assert_restored vm2.A
}

@test "diff-shared: copying the shared block of a file that affects the lock files restores the projects" {
    _shared "$_content/Directory.Packages.props" "SoT block" "SoT own"
    _config "Directory.Packages.props:copy shared:true"
    _shared "$_vm2/vm2.A/Directory.Packages.props" "old block" "A own"
    _target_with_project vm2.A
    _run --quiet vm2.A
    assert_success
    _assert_result Directory.Packages.props "copied shared"
    _assert_restored vm2.A
}

@test "diff-shared: merging a file that affects the lock files restores the projects" {
    _config Directory.Packages.props:merge:true
    _target_with_project vm2.A Directory.Packages.props
    touch "$_tmp/do-merge"
    _run --quiet vm2.A
    assert_success
    _assert_result Directory.Packages.props merged
    _assert_restored vm2.A
}

@test "diff-shared: restores nothing when no file that affects the lock files changes" {
    _config a.txt:copy Directory.Packages.props:copy:true
    _target_with_project vm2.A a.txt
    cp "$_content/Directory.Packages.props" "$_vm2/vm2.A/"
    _run --quiet vm2.A
    assert_success
    _assert_result a.txt copied
    [[ ! -e $_tmp/restored.log ]]
}

@test "diff-shared: restores only the repositories that changed, not the ones after them" {
    _config Directory.Packages.props:copy:true
    _target_with_project vm2.A Directory.Packages.props
    _target_with_project vm2.B
    cp "$_content/Directory.Packages.props" "$_vm2/vm2.B/"
    _run --quiet vm2.A vm2.B
    assert_success
    _assert_restored vm2.A
}

@test "diff-shared: a failed restore fails the run, but not the repositories after it" {
    _config Directory.Packages.props:copy:true
    _target_with_project vm2.A Directory.Packages.props
    _target_with_project vm2.B Directory.Packages.props
    echo vm2.A > "$_tmp/fail-restore"
    _run --quiet vm2.A vm2.B
    assert_failure 1
    assert_output --regexp "Failed to regenerate the lock files in '[^']*vm2\.A'"
    refute_output --regexp "Failed to regenerate the lock files in '[^']*vm2\.B'"
    _assert_count "Failed Repos" 1
    _assert_restored vm2.A vm2.B
}

@test "diff-shared: --no-restore copies the files but does not restore the projects" {
    _config Directory.Packages.props:copy:true
    _target_with_project vm2.A Directory.Packages.props
    _run --quiet --no-restore vm2.A
    assert_success
    _assert_result Directory.Packages.props copied
    [[ ! -e $_tmp/restored.log ]]
}

@test "diff-shared: --dry-run reports the restore without running it" {
    _config Directory.Packages.props:copy:true
    _target_with_project vm2.A Directory.Packages.props
    _run --quiet --dry-run vm2.A
    assert_success
    assert_output --partial "dotnet restore $_vm2/vm2.A/src/App/App.csproj"
    [[ ! -e $_tmp/restored.log ]]
}

@test "diff-shared: --dry-run reports a merge, and the restore after it, without running them" {
    _config Directory.Packages.props:merge:true
    _target_with_project vm2.A Directory.Packages.props
    touch "$_tmp/do-merge"
    _run --quiet --dry-run vm2.A
    assert_success
    assert_output --partial "dotnet restore $_vm2/vm2.A/src/App/App.csproj"
    _assert_result Directory.Packages.props merged
    [[ ! -e $_tmp/restored.log ]]
    run cat "$_vm2/vm2.A/Directory.Packages.props"
    assert_output "target Directory.Packages.props"
}
