#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Tests for scripts/bash/lib/_dump_vars.sh.
#
# dump_vars' output is a formatted table; these tests assert on the key content present
# (--partial), not exact byte-for-byte formatting, which would be brittle.
#
# _write_line takes five positional arguments: the display label, the value, the secret flag,
# the GitHub-escape flag, and the by-reference flag (true: the value is the name of a variable,
# an array, or a function to display). Every call below passes all five, even when a value is ''.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

# ShellCheck can't see that '../helpers/setup' transplants these into this file's scope at load
# time. '-g' is required (see feedback_bats_declare_g_readonly memory for the root cause).
declare -gx lib_dir
declare -gx err_invalid_arguments
declare -gx err_argument_type
declare -gx secret_str

# Runs a snippet in a fresh shell with core.sh loaded and a graphical table format selected.
_in_core() {
    bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; _current_table=graphical; $1"
}

# Same as _in_core, but with gh_core.sh (needed for gh_escape and the GitHub-context helpers).
_in_gh_core() {
    bash -c "source '$lib_dir/gh_core.sh' --no-trap > /dev/null 2>&1; _current_table=graphical; $1"
}

# --- _write_title -------------------------------------------------------------------------

@test "_write_title: prints the header text" {
    run _in_core "_write_title 'My Header'"
    assert_success
    assert_output --partial "My Header"
}

@test "_write_title: bug-exits with the wrong argument count" {
    run _write_title
    assert_failure "$err_invalid_arguments"
}

# --- _write_line ----------------------------------------------------------------------------

@test "_write_line: prints a scalar variable's name and value" {
    run _in_core "myvar=hello; _write_line myvar \$myvar false false false"
    assert_success
    assert_output --partial "myvar"
    assert_output --partial "hello"
}

@test "_write_line: masks the value with \$secret_str when the secret flag is true" {
    run _in_core "myvar=topsecret; _write_line myvar \$myvar true false false"
    assert_success
    assert_output --partial "myvar"
    refute_output --partial "topsecret"
    assert_output --partial "$secret_str"
}

@test "_write_line: prints entry count and contents for an associative array" {
    run _in_core "declare -A myarr=([a]=1 [b]=2); _write_line myarr myarr false false true"
    assert_success
    assert_output --partial "2 entries:"
    assert_output --partial "a"
    assert_output --partial "1"
}

@test "_write_line: prints item count and contents for an indexed array" {
    run _in_core "declare -a myarr=(x y z); _write_line myarr myarr false false true"
    assert_success
    assert_output --partial "3 items:"
    assert_output --partial "[1]:"
    assert_output --partial "y"
}

@test "_write_line: prints '()' suffix for a defined function" {
    run _in_core "_write_line is_boolean is_boolean false false true"
    assert_success
    assert_output --partial "is_boolean()"
}

@test "_write_line: with a custom display name, an unbound first argument is shown as a literal value" {
    run _in_core "_write_line 'Custom Label' 'literal-value' false false false"
    assert_success
    assert_output --partial "Custom Label"
    assert_output --partial "literal-value"
    refute_output --partial "unbound, undefined, or invalid"
}

@test "_write_line: bug-exits with the wrong argument count" {
    run _write_line
    assert_failure "$err_invalid_arguments"
}

@test "_write_line: bug-exits on a non-boolean secret flag" {
    run _in_core "myvar=hello; _write_line myvar hello maybe false false"
    assert_failure "$err_argument_type"
}

@test "_write_line: bug-exits on a non-boolean GitHub-escape flag" {
    run _in_core "myvar=hello; _write_line myvar hello false maybe false"
    assert_failure "$err_argument_type"
}

@test "_write_line: bug-exits on a non-boolean by-reference flag" {
    run _in_core "_write_line myvar hello false false maybe"
    assert_failure "$err_argument_type"
}

@test "_write_line: prints a value equal to an array's name as text when not by reference" {
    run _in_core "declare -a myarr=(x y); _write_line Label myarr false false false"
    assert_success
    assert_output --partial "myarr"
    refute_output --partial "2 items:"
}

