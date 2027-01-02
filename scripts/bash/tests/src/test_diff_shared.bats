#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# End-to-end tests for scripts/bash/src/diff-shared.sh: the repository and file loops, the error counts in the summary, and
# the exit code. The functions it calls have their own tests (test_diff_shared_{args,configuration,functions}.bats).
#
# Each test runs the real script on a hermetic, local-only $VM2_REPOS under $BATS_TEST_TMPDIR, with 'curl', 'dotnet',
# and 'gh' stubs first on the PATH: no network, no real SDK, and never the real ~/repos/vm2.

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
[[ ! -e '$_tmp/fail-merge' ]]
STUB
    chmod +x "$_tmp/bin/"*

    cp "$_src_dir"/diff-shared.{config,custom}.schema.json "$_content/"
    _versions "$_content" 10.0.404
    _fake_gh        # by default the script opens a pull request: never with the real 'gh'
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
    make_sandbox_repo --ci-file CI.yaml --tag v1.0.0 "$1"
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
    _origin "$_dir"
}

# Gives a repository an 'origin', a local bare one, and pushes 'main' there.
_origin() {
    make_sandbox_origin "$1" "$_tmp/origins/$(basename "$1").git"
}

# Commits everything in a repository and pushes the current branch.
_push() {
    git -C "$1" add -A
    git -C "$1" commit --quiet -m "chore: more"
    git -C "$1" push --quiet
}

# Prints the current branch of a target repository.
_branch() { git -C "$_vm2/$1" branch --show-current; }

