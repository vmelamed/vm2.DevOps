# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

#-----------------------------------------------------------------------------------------------
# This script defines functions for dumping variable names and values in a formatted table.
# It supports different table formats (graphical, markdown) and handles scalars, arrays, associative arrays, functions, and undefined variables.
#-----------------------------------------------------------------------------------------------

# Circular include guard
(( ${__VM2_LIB_DUMP_VARS_SH_LOADED:-0} == 1 )) && return 0
declare -ri __VM2_LIB_DUMP_VARS_SH_LOADED=1

# vm2 core lib exit codes
declare -x success
declare -x err_argument_type
declare -x err_invalid_arguments
declare -x err_missing_argument
declare -x err_argument_value
declare -x err_unexpected_error

# vm2 core lib constants
declare -x secret_str
declare -x space_ch
declare -x error_em

declare -x default_table_format

# shellcheck disable=SC2034 # variable appears unused. Verify it or export it.
declare -A graphical=(
    ["id"]="graphical"
    ["top_top_header"]="╔═════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════\n"
    ["fmt_top_header"]="║ %-40s\n"
    ["bot_top_header"]="╟──────────────────────────────────────────┬──────────────────────────────────────────────────────────────────────────────────\n"

    ["top_sub_header"]="╟─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────\n"

    ["top_mid_header"]="╟──────────────────────────────────────────┴──────────────────────────────────────────────────────────────────────────────────\n"
    ["fmt_mid_header"]="║ %-40s\n"
    ["bot_mid_header"]="╟──────────────────────────────────────────┬──────────────────────────────────────────────────────────────────────────────────\n"

    ["fmt_left_value"]="║ %-40s │ %-80s\n"
    ["fmt_ind__value"]="║ $space_ch$space_ch%-38s │ $space_ch$space_ch%-78s\n"

    ["blank_dsh_line"]="╟──────────────────────────────────────────┼──────────────────────────────────────────────────────────────────────────────────\n"
    ["blank_spc_line"]="║                                          │                                                                                  \n"
    ["bot_bot_header"]="╚══════════════════════════════════════════╧══════════════════════════════════════════════════════════════════════════════════\n"
)

# shellcheck disable=SC2034 # variable appears unused. Verify it or export it.
declare -A markdown=(
    ["id"]="markdown"
    ["top_top_header"]=""
    ["fmt_top_header"]="| %-40s |                                                                                  |\n"
    ["bot_top_header"]="|:-----------------------------------------|:---------------------------------------------------------------------------------|\n"

    ["top_sub_header"]="|:-----------------------------------------|:---------------------------------------------------------------------------------|\n"

    ["top_mid_header"]="|──────────────────────────────────────────|──────────────────────────────────────────────────────────────────────────────────|\n"
    ["fmt_mid_header"]="| %-40s |                                                                                  |\n"
    ["bot_mid_header"]="|──────────────────────────────────────────|──────────────────────────────────────────────────────────────────────────────────|\n"

    ["fmt_left_value"]="| %-40s | %-80s |\n"
    ["fmt_ind__value"]="| $space_ch$space_ch%-38s | $space_ch$space_ch%-78s |\n"

    ["blank_dsh_line"]="|──────────────────────────────────────────|──────────────────────────────────────────────────────────────────────────────────|\n"
    ["blank_spc_line"]="|                                          |                                                                                  |\n"
    ["bot_bot_header"]=""
)

#-----------------------------------------------------------------------------------------------
# @description Writes a header title line in the variable dump table, using the
# current table format (graphical or markdown).
#
# Notes:
#   - Internal helper used by `dump_vars`. Do not call directly — its signature
#     and behavior may change without notice.
#
# @arg $1 string Header text to display.
#
# @exitcode success=0: The line/header was printed (always, once past the argument validation gate).
#
# @stdout Formatted header line.
#
# @example
#   _write_title "Build Summary:"
#-----------------------------------------------------------------------------------------------
function _write_title()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): the table header text."
                                                                                                exit_if_has_bugs

    local _current_table_format_name=''
    get_table_format _current_table_format_name
    local -n __current_table_format=$_current_table_format_name

    # shellcheck disable=SC2059 # Don't use variables in the printf format string. Use printf "..%s.." "$foo".
    printf "${__current_table_format["fmt_top_header"]}" "$1"
}

