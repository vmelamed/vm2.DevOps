# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This file is intended to be loaded by the bats tests, not executed directly.

# A clone of a bare 'origin', on 'main' and identical to it.
_clone_repo() {
    local _bare="$BATS_TEST_TMPDIR/origin.git" _repo="$BATS_TEST_TMPDIR/clone"
    git init -q --bare -b main "$_bare"
    git init -q -b main "$BATS_TEST_TMPDIR/seed"
    git -C "$BATS_TEST_TMPDIR/seed" config user.email test@example.invalid
    git -C "$BATS_TEST_TMPDIR/seed" config user.name test
    echo one > "$BATS_TEST_TMPDIR/seed/file.txt"
    git -C "$BATS_TEST_TMPDIR/seed" add -A && git -C "$BATS_TEST_TMPDIR/seed" commit -q -m init
    git -C "$BATS_TEST_TMPDIR/seed" push -q "$_bare" main
    git clone -q "$_bare" "$_repo"
    git -C "$_repo" config user.email test@example.invalid
    git -C "$_repo" config user.name test
}
