# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

declare -x script_name
declare -x lib_dir

declare -x success
declare -x err_argument_value
declare -x err_missing_argument
declare -x err_too_many_arguments
declare -x err_unknown_argument
declare -x err_logic_error
declare -x err_tool_not_found
declare -x err_invalid_repo
declare -x err_tool_error

declare -x ci

declare -x noise_sink

declare -x commit_sha=""
declare -x new_branch=""
declare -x check_out_new_branch=false
declare -x current_branch=''
declare -x default_branch=''

#-----------------------------------------------------------------------------------------------
# @description Parses the command-line arguments for 'move-commits-to-branch.sh'. Delegates common switches (help, quiet,
# verbose, trace, dry-run) to 'get_common_arg'. Recognizes '--commit-sha|-c', '--branch|-b', and '--check-out-new|-n'; any
# other argument is rejected.
#
# @arg $@ string Named options: '--commit-sha|-c <sha>', '--branch|-b <name>', '--check-out-new|-n'.
#
# @exitcode success=0: Arguments parsed successfully.
# @exitcode err_missing_argument: A recognized option is missing its required value.
# @exitcode err_unknown_argument: An unrecognized argument was given.
#
# Note: 'usage_if_requested' exits the process directly (via 'usage') when '--help'/'-h'/'-?' was given; it does not
#   return a code to this function's caller.
#
# @example
#   get_arguments --commit-sha ff5c2d1 --branch feature/my-feature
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

    while (( $# > 0 )); do
        _option="$1"; shift
        get_common_arg "$_option" && continue

        case "${_option,,}" in
            --branch|-b )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing branch name after '$_option'."
                new_branch="$1"; shift
                ;;

            --commit-sha|-c )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing commit SHA after '$_option'."
                commit_sha="$1"; shift
                ;;

            --check-out-new|-n )
                check_out_new_branch=true
                ;;

            # reserved: the options get_common_arg consumes before this case. This arm never runs: it lets ShellCheck
            # (SC2221/SC2222) flag any script-specific arm that reuses one of them, and it bugs out if the lists drift apart.
            -h|-\?|-v|-q|-x|-y|-gr|-md|--help|--verbose|--quiet|--trace|--dry-run|--graphical|--markdown )
                                                                                                exit_with_bug "'$_option' should have been consumed by get_common_arg." "'$_option' should have been consumed by get_common_arg."
                ;;

            * )                                                                                 usage "$err_unknown_argument" "Unknown argument '$_option'."
                ;;
        esac
    done

    return "$success"
}

function verify_environment()
{
    verify_git                                                                                  || exit_if_has_errors   # short circuit it right here: nothing can be done without Git!

    local -i _rc=$success

    # Note: fetch runs directly, not through execute: it only refreshes remote-tracking refs, and the checks below need them fresh, even in a dry run.
    git fetch origin 1>"$noise_sink"                                                            || with_error _rc "$err_tool_error" "Failed to fetch from remote."

    local -A _repo_state
    ((_rc!=success)) || get_repo_state "$(git rev-parse --show-toplevel)" _repo_state \
                                                                                                || with_error _rc "$err_invalid_repo" "Failed to obtain the name of the default branch from GitHub."
    ((_rc!=success)) || default_branch=${_repo_state[$key_default_branch]}
    ((_rc!=success)) || [[ -n $default_branch ]]                                                || with_error _rc "$err_invalid_repo" "Origin is not a GitHub repository: cannot determine its default branch."

    # Verify we're on the default branch (main)
    ((_rc!=success)) || current_branch=$(git branch --show-current)                             || with_error _rc "$err_tool_error" "Failed to get the current branch."
    ((_rc!=success)) || [[ "$current_branch" == "$default_branch" ]]                            || with_error _rc "$err_argument_value" "Invalid current branch '$current_branch': it must be the default branch '$default_branch'."

    ((_rc!=success)) || git merge-base --is-ancestor "origin/$default_branch" HEAD \
                                                                                                || with_error _rc "$err_logic_error" "Local '$default_branch' is behind 'origin/$default_branch'. Pull first."

    # Verify we don't have uncommitted changes
    ((_rc!=success)) || git diff-index --quiet HEAD --                                          || error "$err_logic_error" "You have uncommitted changes. Commit or stash them first."

    return "$success"
}

function resolve_arguments()
{
    local -i _rc=$success

    # validate we have a valid branch name != default_branch
    [[ -n $new_branch ]]                                                                        || with_error _rc "$err_missing_argument" "The option '--branch' is mandatory."
    ((_rc!=success)) || is_valid_branch_name "$new_branch"                                      || _rc=$?
    ((_rc!=success)) || [[ "$new_branch" != "$default_branch" ]]                                || error "$err_argument_value" "Invalid new branch name '$new_branch': it cannot be the default branch."

    # Verify we have a valid and existing SHA
    _rc=$success
    [[ -n $commit_sha ]]                                                                        || with_error _rc "$err_missing_argument" "The option '--commit-sha' is mandatory."
    ((_rc!=success)) || is_valid_commit_sha "$commit_sha"                                       || _rc=$?
    ((_rc!=success)) || git cat-file -e "$commit_sha^{commit}" 2>"$noise_sink" \
                                                                                                || with_error _rc "$err_argument_value" "Invalid commit '$commit_sha': it does not exist."
    ((_rc!=success)) || git merge-base --is-ancestor "$commit_sha" HEAD                         || with_error _rc "$err_argument_value" "Commit '$commit_sha' is not on '${current_branch:-HEAD}'."

    # freeze the arguments
    readonly commit_sha
    readonly check_out_new_branch
    readonly new_branch
    readonly current_branch
    readonly default_branch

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

        commit_sha
        check_out_new_branch
        new_branch
        current_branch
        default_branch

        --header "Core State:"
        --core-state
    )

    dump_vars "${_args[@]}" "$@"
}