# Runs the script. The answers to its questions come from $_answers; with '--quiet' it takes the defaults.
_run() {
    [[ -d $_vm2/vm2.DevOps/.git ]]   || _commit "$_vm2/vm2.DevOps"
    [[ -d $_vm2/vm2.Templates/.git ]] || _commit "$_vm2/vm2.Templates"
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

@test "diff-shared: a merge tool that fails is an error, not 'merged' and not 'not merged', and nothing is committed" {
    # regression (Copilot): the exit status of the tool was ignored, so a partial merge was committed and pushed
    _config a.txt:merge
    _target vm2.A 10.0.404 a.txt
    _target vm2.B 10.0.404 a.txt
    touch "$_tmp/fail-merge"
    _run --quiet vm2.A                          # fails without changing the file
    assert_failure
    assert_output --partial "failed."
    _assert_result a.txt "merge failed"
    _assert_not_pushed vm2.A

    touch "$_tmp/do-merge"
    _run --quiet vm2.B                          # fails after it has changed the file
    assert_failure
    _assert_result a.txt "merge failed"
    _assert_not_pushed vm2.B
    run git -C "$_vm2/vm2.B" status --porcelain
    assert_output " M a.txt"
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
    _push "$_vm2/vm2.A"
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
    _push "$_vm2/vm2.B"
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

@test "diff-shared: --files-only copies the files but does not restore the projects" {
    _config Directory.Packages.props:copy:true
    _target_with_project vm2.A Directory.Packages.props
    _run --quiet --files-only vm2.A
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

# --- the branch, the commit, the push, and the pull request -----------------------------------------

# The only branch of the run in the origin of the repository $1; fails if there is none, or more than one.
_pushed_branch() {
    local -a _branches
    readarray -t _branches < <(git -C "$_tmp/origins/$1.git" for-each-ref --format='%(refname:short)' 'refs/heads/diff-shared/*')
    [[ ${#_branches[@]} == 1 && -n ${_branches[0]} ]] && echo "${_branches[0]}"
}

# Asserts that nothing from this run is in the origin of the repository $1.
_assert_not_pushed() {
    run git -C "$_tmp/origins/$1.git" for-each-ref 'refs/heads/diff-shared/*'
    assert_output ""
}

# A 'gh' that records its arguments; 'gh pr create' prints a URL, or fails if '$_tmp/fail-pr' exists.
_fake_gh() {
    cat > "$_tmp/bin/gh" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> '$_tmp/gh.log'
case "\$1 \$2" in
    "--version "* ) echo "gh version 99.0.0 (2026-01-01)" ;;
    "pr create"   ) [[ ! -e '$_tmp/fail-pr' ]] || { echo "no permission" >&2; exit 1; }; echo "https://github.com/o/r/pull/1" ;;
esac
STUB
    chmod +x "$_tmp/bin/gh"
}

@test "diff-shared: commits the changes to a new branch, pushes it, stays there, and leaves 'main' as it was" {
    _config a.txt:copy new.txt:copy
    _target vm2.A 10.0.404 a.txt
    local _main
    _main=$(git -C "$_vm2/vm2.A" rev-parse main)
    _run --quiet vm2.A
    assert_success
    local _pushed
    _pushed=$(_pushed_branch vm2.A)
    [[ $_pushed =~ ^diff-shared/[0-9]{4}(-[0-9]{2}){5}$ ]]
    assert_equal "$(_branch vm2.A)" "$_pushed"
    assert_equal "$(git -C "$_vm2/vm2.A" rev-parse main)" "$_main"
    assert_equal "$(git -C "$_vm2/vm2.A" rev-parse 'HEAD~1')" "$_main"
    assert_equal "$(git -C "$_vm2/vm2.A" rev-parse HEAD)" "$(git -C "$_tmp/origins/vm2.A.git" rev-parse "$_pushed")"
    assert_equal "$(git -C "$_vm2/vm2.A" status --porcelain)" ""
    assert_equal "$(git -C "$_vm2/vm2.A" log -1 --format=%s)" "ci: sync the shared files with vm2.Templates"
    run git -C "$_vm2/vm2.A" show --name-only --format= HEAD
    assert_output "a.txt
new.txt"
}

@test "diff-shared: uses the same branch name in every repository" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    _target vm2.B 10.0.404 a.txt
    _run --quiet vm2.A vm2.B
    assert_success
    assert_equal "$(_pushed_branch vm2.A)" "$(_pushed_branch vm2.B)"
}

@test "diff-shared: creates no branch when nothing changes, and returns to the branch it came from" {
    _config a.txt:copy
    _target vm2.A 10.0.404
    cp "$_content/a.txt" "$_vm2/vm2.A/"
    _push "$_vm2/vm2.A"
    git -C "$_vm2/vm2.A" switch --quiet --create feature
    _run --quiet vm2.A
    assert_success
    assert_equal "$(_branch vm2.A)" "feature"
    _assert_not_pushed vm2.A
    run grep "vm2.A | publish | up to date" "$_summary"
    assert_success
}

@test "diff-shared: switches a clean repository from its branch to 'main', and starts from there" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    git -C "$_vm2/vm2.A" switch --quiet --create feature
    echo feature > "$_vm2/vm2.A/feature.txt"
    git -C "$_vm2/vm2.A" add -A
    git -C "$_vm2/vm2.A" commit --quiet -m "feat: feature"
    _run --quiet vm2.A
    assert_success
    assert_equal "$(_branch vm2.A)" "$(_pushed_branch vm2.A)"
    [[ ! -e $_vm2/vm2.A/feature.txt ]]
    assert_equal "$(git -C "$_vm2/vm2.A" log -1 --format=%s feature)" "feat: feature"
}

@test "diff-shared: reads the versions and the configuration of the repository from 'main', not from the branch it was on" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    git -C "$_vm2/vm2.A" switch --quiet --create feature
    echo '{ "action_overrides": { "a.txt": "ignore" } }' > "$_vm2/vm2.A/diff-shared.custom.json"
    git -C "$_vm2/vm2.A" add -A
    git -C "$_vm2/vm2.A" commit --quiet -m "feat: feature"
    _run --quiet vm2.A
    assert_success
    _assert_result a.txt copied
}

@test "diff-shared: pulls 'main' before it starts" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    git clone --quiet "$_tmp/origins/vm2.A.git" "$_tmp/other"
    git -C "$_tmp/other" config user.email "test@test.local"
    git -C "$_tmp/other" config user.name "test"
    echo remote > "$_tmp/other/remote.txt"
    _push "$_tmp/other"
    _run --quiet vm2.A
    assert_success
    [[ -e $_vm2/vm2.A/remote.txt ]]
    assert_equal "$(git -C "$_vm2/vm2.A" rev-parse 'HEAD~1')" "$(git -C "$_tmp/origins/vm2.A.git" rev-parse main)"
}

@test "diff-shared: skips the repositories with uncommitted, untracked, or unpushed changes, and handles the others" {
    _config a.txt:copy
    local _repo
    for _repo in vm2.A vm2.B vm2.C vm2.D; do
        _target "$_repo" 10.0.404 a.txt
    done
    echo mine > "$_vm2/vm2.A/a.txt"
    echo mine > "$_vm2/vm2.B/untracked.txt"
    git -C "$_vm2/vm2.C" commit --quiet --allow-empty -m "chore: unpushed"
    _run --quiet vm2.A vm2.B vm2.C vm2.D
    assert_success
    assert_output --partial "vm2.A' will be skipped: uncommitted changes on 'main'"
    assert_output --partial "vm2.B' will be skipped: uncommitted changes on 'main'"
    assert_output --partial "vm2.C' will be skipped: 'main' has 1 commit(s)"
    for _repo in vm2.A vm2.B vm2.C; do
        assert_equal "$(_branch "$_repo")" "main"
        _assert_not_pushed "$_repo"
    done
    assert_equal "$(cat "$_vm2/vm2.A/a.txt")" "mine"
    [[ -n $(_pushed_branch vm2.D) ]]
}

