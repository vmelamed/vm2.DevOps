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
declare -x bug_em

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

# shellcheck disable=SC2059 # Info: Don't use variables in the printf format string. Use printf '..%s..' "$foo".
function __print_label_value()
{
    local _format=$1
    local _label=$2
    local _value=$3
    local _is_secret=$4
    local _gh_escape=$5

    $_is_secret && { [[ -n $_value ]] && _value="$secret_str" || _value=''; }
    $_gh_escape && _value=$(gh_escape "$_value")

    printf "$_format" "$_label" "$_value"
}

#-----------------------------------------------------------------------------------------------
# @description Writes a "name/label: value" line in the variable dump table for the variable.
# Scalars, arrays, associative arrays, functions, and undefined/unbound variables are each
# formatted differently.
#
# Notes:
#   - Internal helper used by `dump_vars`. Do not call directly — its signature and behavior
#     may change without notice.
#
# @arg $1 _name the label name of the value to display (e.g. name of a variable or
#   --name <literal string>).
# @arg $2 _value the value to display
# @arg $3 bool _is_secret if true, prints the value of the `$secret_str` instead of the
#   actual value
# @arg $4 bool _github_escape if true, applies GitHub escaping to the output.
# @arg $5 bool _by_ref if true, $2 is the name of a variable, an array, or a function to display,
#   not a value
#
# @exitcode success=0: The line/header was printed (always, once past the argument validation gate).
#
# @stdout Formatted variable line showing the name of a variable or a label and variable's value.
#
# @example
#   _write_line "build_result" "$build_result" false false
#   _write_line "api_key" "$api_key" true false
#-----------------------------------------------------------------------------------------------
# shellcheck disable=SC2059 # Don't use variables in the printf format string. Use printf "..%s.." "$foo".
function _write_line()
{
    local -i _rc="$success"
    (( $# == 4 || $# == 5 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 4 arguments (provided $#):" \
                                                                                                                                "  - the label of the value to display" \
                                                                                                                                "  - the value to display" \
                                                                                                                                "  - bool, if true, masks the value with the \$secret_str placeholder instead of printing it." \
                                                                                                                                "  - bool, if true, applies GitHub escaping to the output" \
                                                                                                                                "  - bool, if true, modifies the value in \$2 a reference rather than value"
    # shellcheck disable=SC2015 # Note that A && B || C is not if-then-else. C may run when A is true.
    [[ ! -v 1 ]]  || [[ -n $1 ]]                                                                || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the label of the value to display, to be non-empty string (provided '${1-<missing>}')."
    [[ ! -v 3 ]]  || is_boolean "$3"                                                            || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 3, the secret-masking flag, to be 'true' or 'false' (provided '${3-<missing>}')."
    [[ ! -v 4 ]]  || is_boolean "$4"                                                            || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 4, the GitHub escaping flag, to be 'true' or 'false' (provided '${4-<missing>}')."
    [[ ! -v 5 ]]  || is_boolean "$5"                                                            || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 5, the reference modifier, to be 'true' or 'false' (provided '${5-<missing>}')."
                                                                                                exit_if_has_bugs

    local _current_table_format_name=''
    get_table_format _current_table_format_name
    local -n __current_table_format=$_current_table_format_name

    local _format _format_i
    _format=${__current_table_format["fmt_left_value"]}
    _format_i=${__current_table_format["fmt_ind__value"]}

    local _label=$1
    local _value=$2
    local _is_secret=$3
    local _github_escape=$4
    local _by_ref=${5:-false}

    if $_by_ref && is_associative_array "$_value"; then
        local -n __a_arr=$_value
        printf "$_format" "$_label" "${#__a_arr[@]} entries:"
        local _key
        for _key in "${!__a_arr[@]}"; do
            __print_label_value "$_format_i" "$_key" "${__a_arr[$_key]}" "$_is_secret" "$_github_escape"
        done

    elif $_by_ref && is_indexed_array "$_value"; then
        local -n __i_arr=$_value
        printf "$_format" "$_label" "${#__i_arr[@]} items:"
        local -i _i
        for (( _i=0; _i < ${#__i_arr[@]}; _i++ )); do
            __print_label_value "$_format_i" "[$_i]:" "${__i_arr[$_i]}" "$_is_secret" "$_github_escape"
        done

    elif $_by_ref && is_function "$_value"; then
        printf "$_format" "$_label" "$_value()"

    elif $_by_ref; then
        __print_label_value "$_format" "$_label" "${!_value}" "$_is_secret" "$_github_escape"

    else
        __print_label_value "$_format" "$_label" "$_value" "$_is_secret" "$_github_escape"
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
#     -n, --name            The next entry specifies a literal display label for the following
#                           literal scalar value, or name of an array variable, or function name
#     -nr, nameref          The next entry specifies a literal display label for the following
#                           name of a scalar variable, or name of an array variable, or function
#                           name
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
#   dump_vars --markdown --header "Configuration:" config_path log_level --line setting1 setting2
#   dump_vars --markdown --header "Configuration:" config_path log_level --line --name "Special Setting" $setting
#   dump_vars --markdown --header "Configuration:" config_path log_level --line --nameref "Special Setting" setting
#-----------------------------------------------------------------------------------------------
# shellcheck disable=SC2059 # Don't use variables in the printf format string. Use printf '..%s..' "$foo".
function dump_vars()
{
    (( $# == 0 )) && return "$success"

    # save the current global state - to be restored before returning from the function
    local -A _core_state=()
    local _gh_escape=false
    save_state _core_state

    # scan the parameters for flags that affect the behavior of the whole function:
    set +x
    local __flag
    local _ignore_next=0
    for __flag in "$@"; do
        if ((_ignore_next == 0)); then
            case ${__flag,,} in
                -q|--quiet)         set_quiet ;;
                -f|--force)         set_verbose ;;
                -m|--markdown)      set_table_format "markdown" ;;
                -g|--graphical)     set_table_format "graphical" ;;
                -e|--gh-escape )    _gh_escape=true ;;
                -n|--name )         _ignore_next=2 ;;   # for now skip the next two args, will process them below
                -nr|--nameref )     _ignore_next=2 ;;   # for now skip the next two args, will process them below
                -h|--header )       _ignore_next=1 ;;   # for now skip the next arg, will process it below
                * ) ;;
            esac
        else
            ((_ignore_next--))
        fi
    done

    ! is_verbose &&
        restore_state _core_state &&
        return "$success"

    local _current_table_name=''
    get_table_format _current_table_name
    local -n __current_table=$_current_table_name

    # flags and values per line (lines for arrays)
    # for the proper behavior of this function change some global flags (to be restored before returning from the function)
    local _top=true             # is this the top header?
    local _curr_is_header=false # is the current entry a header?
    local _next_is_header=false # is the next entry a header?
    local _header_text          # the text of the current header
    local _name_value=false     # is the next entry a pair of display-literal--value or a nameref (name-value in one nameref)
    local __label=''            # the label of the current entry is either a var name or a literal
    local __value=''            # the value of the current entry (for arrays and functions it is still a nameref)
    local _is_secret=false      # is the current value a secret?
    local _by_ref=false

    printf "${__current_table["top_top_header"]}"
    while (( $# > 0 )); do
        __flag=$1
        shift
        case ${__flag,,} in
            # already processed above in the initial flag parsing loop
            -q|-f|-m|-g|-e|--quiet|--force|--markdown|--graphical|--gh-escape )
                # per call options that are already processed above
                ;;

            # per output line options
            -s|--secret )
                _is_secret=true
                ;;

            -n|--name )
                _name_value=true
                ;;

            -nr|--nameref )
                _name_value=true
                _by_ref=true
                ;;

            -h|--header )
                _curr_is_header=true
                if (( $# == 0 )); then
                    _header_text="$error_em  The text of the header is missing"
                else
                    _header_text=$1
                    shift
                fi
                $_top &&
                    printf "${__current_table["fmt_top_header"]}" "$_header_text" ||
                    printf "${__current_table["fmt_mid_header"]}" "$_header_text"
                ;;

            -c|--core-state )
                _write_line _core_state _core_state false "$_gh_escape" true
                ;;

            -b|--blank )
                printf "${__current_table["blank_spc_line"]}"
                ;;

            -l|--line )
                printf "${__current_table["blank_dsh_line"]}"
                ;;

            * ) __label=$__flag

                # '--nameref label x' or  '--name label x'
                if $_name_value; then
                    if (( $# == 0 )); then
                        # it's a bug for both '--name label x' and '--nameref label x' if 'x' is missing
                        __value="$bug_em The value for '$__label' is missing."
                        _by_ref=false
                    elif $_by_ref; then
                        # '--nameref label x' where x is an array, function, or variable passed by ref
                        if is_array "$1" || is_function "$1" || is_variable "$1"; then
                            __value=$1
                            shift
                        else
                            # what is 'x'?
                            __value="$bug_em '$1' is unbound, undefined, or invalid variable."
                            _by_ref=false
                            shift
                        fi
                    else
                        # '--name label x' where x is a scalar passed by value
                        __value="$1"
                        shift
                    fi

                # 'x'
                elif is_array "$__label" || is_function "$__label" || is_variable "$__label"; then
                    # 'x' is array, function, or variable passed by name
                    __value=$__label
                    _by_ref=true

                else
                    # what is 'x'?
                    __value="$bug_em '$__label' is unbound, undefined, or invalid variable."
                    _by_ref=false
                fi

                _write_line "$__label" "$__value" "$_is_secret" "$_gh_escape" "$_by_ref"

                __label=''
                __value=''
                _name_value=false
                _is_secret=false
                _by_ref=false
               ;;
        esac

        if (( $# > 0 )); then
            [[ $1 == -h || $1 == --header ]] && _next_is_header=true
            if $_curr_is_header; then
                # draw the bottom of the header
                if $_next_is_header; then
                    $_top &&                                                    # draw the bottom of a top or a sub header that is also the start of a sub-header
                        printf "${__current_table["top_sub_header"]}" ||
                        printf "${__current_table["bot_top_header"]}"
                else
                    $_top &&                                                    # draw the bottom of a top or a sub header that is not followed by a sub-header
                        printf "${__current_table["bot_top_header"]}" ||
                        printf "${__current_table["bot_mid_header"]}"
                fi
                _curr_is_header=false
                _top=false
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
