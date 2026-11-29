#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Characterization tests for the tier-A (is_*/has_*) predicates in scripts/bash/lib/_predicates.sh,
# as they behave TODAY -- written before the tier-4 predicate/validator convention refactor so the
# refactor has a safety net. Every predicate here must: validate its own formal argument count via
# `bug`/`exit_if_has_bugs` (never `error()`), and always return 0/1 -- never anything else.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

# ShellCheck can't see that '../helpers/setup' transplants these into this file's scope at load
# time. '-g' is required, not just '-x'/'-xi': bats sources this file's top-level code from
# inside a function frame, so a scope-less 'declare' means "local", and bash refuses to
# shadow-declare a local with the same name as an existing readonly global (which is exactly
# what these are, post-transplant). See feedback_bats_declare_g_readonly memory for the full
# root-cause writeup.
declare -gx lib_dir

declare -gx failure
declare -gx negative
declare -gx err_invalid_arguments
declare -gx err_invalid_nameref
declare -gx err_argument_value

# --- is_variable_name ---------------------------------------------------------------------------

@test "is_variable_name: accepts a valid identifier" {
    run is_variable_name "my_var1"
    assert_success
}

@test "is_variable_name: rejects a string starting with a digit" {
    run is_variable_name "1abc"
    assert_failure "$failure"
}

@test "is_variable_name: rejects a string with a dash" {
    run is_variable_name "my-var"
    assert_failure "$failure"
}

@test "is_variable_name: bug-exits with no arguments" {
    run is_variable_name
    assert_failure "$err_invalid_arguments"
}

# --- is_variable -------------------------------------------------------------------------

@test "is_variable: true for a declared variable" {
    declare foo=bar
    run is_variable foo
    assert_success
}

@test "is_variable: false for an undeclared name" {
    run is_variable definitely_not_declared_xyz
    assert_failure "$failure"
}

@test "is_variable: true for a declared variable without a value, and for a readonly" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare no_value; declare -r ro=1; declare -a arr
                 for v in no_value ro arr; do is_variable \$v || echo \"not a variable: \$v\"; done"
    assert_success
    assert_output ''
}

@test "is_variable: false for a nameref with a target; true for one without (it is not 'set')" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare target=1; declare -n ref=target; declare -n unbound
                 is_variable ref     && echo 'ref is a variable'
                 is_variable unbound && echo 'unbound is a variable'
                 true"
    assert_success
    assert_output 'unbound is a variable'
}

# --- is_nameref -----------------------------------------------------------------------------------

@test "is_nameref: true for a nameref with a target, global or local, whatever the target's kind" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare -r ro=1; declare rw=1; declare -A map=()
                 declare -n to_ro=ro; declare -n to_rw=rw; declare -n to_map=map; declare -n to_ref=to_rw
                 declare -n to_nothing=no_such_variable
                 f() { local -n __local_ref=rw; is_nameref __local_ref || echo 'not a nameref: __local_ref'; }
                 for v in to_ro to_rw to_map to_ref to_nothing; do is_nameref \$v || echo \"not a nameref: \$v\"; done
                 f"
    assert_success
    assert_output ''
}

@test "is_nameref: false for a plain variable, an array, an unbound nameref, an undeclared and an invalid name" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare s=1; declare -a arr=(1); declare -A map=([k]=v); declare -n unbound
                 for v in s arr map unbound no_such_variable 1bad my-var; do is_nameref \$v && echo \"nameref: \$v\"; done
                 true"
    assert_success
    assert_output ''
}

@test "is_nameref: does not depend on the caller's nocasematch" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare rw=1; declare -n ref=rw
                 shopt -s nocasematch
                 is_nameref ref || echo 'ref is not a nameref'
                 is_nameref rw  && echo 'rw is a nameref'
                 true"
    assert_success
    assert_output ''
}

@test "is_nameref: bug-exits with a wrong argument count" {
    run is_nameref
    assert_failure "$err_invalid_arguments"
    run is_nameref a b
    assert_failure "$err_invalid_arguments"
}

# --- is_mutable --------------------------------------------------------------------------

@test "is_mutable: true for writable variables of every kind, with or without a value" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare s=1; declare unset_s; declare -i i=1; declare -x x=1; declare -l l=a; declare -u u=A
                 declare -a a=(1); declare -a unset_a; declare -A m=([k]=v); declare -A unset_m
                 for v in s unset_s i x l u a unset_a m unset_m; do is_mutable \$v || echo \"not mutable: \$v\"; done"
    assert_success
    assert_output ''
}

