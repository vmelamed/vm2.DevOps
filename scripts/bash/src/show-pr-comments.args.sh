# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

declare -x script_name
declare -x lib_dir

# vm2 core lib exit codes
declare -x success
declare -x err_missing_argument
declare -x err_too_many_arguments
declare -x err_unknown_argument
declare -x err_argument_value
declare -x err_not_found
declare -x err_tool_not_found
declare -x err_logic_error
declare -x err_tool_unauthenticated

# vm2 core lib constants
declare -x ci
declare -x noise_sink

# default constants for parameters
declare -xr default_interval=15
declare -xr default_timeout=900

# script arguments -- the numbers stay strings until validated: assigning e.g. 'abc' to a 'declare -i' variable would
# evaluate it as an arithmetic expression
declare -x pr_number=''
declare -x repo=''
declare -x watch=false
declare -x interval=$default_interval
declare -x timeout=$default_timeout

#-----------------------------------------------------------------------------------------------
# @description Parses the command-line arguments for 'show-pr-comments.sh'. Delegates common switches (help, quiet, verbose,
# trace, dry-run) to 'get_common_arg'. Accepts at most one positional argument: the pull request number.
#
# @arg $@ string The command-line arguments.
#
# Note: 'usage_if_requested' exits the process directly (via 'usage') when '--help'/'-h'/'-?' was given.
#-----------------------------------------------------------------------------------------------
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
    local _option_set=false

    while (( $# > 0 )); do
        _option="$1"; shift
        get_common_arg "$_option" && continue

        case "${_option,,}" in
            -r|--repo )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for $_option"
                repo="$1"; shift
                ;;

            -w|--watch )
                watch=true
                ;;

            -i|--interval )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for $_option"
                interval="$1"; shift
                ;;

            -t|--timeout )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for $_option"
                timeout="$1"; shift
                ;;

            # reserved: get_common_arg consumes these options before this case. Effectively this arm never runs BUT it lets
            # ShellCheck flag (SC2221/SC2222) any script-specific arm that tries to reuse one of them, and it bugs out if
            # the lists drift apart.
            -h|-\?|-v|-q|-x|-y|-gr|-md|--help|--verbose|--quiet|--trace|--dry-run|--graphical|--markdown )
                                                                                                exit_with_bug "'$_option' should have been consumed by get_common_arg." "'$_option' should have been consumed by get_common_arg."
                ;;

            -* )                                                                                usage "$err_unknown_argument" "Unknown argument: $_option"
                ;;

            * ) ! $_option_set                                                                  || usage "$err_too_many_arguments" "Too many positional arguments: $_option"
                pr_number="$_option"
                _option_set=true
                ;;
        esac
    done

    return "$success"
}

function verify_environment()
{
    verify_git                                                                                  || true
    verify_gh                                                                                   || true
    return "$success"
}

declare -r __owner_repo_regex="^[ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-]+/[ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-]+$"

#-----------------------------------------------------------------------------------------------
# @description Validates the arguments, resolves the repository and the pull request number when they were omitted, and
# freezes them. The resolution queries GitHub through 'gh' (read-only, so not through 'execute').
#
# @exitcode success=0: The arguments are valid and resolved (otherwise the script exits through 'exit_if_has_errors').
#-----------------------------------------------------------------------------------------------
function resolve_arguments()
{
    [[ -z $pr_number ]] || is_natural "$pr_number"                                              || error "$err_argument_value" "The pull request number must be a positive integer (provided '$pr_number')."
    [[ -z $repo || $repo =~ $__owner_repo_regex ]]                                              || error "$err_argument_value" "The repository must be given as 'owner/repo' (provided '$repo')."
    [[ -z $repo || -n $pr_number ]]                                                             || error "$err_missing_argument" "With '--repo', the pull request number is required: the current branch belongs to the current directory's repository."
    is_natural "$interval"                                                                      || error "$err_argument_value" "The interval must be a positive number of seconds (provided '$interval')."
    is_natural "$timeout"                                                                       || error "$err_argument_value" "The timeout must be a positive number of seconds (provided '$timeout')."
                                                                                                exit_if_has_errors # circuit breaker: resolving the values below needs valid environment and arguments above

    # resolve what was omitted: the current directory's repository, the current branch's pull request
    [[ -n $repo ]] || repo=$(execute_with_retry --query --classify gh_failure \
                                gh repo view \
                                --json nameWithOwner \
                                --jq .nameWithOwner 2>"$noise_sink")                            || error "$err_not_found" "The current directory is not in a GitHub repository; use '--repo <owner/repo>'."
    [[ -n $pr_number || -z $repo ]] || pr_number=$(execute_with_retry --query --classify gh_failure \
                                                        gh pr view \
                                                            --json number \
                                                            --jq .number 2>"$noise_sink")       || error "$err_not_found" "The current branch has no pull request; give the pull request number."

    readonly pr_number
    readonly repo
    readonly watch
    readonly interval
    readonly timeout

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

        pr_number
        repo
        watch
        interval
        timeout

        --header "Core State:"
        --core-state
    )

    dump_vars "${_args[@]}" "$@"
}