# --- _write_line with GitHub escaping -----------------------------------------------------------

@test "_write_line: escapes a scalar's value when the GitHub-escape flag is true" {
    run _in_gh_core "myvar=\$'100%\nnext'; _write_line myvar \"\$myvar\" false true false"
    assert_success
    assert_output --partial "100%25%0Anext"
}

@test "_write_line: leaves a scalar's value untouched when the GitHub-escape flag is false" {
    run _in_gh_core "myvar='100%'; _write_line myvar \$myvar false false false"
    assert_success
    assert_output --partial "100%"
    refute_output --partial "100%25"
}

@test "_write_line: escapes every element of an indexed array when the GitHub-escape flag is true" {
    run _in_gh_core "declare -a myarr=(\$'a\nb' 'c%d'); _write_line myarr myarr false true true"
    assert_success
    assert_output --partial "a%0Ab"
    assert_output --partial "c%25d"
}

@test "_write_line: escapes every value of an associative array when the GitHub-escape flag is true" {
    run _in_gh_core "declare -A myarr=([k]='50%'); _write_line myarr myarr false true true"
    assert_success
    assert_output --partial "50%25"
}

@test "_write_line: masking takes precedence over GitHub escaping for a secret" {
    run _in_gh_core "myvar=topsecret; _write_line myvar \$myvar true true false"
    assert_success
    refute_output --partial "topsecret"
    assert_output --partial "$secret_str"
}

# --- dump_vars --------------------------------------------------------------------------------

@test "dump_vars: no-op with no arguments" {
    run dump_vars
    assert_success
    refute_output
}

@test "dump_vars: silent when verbose is off and --force is not given" {
    run dump_vars --quiet myvar
    assert_success
    refute_output
}

@test "dump_vars: --force dumps even when verbose is off" {
    run _in_core "myvar=hello; dump_vars --force --quiet myvar"
    assert_success
    assert_output --partial "myvar"
    assert_output --partial "hello"
}

@test "dump_vars: --header prints the header text" {
    run _in_core "myvar=hello; dump_vars --force --quiet --header 'My Section' myvar"
    assert_success
    assert_output --partial "My Section"
}

@test "dump_vars: the per-call flags before the top header draw no line above it" {
    run _in_core "a=1; dump_vars --force --quiet --markdown --header 'Summary:' --header 'Found:' a"
    assert_success
    assert_line --index 0 --partial "Summary:"
}

@test "dump_vars: a header after an entry is drawn as a mid header, with a line above it" {
    run _in_core "a=1; b=2; dump_vars --force --quiet --markdown --header 'Top' a --header 'Mid' b"
    assert_success
    assert_line --index 0 --partial "Top"
    assert_line --index 3 --partial "──"
    assert_line --index 4 --partial "Mid"
}

@test "dump_vars: --secret masks only the immediately following variable" {
    run _in_core "secretvar=topsecret; plainvar=visible; dump_vars --force --quiet --secret secretvar plainvar"
    assert_success
    refute_output --partial "topsecret"
    assert_output --partial "visible"
}

@test "dump_vars: --name assigns a custom display label to the next entry only" {
    run _in_core "myvar=hello; othervar=world; dump_vars --force --quiet --name 'Custom Label' myvar othervar"
    assert_success
    assert_output --partial "Custom Label"
    assert_output --partial "othervar"
}

# A value is never a name: only a token that dump_vars itself reads as a variable name (one
# not following --name) may resolve to an array or a function. The values below happen to be
# the names of an array or a function, and must still be printed as plain text.

@test "dump_vars: --name prints a literal value equal to an array's name as text" {
    run _in_core "declare -a myarr=(x y); dump_vars --force --quiet --name 'Label' myarr"
    assert_success
    assert_output --partial "myarr"
    refute_output --partial "2 items:"
}

@test "dump_vars: --name prints a literal value equal to a function's name as text" {
    run _in_core "dump_vars --force --quiet --name 'Label' is_boolean"
    assert_success
    assert_output --partial "is_boolean"
    refute_output --partial "is_boolean()"
}