@test "is_mutable: false for readonly variables of every kind" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare -r s=1; declare -ri i=1; declare -rx x=1; declare -ra a=(1); declare -rA m=([k]=v)
                 readonly by_command=1
                 for v in s i x a m by_command UID; do is_mutable \$v && echo \"mutable: \$v\"; done; true"
    assert_success
    assert_output ''
}

@test "is_mutable: sees the caller's locals through dynamic scope" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 f() { local -r ro=1; local rw=1; is_mutable ro && echo 'ro is mutable'; is_mutable rw || echo 'rw is not mutable'; }
                 f; true"
    assert_success
    assert_output ''
}

@test "is_mutable: false for an undeclared name and for an invalid name" {
    run is_mutable definitely_not_declared_xyz
    assert_failure "$negative"
    run is_mutable "1bad"
    assert_failure "$negative"
    run is_mutable "my-var"
    assert_failure "$negative"
}

@test "is_mutable: does not depend on, and does not change, the caller's nocasematch" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 shopt -s nocasematch
                 declare -A m; declare -rA rm=([k]=v)
                 is_mutable m || echo 'm is not mutable'
                 is_mutable rm && echo 'rm is mutable'
                 shopt -q nocasematch || echo 'nocasematch was reset'
                 true"
    assert_success
    assert_output ''
}

@test "is_mutable: false for a nameref, whatever its target" {
    # regression (Copilot): a nameref to a readonly target used to pass, and the write through it
    # then failed with bash's 'readonly variable' instead of a bug report at the call site
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare -r ro=1; declare rw=1; declare -a arr=()
                 declare -n to_ro=ro; declare -n to_rw=rw; declare -n to_arr=arr; declare -n to_ref=to_rw
                 declare -n unbound
                 f() { local -n __local_ref=rw; is_mutable __local_ref && echo 'mutable: __local_ref'; }
                 for v in to_ro to_rw to_arr to_ref unbound; do is_mutable \$v && echo \"mutable: \$v\"; done
                 f; true"
    assert_success
    assert_output ''
}

@test "is_mutable: true for the name a nameref resolves to (the forwarding form)" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare rw=1
                 f() { local -n __out=\$1; is_mutable \"\${!__out}\" && echo \"mutable: \${!__out}\"; }
                 f rw"
    assert_success
    assert_output 'mutable: rw'
}

@test "is_mutable: bug-exits with a wrong argument count" {
    run is_mutable
    assert_failure "$err_invalid_arguments"
    run is_mutable a b
    assert_failure "$err_invalid_arguments"
}

# --- is_indexed_array / is_associative_array / is_array ------------------

@test "is_indexed_array: true for an indexed array" {
    # shellcheck disable=SC2190 # Elements in associative arrays need index, e.g. array=( [index]=value ) .
    declare -a arr=(a b c)
    run is_indexed_array arr
    assert_success
}

@test "is_indexed_array: false for an associative array" {
    declare -A arr=([a]=1)
    run is_indexed_array arr
    assert_failure "$failure"
}

@test "is_associative_array: true for an associative array" {
    declare -A arr=([a]=1)
    run is_associative_array arr
    assert_success
}

@test "is_associative_array: false for an indexed array" {
    # shellcheck disable=SC2190 # Elements in associative arrays need index, e.g. array=( [index]=value ) .
    declare -a arr=(a b c)
    run is_associative_array arr
    assert_failure "$failure"
}

@test "is_indexed_array, is_associative_array: tell -a from -A even when the caller matches case-insensitively, and keep the caller's mode" {
    # regression: under 'nocasematch', '^declare\ -a' also matched 'declare -A'
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare -a indexed=(a b) && declare -A assoc=([a]=1)
                 set_case_insensitive
                 is_indexed_array assoc     && echo 'assoc is indexed'
                 is_associative_array indexed && echo 'indexed is associative'
                 is_indexed_array indexed   && echo 'indexed ok'
                 is_associative_array assoc && echo 'assoc ok'
                 is_case_sensitive          || echo 'still case-insensitive'"
    assert_success
    assert_output "indexed ok
assoc ok
still case-insensitive"
}