@test "diff-shared: skips a repository with a detached HEAD, and handles the others" {
    # regression (Copilot): the empty branch name was a bug that ended the whole run
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    _target vm2.B 10.0.404 a.txt
    git -C "$_vm2/vm2.A" switch --quiet --detach
    _run --quiet vm2.A vm2.B
    assert_success
    assert_output --partial "HEAD is detached"
    _assert_not_pushed vm2.A
    run git -C "$_vm2/vm2.A" status --porcelain
    assert_output ""
    run _branch vm2.B
    assert_output --partial "diff-shared/"
}

@test "diff-shared: --in-place edits a repository with a detached HEAD" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    git -C "$_vm2/vm2.A" switch --quiet --detach
    _run --quiet --in-place vm2.A
    assert_success
    _assert_result a.txt copied
    _assert_not_pushed vm2.A
    run _branch vm2.A
    assert_output ""
}

@test "diff-shared: changes nothing if the user does not want to continue without the skipped repositories" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    _target vm2.B 10.0.404 a.txt
    echo mine > "$_vm2/vm2.A/a.txt"
    _answers=$'n\n' _run vm2.A vm2.B
    assert_success
    assert_output --partial "Nothing was changed."
    assert_equal "$(_branch vm2.B)" "main"
    assert_equal "$(cat "$_vm2/vm2.B/a.txt")" "target a.txt"
}