@test "dump_vars: prints a scalar whose value is an array's name as text" {
    run _in_core "declare -a myarr=(x y); ptr=myarr; dump_vars --force --quiet ptr"
    assert_success
    assert_output --partial "myarr"
    refute_output --partial "2 items:"
}

@test "dump_vars: prints a scalar whose value is a function's name as text" {
    run _in_core "ptr=is_boolean; dump_vars --force --quiet ptr"
    assert_success
    assert_output --partial "is_boolean"
    refute_output --partial "is_boolean()"
}

@test "dump_vars: still dumps an array and a function passed by name" {
    run _in_core "declare -a myarr=(x y); dump_vars --force --quiet myarr is_boolean"
    assert_success
    assert_output --partial "2 items:"
    assert_output --partial "is_boolean()"
}

@test "dump_vars: --name prints a value that is not a valid variable name as is" {
    run _in_core "dump_vars --force --quiet --name 'Copied' 3 --name 'Version' 1.2.3"
    assert_success
    assert_output --partial "3"
    assert_output --partial "1.2.3"
    refute_output --partial "unbound, undefined, or invalid"
}

@test "dump_vars: --name with no value prints the row with a 'missing' message" {
    run _in_core "dump_vars --force --quiet --name 'Missing'"
    assert_success
    assert_output --partial "Missing"
    assert_output --partial "is missing."
    refute_output --partial "ON ERROR"
}

@test "dump_vars: the value after --name is never read as a flag" {
    run _in_core "dump_vars --name 'Args' -f myvar"
    assert_success
    assert_output ""
}

@test "dump_vars: --secret masks every non-empty element of an array and leaves an empty one empty" {
    run _in_core "declare -a myarr=(topsecret ''); dump_vars --force --quiet --secret myarr"
    assert_success
    refute_output --partial "topsecret"
    assert_output --partial "$secret_str"
    (( $(grep --count --fixed-strings -- "$secret_str" <<< "$output") == 1 ))   # [0] is masked, the empty [1] is not
}

@test "dump_vars: --secret leaves an empty value empty, so a missing secret stays visible" {
    run _in_core "s=''; dump_vars --force --quiet --secret s"
    assert_success
    refute_output --partial "$secret_str"
}

@test "dump_vars: --secret before --name masks the literal value" {
    run _in_core "dump_vars --force --quiet --secret --name 'Token' topsecret"
    assert_success
    assert_output --partial "Token"
    refute_output --partial "topsecret"
}

# --nameref <label> <name>: a custom label for a variable, an array, or a function passed by name.

@test "dump_vars: --nameref prints a scalar's value under the custom label" {
    run _in_core "myvar=hello; dump_vars --force --quiet --nameref 'Greeting' myvar"
    assert_success
    assert_output --partial "Greeting"
    assert_output --partial "hello"
    refute_output --partial "myvar"
}

@test "dump_vars: --nameref prints an indexed array's items under the custom label" {
    run _in_core "declare -a myarr=(x y); dump_vars --force --quiet --nameref 'Projects' myarr"
    assert_success
    assert_output --partial "Projects"
    assert_output --partial "2 items:"
    assert_output --partial "x"
    assert_output --partial "y"
}

@test "dump_vars: --nameref prints an associative array's entries under the custom label" {
    run _in_core "declare -A mymap=([k1]=v1 [k2]=v2); dump_vars --force --quiet --nameref 'Settings' mymap"
    assert_success
    assert_output --partial "Settings"
    assert_output --partial "2 entries:"
    assert_output --partial "v1"
    assert_output --partial "v2"
}

@test "dump_vars: --nameref prints a function's name with '()' under the custom label" {
    run _in_core "dump_vars --force --quiet --nameref 'Predicate' is_boolean"
    assert_success
    assert_output --partial "Predicate"
    assert_output --partial "is_boolean()"
}

@test "dump_vars: --nameref dereferences only once" {
    run _in_core "declare -a myarr=(x y); ptr=myarr; dump_vars --force --quiet --nameref 'Pointer' ptr"
    assert_success
    assert_output --partial "myarr"
    refute_output --partial "2 items:"
}