@test "is_associative_array: does not recurse/hang (regression for the save_state cycle)" {
    declare -A arr=([a]=1)
    run --separate-stderr timeout 5 bash -c '
        # shellcheck disable=SC2154 # lib_dir is referenced but not assigned.
        source "'"$lib_dir"'/core.sh" --no-trap > /dev/null 2>&1
        declare -A arr=([a]=1)
        is_associative_array arr
    '
    assert_success
}

# shellcheck disable=SC2034 # idx appears unused. Verify use (or export if used externally).
@test "is_array: true for either an indexed or an associative array" {
    declare -a idx=(a b c)
    declare -A assoc=([a]=1)
    run is_array idx
    assert_success
    run is_array assoc
    assert_success
}

@test "is_array: false for a plain scalar" {
    declare foo=bar
    run is_array foo
    assert_failure "$failure"
}

@test "is_indexed_array, is_associative_array, is_array: true for every declared kind, readonly and without a value included" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare -a a=(1); declare -ar ra=(1); declare -ai ia=(1); declare -ax xa=(1); declare -a no_value_a
                 declare -A m=([k]=v); declare -Ar rm=([k]=v); declare -Ai im=([k]=1); declare -A no_value_m
                 for v in a ra ia xa no_value_a; do
                     is_indexed_array \$v     || echo \"not indexed: \$v\"
                     is_associative_array \$v && echo \"associative: \$v\"
                     is_array \$v             || echo \"not an array: \$v\"
                 done
                 for v in m rm im no_value_m; do
                     is_associative_array \$v || echo \"not associative: \$v\"
                     is_indexed_array \$v     && echo \"indexed: \$v\"
                     is_array \$v             || echo \"not an array: \$v\"
                 done
                 true"
    assert_success
    assert_output ''
}

@test "is_indexed_array, is_associative_array, is_array: false for a nameref to an array" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare -a a=(1); declare -A m=([k]=v); declare -n to_a=a; declare -n to_m=m; declare -n unbound
                 f() { local -n __local_a=a; is_indexed_array __local_a && echo 'indexed: __local_a'; }
                 for v in to_a to_m unbound; do
                     is_indexed_array \$v     && echo \"indexed: \$v\"
                     is_associative_array \$v && echo \"associative: \$v\"
                     is_array \$v             && echo \"array: \$v\"
                 done
                 f; true"
    assert_success
    assert_output ''
}

@test "is_array: false for scalars of every kind, also under nocasematch" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
                 declare s=1; declare -i i=1; declare -r r=1; declare -l l=a; declare -u u=A; declare -x x=1
                 declare -a a=(1); declare -A m=([k]=v)
                 shopt -s nocasematch
                 for v in s i r l u x; do is_array \$v && echo \"array: \$v\"; done
                 is_array a || echo 'a is not an array'
                 is_array m || echo 'm is not an array'
                 shopt -q nocasematch || echo 'nocasematch was reset'
                 true"
    assert_success
    assert_output ''
}

# --- is_empty_array -------------------------------------------------------------------------------

@test "is_empty_array: true for an empty indexed array" {
    declare -a arr=()
    run is_empty_array arr
    assert_success
}

@test "is_empty_array: false for a non-empty array" {
    # shellcheck disable=SC2034
    # shellcheck disable=SC2190
    declare -a arr=(a)
    run is_empty_array arr
    assert_failure "$failure"
}

@test "is_empty_array: true under 'set -u' for a declared but unassigned array (regression: unbound variable)" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; set -u; declare -a arr; declare -A map; is_empty_array arr && is_empty_array map"
    assert_success
    refute_output --partial "unbound variable"
}

@test "is_empty_array: false for a filled associative array, and for an array holding only an empty string" {
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -A map=([k]=v); is_empty_array map"
    assert_failure
    run bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; declare -a arr=(''); is_empty_array arr"
    assert_failure
}

@test "is_empty_array: bug-exits when the name is not an array" {
    # shellcheck disable=SC2034
    declare foo=bar
    run is_empty_array foo
    assert_failure "$err_invalid_nameref"
}

# --- is_function -------------------------------------------------------------------------

@test "is_function: true for a defined function" {
    run is_function is_boolean
    assert_success
}

@test "is_function: false for a name that is not a function" {
    run is_function definitely_not_a_function_xyz
    assert_failure "$failure"
}

# --- is_boolean -------------------------------------------------------------------------------

@test "is_boolean: accepts true and false" {
    run is_boolean true
    assert_success
    run is_boolean false
    assert_success
}