#-----------------------------------------------------------------------------------------------
# @description Writes a "name: value" line in the variable dump table for the named variable.
# Scalars, arrays, associative arrays, functions, and undefined/unbound variables are each
# formatted differently.
#
# Notes:
#   - Internal helper used by `dump_vars`. Do not call directly — its signature and behavior
#     may change without notice.
#
# @arg $1 nameref _name the name of the variable to display.
# @arg $2 bool _is_secret if true, prints the value of the `$secret_str` instead of the
#   actual value
# @arg $3 string _name the name to display instead of the variable name. Optional if not
#   provided, the variable's actual name - $1 is used. If $1 is an unbound value, this
#   parameter is ignored and the variable itself is shown literally.
# @arg $4 bool _github_escape if true, applies GitHub escaping to the output.
# @exitcode success=0: The line/header was printed (always, once past the argument validation gate).
#
# @stdout Formatted variable line showing the name and its value (or a placeholder for unbound
#   or invalid names).
#
# @example
#   _write_line "build_result"
#   _write_line "api_key" true
#-----------------------------------------------------------------------------------------------
# shellcheck disable=SC2059 # Don't use variables in the printf format string. Use printf "..%s.." "$foo".
function _write_line()
{
    local -i _rc="$success"
    local _has_name=false

    (( $# == 4 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 4 arguments (provided $#):" \
                                                                                                                                "  - nameref to the variable to display" \
                                                                                                                                "  - bool, if true, masks the value with the \$secret_str placeholder instead of printing it." \
                                                                                                                                "  - string, the name to display instead of the variable name" \
                                                                                                                                "  - bool, if true, applies GitHub escaping to the output"
    # shellcheck disable=SC2015 # Note that A && B || C is not if-then-else. C may run when A is true.
    [[ ! -v 3  || -z "$3" ]] || _has_name=true
    [[ ! -v 1 ]]  || $_has_name || is_variable_name "$1"                                        || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 1 to be a valid variable name (provided '${1-<missing>}')."
    [[ ! -v 2 ]]  || is_boolean "$2"                                                            || bug "$err_argument_type" "${FUNCNAME[0]}() requires argument 2, the secret-masking flag, to be 'true' or 'false' (provided '${2-<missing>}')."
    [[ ! -v 4 ]]  || is_boolean "$4"                                                            || bug "$err_argument_type" "${FUNCNAME[0]}() requires argument 4, the GitHub escaping flag, to be 'true' or 'false' (provided '${4-<missing>}')."
                                                                                                exit_if_has_bugs

    local _current_table_format_name=''
    get_table_format _current_table_format_name
    local -n __current_table_format=$_current_table_format_name

    local _format _format_i
    _format=${__current_table_format["fmt_left_value"]}
    _format_i=${__current_table_format["fmt_ind__value"]}

    local -n __var=$1
    local _name=${3:-$1}
    local _is_secret=$2
    local _github_escape=$4
    local _value

    if is_associative_array "$1"; then
        printf "$_format" "$_name" "${#__var[@]} entries:"
        local _key
        for _key in "${!__var[@]}"; do
            $_github_escape && _value=$(gh_escape "${__var[$_key]}") || _value=${__var[$_key]}
            printf "$_format_i" "$_key" "$_value"
        done

    elif is_indexed_array "$1"; then
        printf "$_format" "$_name" "${#__var[@]} items:"
        local -i _i
        for (( _i=0; _i < ${#__var[@]}; _i++ )); do
            $_github_escape && _value=$(gh_escape "${__var[_i]}") || _value=${__var[_i]}
            printf "$_format_i" "[$_i]:" "$_value"
        done

    elif is_function "$1"; then
        printf "$_format" "$_name" "$1()"

    elif is_variable "$1"; then
        [[ $_is_secret == true && -n  $__var ]] && _value="$secret_str" || _value="$__var"
        $_github_escape && _value=$(gh_escape "$_value")
        printf "$_format" "$_name" "$_value"

    elif $_has_name; then
        $_github_escape && _value=$(gh_escape "$1") || _value="$1"
        printf "$_format" "$_name" "$_value"

    else
        printf "$_format" "$_name" "$error_em  unbound, undefined, or invalid variable"
    fi
}

#-----------------------------------------------------------------------------------------------
# @description If `$verbose` is on, dumps a table of variable names and values, then, if `$quiet`
# is off, prompts the user to "press any key to continue" (see the `--quiet` and `--force` flags
# below, which can override both checks).
#
# @arg $@ mixed Variable names to dump (passed as strings without a leading `$`), interspersed
#   with any of the following flags:
#     -h, --header <text>   Display the header text and the table's dividing horizontal lines
#                           Pass the top header text first — subsequent -h/--header
#                           occurrences are treated as mid headers
#     -n, --name            The next entry specifies a display name for the following
#                           variable, instead of its name
#     -m, --markdown        Render the table in markdown format instead of the current format
#     -g, --graphical       Render the table in graphical format instead of the current format
#     -b, --blank           Display a blank line in the table
#     -l, --line            Display a dividing horizontal line in the table
#     -s, --secret <name>   Dump the named variable with its value masked
#     -c, --core-state      Dump the core state (see `core_state` associative array)
#     -q, --quiet           Skip the "press any key to continue" prompt, even if `$quiet` is false
#     -f, --force           Dump the variables even if `$verbose` is not true
#
# @exitcode success=0: The table was printed (or nothing was printed, if `$verbose` is off and
#   `--force` was not given, or if called with no arguments).
#
# @stdout Formatted table of variable names and values.
#
# @example
#   dump_vars --header "Build Summary:" build_result warnings_count errors_count
# @example
#   dump_vars --markdown --header "Configuration:" config_path log_level --line setting1 setting2
#-----------------------------------------------------------------------------------------------
# shellcheck disable=SC2059 # Don't use variables in the printf format string. Use printf '..%s..' "$foo".
function dump_vars()
{
    (( $# == 0 )) && return "$success"

    # save the current global state - to be restored before returning from the function
    local -A _core_state=()
    local _gh_escape=false
    save_state _core_state

    set +x
    local _flag
    for _flag in "$@"; do
        case ${_flag,,} in
            -q|--quiet) set_quiet ;;
            -f|--force) set_verbose ;;
            -m|--markdown) set_table_format "markdown" ;;
            -g|--graphical) set_table_format "graphical" ;;
            -e|--gh-escape ) _gh_escape=true ;;
            * ) ;;
        esac
    done

    ! is_verbose &&
        restore_state _core_state &&
        return "$success"

    local _current_table_name=''
    get_table_format _current_table_name
    local -n __current_table=$_current_table_name

    # for the proper behavior of this function change some global flags (to be restored before returning from the function)
    local _top=true  # is this the top header?
    local _curr_is_header=false # is the current entry a header?
    local _next_is_header=false # is the next entry a header?
    local _secret=false # is the current value a secret?
    local _header_text # the text of the current header
    local _name='' # the name of the current variable if specified with -n|--name

    printf "${__current_table["top_top_header"]}"
    while (( $# > 0 )); do
        _flag=$1
        shift
        case ${_flag,,} in
            # already processed above in the initial flag parsing loop
            -q|-f|-m|-g|-e|--quiet|--force|--markdown|--graphical|--gh-escape ) ;;

            -n|--name )
                (( $# > 0 )) && {
                    _name=$1
                    shift
                } || _name="$error_em  missing name"
                ;;

            -h|--header )
                _curr_is_header=true
                _header_text="$error_em  The text of the header is missing"
                (( $# > 0 )) && _header_text=$1 && shift
                $_top &&
                    printf "${__current_table["fmt_top_header"]}" "$_header_text" ||
                    printf "${__current_table["fmt_mid_header"]}" "$_header_text"
                ;;

            -c|--core-state )
                _write_line _core_state false '' "$_gh_escape"
                ;;

            -b|--blank )
                printf "${__current_table["blank_spc_line"]}"
                ;;

            -l|--line )
                printf "${__current_table["blank_dsh_line"]}"
                ;;

            -s|--secret )
                _secret=true
                ;;

            * ) _write_line "$_flag" "$_secret" "$_name" "$_gh_escape"
                _name=''
                _secret=false
                # all options starting with '-' are already processed
                ;;
        esac

        if (( $# > 0 )); then
            [[ $1 == -h || $1 == --header ]] && _next_is_header=true
            if $_curr_is_header; then
                if $_next_is_header; then
                    $_top &&
                        printf "${__current_table["top_sub_header"]}" || # finish the top or middle header and start the sub-header section
                        printf "${__current_table["bot_top_header"]}"
                else
                    $_top &&
                        printf "${__current_table["bot_top_header"]}" || # finish the top header
                        printf "${__current_table["bot_mid_header"]}"    # finish the middle header
                fi
                _top=false
                _curr_is_header=false
            else
                $_next_is_header && ! $_top &&
                    printf "${__current_table["top_mid_header"]}"
            fi
        fi
        _next_is_header=false
    done
    printf "${__current_table["bot_bot_header"]}";

    press_any_key
    restore_state _core_state
    return "$success"
}
