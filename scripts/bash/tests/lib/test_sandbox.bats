#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Tests for scripts/bash/tests/helpers/sandbox.bash, the hermetic git repositories of the other tests.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

declare BATS_TEST_TMPDIR

setup() {
    _repo="$BATS_TEST_TMPDIR/repo"
}

# --- make_sandbox_repo ----------------------------------------------------------------------------

@test "make_sandbox_repo: creates the directory, a repository on 'main', and commits the files already in it" {
    mkdir -p "$_repo"
    echo one > "$_repo/file.txt"

    make_sandbox_repo "$_repo"

    run git -C "$_repo" branch --show-current
    assert_output 'main'
    run git -C "$_repo" log --format=%s
    assert_output 'chore: initial commit'
    run git -C "$_repo" status --porcelain
    assert_output ''
    run git -C "$_repo" ls-files
    assert_output 'file.txt'
}

@test "make_sandbox_repo: an empty directory gets an empty commit" {
    make_sandbox_repo "$_repo"

    run git -C "$_repo" rev-list --count HEAD
    assert_output '1'
}

@test "make_sandbox_repo: writes the hermetic local configuration" {
    make_sandbox_repo "$_repo"

    run git -C "$_repo" config --local --get-regexp '^(user\.|core\.hookspath|commit\.gpgsign|tag\.gpgsign)'
    assert_line 'user.email test@test.local'
    assert_line 'user.name test'
    assert_line 'core.hookspath /dev/null'
    assert_line 'commit.gpgsign false'
    assert_line 'tag.gpgsign false'
}

@test "make_sandbox_repo: a global core.hooksPath does not run, so a rejecting hook cannot fail a commit" {
    mkdir -p "$BATS_TEST_TMPDIR/hooks"
    printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/hooks/commit-msg"
    chmod +x "$BATS_TEST_TMPDIR/hooks/commit-msg"
    printf '[core]\n\thooksPath = %s\n' "$BATS_TEST_TMPDIR/hooks" > "$BATS_TEST_TMPDIR/gitconfig"

    GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" make_sandbox_repo "$_repo"

    run git -C "$_repo" rev-list --count HEAD
    assert_output '1'
}

@test "make_sandbox_repo: --ci, --tag, and --message" {
    make_sandbox_repo --ci --tag v1.0.0 --message 'chore: init' "$_repo"

    run cat "$_repo/.github/workflows/ci.yaml"
    assert_output 'name: CI'
    run git -C "$_repo" tag --points-at HEAD
    assert_output 'v1.0.0'
    run git -C "$_repo" log --format=%s
    assert_output 'chore: init'
}

@test "make_sandbox_repo: --ci-file names the workflow file" {
    make_sandbox_repo --ci-file CI.yaml "$_repo"

    run git -C "$_repo" ls-files
    assert_output '.github/workflows/CI.yaml'
}

@test "make_sandbox_repo: --no-commit leaves an unborn 'main' with the files uncommitted" {
    mkdir -p "$_repo"
    echo one > "$_repo/file.txt"

    make_sandbox_repo --no-commit "$_repo"

    run git -C "$_repo" rev-parse --verify --quiet HEAD
    assert_failure
    run git -C "$_repo" symbolic-ref --short HEAD
    assert_output 'main'
    run git -C "$_repo" config --local user.name
    assert_output 'test'
}

@test "make_sandbox_repo: fails on an unknown option or a missing directory" {
    run make_sandbox_repo --bogus "$_repo"
    assert_failure 2
    assert_output --partial "unknown option '--bogus'"

    run make_sandbox_repo --ci
    assert_failure 2
    assert_output --partial 'the directory is missing'
}

# --- make_sandbox_origin / make_sandbox_clone -----------------------------------------------------

@test "make_sandbox_origin: pushes 'main' and the tags, and 'main' tracks 'origin/main'" {
    make_sandbox_repo --tag v1.0.0 "$_repo"

    make_sandbox_origin "$_repo" "$BATS_TEST_TMPDIR/origin.git"

    run git -C "$_repo" rev-parse --abbrev-ref main@{upstream}
    assert_output 'origin/main'
    run git -C "$BATS_TEST_TMPDIR/origin.git" tag
    assert_output 'v1.0.0'
    run git -C "$BATS_TEST_TMPDIR/origin.git" config core.hooksPath
    assert_output '/dev/null'
}

@test "make_sandbox_clone: clones the repository and writes the hermetic configuration into the clone" {
    make_sandbox_repo "$_repo"
    make_sandbox_origin "$_repo" "$BATS_TEST_TMPDIR/origin.git"

    make_sandbox_clone "$BATS_TEST_TMPDIR/origin.git" "$BATS_TEST_TMPDIR/clone"

    run git -C "$BATS_TEST_TMPDIR/clone" rev-parse HEAD
    assert_output "$(git -C "$_repo" rev-parse HEAD)"
    run git -C "$BATS_TEST_TMPDIR/clone" config --local user.email
    assert_output 'test@test.local'
}