@test "is_boolean: rejects anything else" {
    run is_boolean maybe
    assert_failure "$failure"
    run is_boolean "True"
    assert_failure "$failure"
}

@test "is_boolean: bug-exits with no arguments" {
    run is_boolean
    assert_failure "$err_invalid_arguments"
}

# --- is_natural / is_non_negative / is_positive / is_non_positive / is_negative / is_integer -----

@test "is_natural: accepts positive integers, rejects zero and negatives" {
    run is_natural 5
    assert_success
    run is_natural 0
    assert_failure "$failure"
    run is_natural -5
    assert_failure "$failure"
}

@test "is_non_negative: accepts zero and positive integers, rejects negatives" {
    run is_non_negative 0
    assert_success
    run is_non_negative 5
    assert_success
    run is_non_negative -1
    assert_failure "$failure"
}

@test "is_positive: accepts a leading plus, rejects zero" {
    run is_positive "+5"
    assert_success
    run is_positive 0
    assert_failure "$failure"
}

@test "is_non_positive: accepts zero and negatives, rejects positives" {
    run is_non_positive 0
    assert_success
    run is_non_positive -5
    assert_success
    run is_non_positive 5
    assert_failure "$failure"
}

@test "is_negative: accepts negative integers only" {
    run is_negative -5
    assert_success
    run is_negative 5
    assert_failure "$failure"
    run is_negative 0
    assert_failure "$failure"
}

@test "is_integer: accepts signed and unsigned whole numbers, rejects decimals" {
    run is_integer 5
    assert_success
    run is_integer -5
    assert_success
    run is_integer "+5"
    assert_success
    run is_integer 5.5
    assert_failure "$failure"
}

# Bash arithmetic reads a leading zero as octal: $(( 08 )) fails ("value too great for base") and $(( 010 )) is 8. Every
# caller of these predicates uses the value in arithmetic, so they accept only canonical decimal (Copilot, PR #59).
@test "numeric predicates: reject leading zeros" {
    local _predicate _value
    for _predicate in is_natural is_positive is_non_negative is_integer is_exit_code; do
        for _value in 08 010 007 +08 00; do
            run "$_predicate" "$_value"
            assert_failure "$failure"
        done
    done
    for _predicate in is_negative is_non_positive is_integer; do
        for _value in -08 -010 -00; do
            run "$_predicate" "$_value"
            assert_failure "$failure"
        done
    done
}

@test "numeric predicates: accept canonical numbers that contain zeros" {
    local _value
    for _value in 10 100 105; do
        run is_natural "$_value";  assert_success
        run is_integer "-$_value"; assert_success
    done
    for _value in 0 +0 -0; do
        run is_non_negative "$_value"; assert_success
        run is_non_positive "$_value"; assert_success
        run is_integer "$_value";      assert_success
    done
}

@test "is_decimal: rejects a leading zero in the whole part, but not zeros in the fraction" {
    run is_decimal 0.5
    assert_success
    run is_decimal 10.05
    assert_success
    run is_decimal 00.5
    assert_failure "$failure"
    run is_decimal 08.5
    assert_failure "$failure"
}

@test "is_exit_code: accepts 0-255, rejects out of range" {
    run is_exit_code 0
    assert_success
    run is_exit_code 255
    assert_success
    run is_exit_code 256
    assert_failure "$failure"
    run is_exit_code -1
    assert_failure "$failure"
}

# --- is_decimal -------------------------------------------------------------------------------

@test "is_decimal: accepts integers and decimals" {
    run is_decimal 5
    assert_success
    run is_decimal 5.5
    assert_success
    run is_decimal -5.5
    assert_success
}

@test "is_decimal: rejects non-numeric input" {
    run is_decimal "abc"
    assert_failure "$failure"
}

# --- is_base64 -------------------------------------------------------------------------------

@test "is_base64: accepts valid base64" {
    run is_base64 "aGVsbG8="
    assert_success
}

@test "is_base64: rejects invalid base64" {
    run is_base64 "not base64!!"
    assert_failure "$failure"
}

# --- is_in -------------------------------------------------------------------------------

@test "is_in: true when the value is among the options" {
    run is_in "green" "red" "green" "blue"
    assert_success
}

@test "is_in: false when the value is not among the options" {
    run is_in "yellow" "red" "green" "blue"
    assert_failure "$failure"
}

