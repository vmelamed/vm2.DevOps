# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This file is intended to be loaded by the bats tests, not executed directly.

# Hermetic git repositories for the tests. setup.bash loads this file, so every test file has these functions.
#
# A sandbox repository must behave the same on every machine. Git reads the user's global configuration (~/.gitconfig) and
# the system one too, and a test cannot avoid that: the 'env -i' subshells keep $HOME. So each sandbox repository gets
# its own local configuration, which overrides both:
#   - user.name, user.email:  committing needs them, and CI runners have none
#   - core.hooksPath:         /dev/null, so no hook from a global or system core.hooksPath runs (e.g. the vm2 commit-msg
#                             hook, which would reject the tests' commit messages)
#   - commit.gpgsign, tag.gpgsign: false, so a global signing setup never asks for a key
#   - init.defaultBranch does not matter: every repository here is created with '--initial-branch=main'
#
# 'git init' and 'git clone' run before the repository has a configuration, and may already run a hook (e.g.
# 'reference-transaction' when they create HEAD), so they also get '-c core.hooksPath=/dev/null'.
#
# Every step returns on failure: a test may call these functions in a condition, where errexit is off, and a later step
# that succeeds must not hide an earlier failure.
#
# The functions use 'git' only: they need nothing from the vm2 library.

# Writes the hermetic local configuration (see above) into the git repository $1, a working tree or a bare one.
sandbox_git_config() {
    local _dir=$1
    git -C "$_dir" config user.email test@test.local &&
    git -C "$_dir" config user.name test &&
    git -C "$_dir" config core.hooksPath /dev/null &&
    git -C "$_dir" config commit.gpgsign false &&
    git -C "$_dir" config tag.gpgsign false
}

# Creates a hermetic git repository on 'main' in the directory $dir, and commits everything already in it.
#
# make_sandbox_repo [--ci] [--ci-file <file>] [--tag <tag>] [--message <msg>] [--no-commit] <dir>
#   --ci              also creates .github/workflows/ci.yaml with 'name: CI', which the vm2 repository checks require
#   --ci-file <file>  the same, with another file name, e.g. 'CI.yaml'
#   --tag <tag>       tags the initial commit, e.g. a stable tag 'v1.0.0', which some vm2 checks require
#   --message <msg>   the message of the initial commit (default: 'chore: initial commit')
#   --no-commit       only 'git init' and the configuration: no files are added, nothing is committed
#   <dir>             created if missing; files already in it are committed. An empty directory gets an empty commit
make_sandbox_repo() {
    local _ci_file='' _tag='' _message='chore: initial commit' _commit=true _dir=''

    while (( $# > 0 )); do
        case $1 in
            --ci )        _ci_file='ci.yaml'; shift ;;
            --ci-file )   (( $# >= 2 )) || { echo "make_sandbox_repo: missing value for '$1'" >&2; return 2; }
                          _ci_file=$2;   shift 2 ;;
            --tag )       (( $# >= 2 )) || { echo "make_sandbox_repo: missing value for '$1'" >&2; return 2; }
                          _tag=$2;       shift 2 ;;
            --message )   (( $# >= 2 )) || { echo "make_sandbox_repo: missing value for '$1'" >&2; return 2; }
                          _message=$2;   shift 2 ;;
            --no-commit ) _commit=false; shift ;;
            -* )          echo "make_sandbox_repo: unknown option '$1'" >&2; return 2 ;;
            * )           _dir=$1;       shift ;;
        esac
    done
    [[ -n $_dir ]] || { echo "make_sandbox_repo: the directory is missing" >&2; return 2; }

    mkdir -p -- "$_dir"                                                       || return
    git -c core.hooksPath=/dev/null -C "$_dir" init --quiet --initial-branch=main || return
    sandbox_git_config "$_dir"                                                || return

    if [[ -n $_ci_file ]]; then
        mkdir -p -- "$_dir/.github/workflows"                                 || return
        echo "name: CI" > "$_dir/.github/workflows/$_ci_file"                 || return
    fi

    $_commit || return 0

    git -C "$_dir" add -A                                                     || return
    git -C "$_dir" commit --quiet --allow-empty -m "$_message"                || return
    [[ -z $_tag ]] || git -C "$_dir" tag "$_tag"
}

# Creates a hermetic bare repository on 'main' at $2, adds it as the 'origin' of the repository $1, and pushes 'main' and
# the tags there, with 'main' tracking 'origin/main'.
#
# make_sandbox_origin <repo> <bare-dir>
make_sandbox_origin() {
    local _repo=$1 _bare=$2

    mkdir -p -- "$_bare"                                                         || return
    git -c core.hooksPath=/dev/null init --quiet --bare --initial-branch=main "$_bare" || return
    sandbox_git_config "$_bare"                                                  || return
    git -C "$_repo" remote add origin "$_bare"                                   || return
    git -C "$_repo" push --quiet --set-upstream origin main --tags
}

# Clones the repository $1 into $2 and writes the hermetic configuration into the clone.
#
# make_sandbox_clone <origin> <dir>
make_sandbox_clone() {
    local _origin=$1 _dir=$2

    git clone --quiet --config core.hooksPath=/dev/null -- "$_origin" "$_dir" 2> /dev/null || return
    sandbox_git_config "$_dir"
}