@test "dump_vars: --nameref applies to the next entry only" {
    run _in_core "myvar=hello; othervar=world; dump_vars --force --quiet --nameref 'Greeting' myvar othervar"
    assert_success
    assert_output --partial "Greeting"
    assert_output --partial "othervar"
    assert_output --partial "world"
}

@test "dump_vars: --secret before --nameref masks the array's items" {
    run _in_core "declare -a myarr=(topsecret); dump_vars --force --quiet --secret --nameref 'Tokens' myarr"
    assert_success
    assert_output --partial "Tokens"
    assert_output --partial "$secret_str"
    refute_output --partial "topsecret"
}

@test "dump_vars: --nameref with an undefined name prints the row with an error, no ON ERROR" {
    run _in_core "dump_vars --force --quiet --nameref 'Ghost' no_such_var"
    assert_success
    assert_output --partial "Ghost"
    assert_output --partial "unbound, undefined, or invalid"
    refute_output --partial "ON ERROR"
}

@test "dump_vars: --nameref with an invalid name prints the row with an error, no ON ERROR" {
    run _in_core "dump_vars --force --quiet --nameref 'Bad' 1.2.3"
    assert_success
    assert_output --partial "Bad"
    assert_output --partial "unbound, undefined, or invalid"
    refute_output --partial "ON ERROR"
}

@test "dump_vars: --nameref with no name prints the row with a 'missing' message" {
    run _in_core "dump_vars --force --quiet --nameref 'Missing'"
    assert_success
    assert_output --partial "Missing"
    assert_output --partial "is missing."
    refute_output --partial "ON ERROR"
}

@test "dump_vars: --markdown and --graphical switch the table format" {
    run _in_core "myvar=hello; dump_vars --force --quiet --markdown myvar"
    assert_success
    assert_output --partial "|"

    run _in_core "myvar=hello; dump_vars --force --quiet --graphical myvar"
    assert_success
    assert_output --partial "║"
}

@test "dump_vars: --gh-escape escapes the dumped values" {
    run _in_gh_core "myvar=\$'a\nb'; dump_vars --force --quiet --gh-escape myvar"
    assert_success
    assert_output --partial "a%0Ab"
}

@test "dump_vars: without --gh-escape the dumped values are not escaped" {
    run _in_gh_core "myvar='100%'; dump_vars --force --quiet myvar"
    assert_success
    assert_output --partial "100%"
    refute_output --partial "100%25"
}

@test "dump_vars: --gh-escape with the short flag -e behaves like the long flag" {
    run _in_gh_core "myvar='100%'; dump_vars --force --quiet -e myvar"
    assert_success
    assert_output --partial "100%25"
}

@test "dump_vars: --core-state dumps the internal core-state snapshot" {
    run _in_core "dump_vars --force --quiet --core-state"
    assert_success
    assert_output --partial "PID"
    assert_output --partial "Verbose"
}

@test "dump_vars: dump_common_dotnet_args dumps the common dotnet variables without clobbering a caller's own \$arg (regression)" {
    run _in_core "arg='my-global-value'; dump_vars --force --quiet \"\${dump_common_dotnet_args[@]}\"; echo \"arg=[\$arg]\""
    assert_success
    assert_output --partial "configuration"
    assert_output --partial "arg=[my-global-value]"
}

@test "dump_vars: dump_common_dotnet_args masks the NuGet password" {
    run _in_core "gh_nuget_password='topsecret'; dump_vars --force --quiet \"\${dump_common_dotnet_args[@]}\""
    assert_success
    refute_output --partial "topsecret"
    assert_output --partial "gh_nuget_password"
}

@test "dump_vars: --blank and --line render without crashing" {
    run _in_core "myvar=hello; dump_vars --force --quiet myvar --blank --line myvar"
    assert_success
}

@test "dump_vars: restores the original quiet/verbose state after returning" {
    run _in_core "myvar=hello; dump_vars --force --quiet myvar; is_verbose && echo verbose=true || echo verbose=false; is_quiet && echo quiet=true || echo quiet=false"
    assert_success
    assert_line "verbose=false"
    assert_line "quiet=false"
}