@test "is_in: false for an empty option list (no options is a valid, empty set)" {
    run is_in "anything"
    assert_failure "$failure"
}

@test "is_in: bug-exits with no arguments" {
    run is_in
    assert_failure "$err_invalid_arguments"
}

@test "is_in: case-sensitive -- a value that differs only in case is not found" {
    run is_in "GREEN" "red" "green" "blue"
    assert_failure "$failure"
}

# --- is_in_i ------------------------------------------------------------------------------

@test "is_in_i: true when the value is among the options, ignoring case" {
    run is_in_i "green" "red" "green" "blue"
    assert_success
    run is_in_i "GREEN" "red" "green" "blue"
    assert_success
    run is_in_i "green" "RED" "GrEeN" "BLUE"
    assert_success
}

@test "is_in_i: false when the value is not among the options in any case" {
    run is_in_i "yellow" "red" "green" "blue"
    assert_failure "$failure"
    run is_in_i "gree" "red" "green" "blue"
    assert_failure "$failure"
}

@test "is_in_i: false for an empty option list (no options is a valid, empty set)" {
    run is_in_i "anything"
    assert_failure "$failure"
}

@test "is_in_i: compares the options literally, not as glob patterns" {
    run is_in_i "abc" "a*"
    assert_failure "$failure"
    run is_in_i "A*" "a*"
    assert_success
}

@test "is_in_i: bug-exits with no arguments" {
    run is_in_i
    assert_failure "$err_invalid_arguments"
}

@test "is_in_i: restores the caller's case-sensitive matching, whether found or not" {
    set_case_sensitive
    is_in_i "GREEN" "green"     || true
    is_case_sensitive           || fail "case-sensitive matching was not restored after a match"
    is_in_i "yellow" "green"    || true
    is_case_sensitive           || fail "case-sensitive matching was not restored after no match"
}

@test "is_in_i: restores the caller's case-insensitive matching, whether found or not" {
    set_case_insensitive
    is_in_i "GREEN" "green"     || true
    ! is_case_sensitive         || fail "case-insensitive matching was not restored after a match"
    is_in_i "yellow" "green"    || true
    ! is_case_sensitive         || fail "case-insensitive matching was not restored after no match"
    set_case_sensitive
}

# --- is_windows -------------------------------------------------------------------------------

@test "is_windows: false on this Linux test runner" {
    run is_windows
    assert_failure "$failure"
}

@test "is_windows: bug-exits when given an argument" {
    run is_windows "Linux"
    assert_failure "$err_invalid_arguments"
}

# --- is_filename / is_path -------------------------------------------------------------------

@test "is_filename: accepts a plain filename, rejects path separators and . / .." {
    run is_filename "file.txt"
    assert_success
    run is_filename "dir/file.txt"
    assert_failure "$failure"
    run is_filename "."
    assert_failure "$failure"
    run is_filename ".."
    assert_failure "$failure"
    run is_filename ""
    assert_failure "$failure"
}

@test "is_path: accepts a syntactically valid path, rejects an empty string, without any output" {
    run is_path "some/relative/path.txt"
    assert_success
    run is_path "../traversal/is/still/a/path"
    assert_success
    run is_path ""
    assert_failure "$negative"
    assert_output ""
}

# --- percentage validation ---------------------------------------------------------------------

@test "is_percentage: accepts 0-100, rejects out of range and non-integers" {
    run is_percentage 0
    assert_success
    run is_percentage 100
    assert_success
    run is_percentage 101
    assert_failure
    run is_percentage "abc"
    assert_failure
}

# --- MinVer tag prefix / prerelease id ----------------------------------------------------------

@test "is_minverTagPrefix: accepts a plain tag prefix, rejects one ending in a digit or '/', without any output" {
    run is_minverTagPrefix "v"
    assert_success
    run is_minverTagPrefix "release-"
    assert_success
    local _prefix
    for _prefix in "v1" "ver/" ""; do
        run is_minverTagPrefix "$_prefix"
        assert_failure
        assert_output ""
    done
}

@test "is_minverPrereleaseId: accepts a prerelease identifier, rejects an empty one or one with invalid characters" {
    run is_minverPrereleaseId "preview.0"
    assert_success
    run is_minverPrereleaseId ""
    assert_failure
    run is_minverPrereleaseId "pre_view"
    assert_failure
    assert_output ""
}