@test "diff-shared: leaves the changes uncommitted on the new branch after an error" {
    _config a.txt:copy b.txt:copy
    _target vm2.A 10.0.404 a.txt b.txt
    chmod a-w "$_vm2/vm2.A/a.txt"
    _run --quiet vm2.A
    assert_failure 1
    [[ $(_branch vm2.A) == diff-shared/* ]]
    _assert_not_pushed vm2.A
    assert_equal "$(git -C "$_vm2/vm2.A" status --porcelain)" " M b.txt"
}

@test "diff-shared: commits the regenerated lock files, and commits nothing when the restore fails" {
    _config Directory.Packages.props:copy:true
    _target_with_project vm2.A Directory.Packages.props
    _target_with_project vm2.B Directory.Packages.props
    sed -i 's|^    here=|    echo regenerated > "$(dirname "$2")/packages.lock.json"\n&|' "$_tmp/bin/dotnet"
    echo vm2.B > "$_tmp/fail-restore"
    _run --quiet vm2.A vm2.B
    assert_failure 1
    _assert_not_pushed vm2.B
    run git -C "$_vm2/vm2.A" show --name-only --format= HEAD
    assert_output "Directory.Packages.props
src/App/packages.lock.json"
}

@test "diff-shared: a failed push fails the run, and keeps the commit" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    printf '#!/bin/bash\nexit 1\n' > "$_tmp/origins/vm2.A.git/hooks/pre-receive"
    chmod +x "$_tmp/origins/vm2.A.git/hooks/pre-receive"
    git -C "$_tmp/origins/vm2.A.git" config core.hooksPath "$_tmp/origins/vm2.A.git/hooks"   # the sandbox disables hooks
    _run --quiet vm2.A
    assert_failure 1
    assert_output --partial "Failed to push"
    _assert_count "Failed Repos" 1
    assert_equal "$(git -C "$_vm2/vm2.A" log -1 --format=%s)" "ci: sync the shared files with vm2.Templates"
}

@test "diff-shared: two targets in the same repository make one branch and one commit" {
    _config a.txt:copy
    mkdir -p "$_vm2/vm2.A/one" "$_vm2/vm2.A/two"
    touch "$_vm2/vm2.A/one/x" "$_vm2/vm2.A/two/x"
    _target vm2.A 10.0.404
    _run --quiet "$_vm2/vm2.A/one" "$_vm2/vm2.A/two"
    assert_success
    assert_equal "$(_branch vm2.A)" "$(_pushed_branch vm2.A)"
    assert_equal "$(git -C "$_vm2/vm2.A" rev-list --count main..HEAD)" 1
}

@test "diff-shared: a directory that is not a Git repository yet is only edited" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    rm -rf "$_vm2/vm2.A/.git"
    _run --quiet vm2.A
    assert_success
    _assert_result a.txt copied
    [[ ! -e $_vm2/vm2.A/.git ]]
}

@test "diff-shared: --in-place edits a repository on its branch, dirty or not, and publishes the ones on a clean 'main'" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    _target vm2.B 10.0.404 a.txt
    _target vm2.C 10.0.404 a.txt
    git -C "$_vm2/vm2.A" switch --quiet --create feature
    echo mine > "$_vm2/vm2.A/mine.txt"
    echo mine > "$_vm2/vm2.C/mine.txt"
    _run --quiet --in-place vm2.A vm2.B vm2.C
    assert_success
    assert_equal "$(_branch vm2.A)" "feature"
    assert_equal "$(git -C "$_vm2/vm2.A" status --porcelain)" " M a.txt
?? mine.txt"
    _assert_not_pushed vm2.A
    [[ -n $(_pushed_branch vm2.B) ]]
    assert_equal "$(cat "$_vm2/vm2.C/a.txt")" "target a.txt"     # a dirty 'main' is skipped
}

@test "diff-shared: --files-only edits the files in any state of the repository, and runs no Git operations" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    echo mine > "$_vm2/vm2.A/mine.txt"
    _run --quiet --files-only vm2.A
    assert_success
    assert_equal "$(_branch vm2.A)" "main"
    assert_equal "$(git -C "$_vm2/vm2.A" status --porcelain)" " M a.txt
?? mine.txt"
    run grep "## Repositories" "$_summary"     # every row would say the same
    assert_failure
}

@test "diff-shared: --diff compares the files of the current branch, dirty or not, and does not switch" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    git -C "$_vm2/vm2.A" switch --quiet --create feature
    echo mine > "$_vm2/vm2.A/a.txt"
    _run --quiet --diff vm2.A
    assert_success
    _assert_result a.txt copy
    assert_equal "$(_branch vm2.A)" "feature"
    assert_equal "$(git -C "$_vm2/vm2.A" status --porcelain)" " M a.txt"
}

@test "diff-shared: --dry-run prints every Git command, changes nothing, and says which branch it compares" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    git -C "$_vm2/vm2.A" switch --quiet --create feature
    _run --quiet --dry-run vm2.A
    assert_success
    assert_output --partial "this dry run compares the files there"
    assert_output --partial "switch main"
    assert_output --partial "switch -c diff-shared/"
    assert_output --partial "push --set-upstream origin diff-shared/"
    assert_output --partial "gh pr create"
    assert_output --partial "the real run would commit the changes here"
    assert_equal "$(_branch vm2.A)" "feature"
    assert_equal "$(git -C "$_vm2/vm2.A" status --porcelain)" ""
    _assert_not_pushed vm2.A
    run grep "would commit the changes to 'diff-shared/.*' and push it, and open a pull request" "$_summary"
    assert_success
    run grep "pr create" "$_tmp/gh.log"
    assert_failure
}

@test "diff-shared: opens a pull request by default, without a review, and reports its URL" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    _run --quiet vm2.A
    assert_success
    run grep "vm2.A | publish | pushed to 'diff-shared/.*', pull request: https://github.com/o/r/pull/1 |" "$_summary"
    assert_success
    run cat "$_tmp/gh.log"
    assert_line --partial "pr create --head $(_pushed_branch vm2.A) --title ci: sync the shared files with vm2.Templates"
    assert_line '- `a.txt`'
    refute_output --partial "reviewer"
}

@test "diff-shared: --no-pr pushes the branch without a pull request, and 'gh' is not needed" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    printf '#!/bin/bash\necho called >> "%s"\nexit 1\n' "$_tmp/gh.log" > "$_tmp/bin/gh"
    chmod +x "$_tmp/bin/gh"
    _run --quiet --no-pr vm2.A
    assert_success
    [[ -n $(_pushed_branch vm2.A) ]]
    [[ ! -e $_tmp/gh.log ]]
}

@test "diff-shared: without a working 'gh', a run that would open pull requests stops before it changes anything" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    printf '#!/bin/bash\nexit 1\n' > "$_tmp/bin/gh"
    _run --quiet vm2.A
    assert_failure
    assert_output --partial "Failed to get the version of 'gh'"
    assert_equal "$(_branch vm2.A)" "main"
    assert_equal "$(cat "$_vm2/vm2.A/a.txt")" "target a.txt"
    _assert_not_pushed vm2.A
}

@test "diff-shared: a failed pull request is a warning: the branch is already pushed" {
    touch "$_tmp/fail-pr"
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    _run --quiet vm2.A
    assert_success
    assert_output --partial "no permission"
    assert_output --partial "opening a pull request failed"
    _pushed_branch vm2.A
}

@test "diff-shared: never switches vm2.Templates, which this run reads the shared files from" {
    _config a.txt:copy
    _target vm2.A 10.0.404 a.txt
    _commit "$_vm2/vm2.Templates"
    _origin "$_vm2/vm2.Templates"
    git -C "$_vm2/vm2.Templates" switch --quiet --create feature
    _run --quiet --current-branch vm2.Templates vm2.A
    assert_success
    assert_output --partial "vm2.Templates' will be skipped: this run uses its files"
    assert_equal "$(_branch vm2.Templates)" "feature"
    [[ -n $(_pushed_branch vm2.A) ]]
}
