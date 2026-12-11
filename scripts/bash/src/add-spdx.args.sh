# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

declare -x script_name

# vm2 core lib exit codes
declare -x success
declare -x err_argument_value
declare -x err_missing_argument
declare -x err_too_many_arguments
declare -x err_unknown_argument
declare -x err_logic_error
declare -x err_not_directory
declare -x err_tool_not_found

# vm2 core lib constants
declare -x ci
declare -x initial_cwd

# this scripts arguments
declare -x dir=${initial_cwd:-}
declare -x license="${LICENSE:-MIT}"

function get_arguments()
{
    parse_arguments "$@"
    usage_if_requested
    verify_environment
    resolve_arguments
    exit_if_has_errors
    dump_args
}

function parse_arguments()
{
    local _option
    local _positional_arg_set=false

    while (( $# > 0 )); do
        _option="$1"; shift
        get_common_arg "$_option" && continue

        case ${_option,,} in
            -l|--license)
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for $_option"
                license="$1"
                shift
                ;;

            # reserved: the options get_common_arg consumes before this case. This arm never runs: it lets ShellCheck
            # (SC2221/SC2222) flag any script-specific arm that reuses one of them, and it bugs out if the lists drift apart.
            -h|-\?|-v|-q|-x|-y|-gr|-md|--help|--verbose|--quiet|--trace|--dry-run|--graphical|--markdown )
                                                                                                exit_with_bug "'$_option' should have been consumed by get_common_arg." "'$_option' should have been consumed by get_common_arg."
                ;;

            -*)                                                                                 usage "$err_unknown_argument" "Unknown argument: $_option"
                ;;

            *)  ! $_positional_arg_set                                                          || usage "$err_too_many_arguments" "Multiple directories specified - $_option"
                dir="$_option"
                _positional_arg_set=true
                ;;
        esac
    done

    return "$success"
}

function verify_environment
{
    verify_git                                                                                  || true

    return "$success"
}

function resolve_arguments()
{
    [[ -n $dir && -d $dir ]]                                                                    || error "$err_not_directory" "Invalid directory '$dir': it does not exist."
    [[ -n $license ]]                                                                           || error "$err_argument_value" "The license (--license) must not be empty."

    readonly dir
    readonly license

    return "$success"
}

# shellcheck disable=SC2120 # dump_args references arguments, but none are ever passed.
function dump_args()
{
    ! $ci && ! is_verbose && return "$success"

    local -a _args=(
        --force
        --quiet
        --header "Arguments for $script_name:"

        dir
        license

        --header "Core State:"
        --core-state
    )

    dump_vars "${_args[@]}" "$@"
}
