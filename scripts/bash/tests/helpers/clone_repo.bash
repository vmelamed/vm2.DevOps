# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This file is intended to be loaded by the bats tests, not executed directly.

# A clone of a bare 'origin', on 'main' and identical to it.
_clone_repo() {
    local _bare="$BATS_TEST_TMPDIR/origin.git" _repo="$BATS_TEST_TMPDIR/clone"
    mkdir -p "$BATS_TEST_TMPDIR/seed"
    echo one > "$BATS_TEST_TMPDIR/seed/file.txt"
    make_sandbox_repo --message init "$BATS_TEST_TMPDIR/seed"
    make_sandbox_origin "$BATS_TEST_TMPDIR/seed" "$_bare"
    make_sandbox_clone "$_bare" "$_repo"
}
