# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

declare -x script_name
declare -x lib_dir

# vm2 core lib exit codes
declare -x success
declare -x err_argument_value
declare -x err_missing_argument
declare -x err_too_many_arguments
declare -x err_unknown_argument
declare -x err_logic_error
declare -x err_not_directory
declare -x err_not_git_directory
declare -x err_tool_not_found

# vm2 core lib constants
declare -x ci
declare -x git_remotes_ns
declare -x vm2_repositories

# vm2 core lib variables
declare -x noise_sink

# this scripts arguments
declare -x repo_path
repo_path=$(pwd)
declare -x base_ref=${BASE_REF:-}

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
            -r|--repo-dir )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for '$_option'"
                repo_path="$1"
                shift
                ;;

            -b|--base-ref )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for '$_option'"
                base_ref="$1"
                shift
                ;;

            # reserved: the options get_common_arg consumes before this case. This arm never runs: it lets ShellCheck
            # (SC2221/SC2222) flag any script-specific arm that reuses one of them, and it bugs out if the lists drift apart.
            -h|-\?|-v|-q|-x|-y|-gr|-md|--help|--verbose|--quiet|--trace|--dry-run|--graphical|--markdown )
                                                                                                exit_with_bug "'$_option' should have been consumed by get_common_arg." "'$_option' should have been consumed by get_common_arg."
                ;;

            * )                                                                                 usage "$err_unknown_argument" "Unknown argument: $_option"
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
    local -i _rc=$success

    [[ -d $repo_path ]]                                                                         || with_error _rc "$err_not_directory" "Invalid directory '$repo_path': it does not exist."
    ((_rc!=success)) || is_inside_work_tree "$repo_path"                                        || with_error _rc "$err_not_git_directory" "Invalid directory '$repo_path': it is not in a Git working tree."
    ((_rc==success))                                                                            || return "$success"

    # Determine the commit range. CI always passes an explicit base ref (the PR's base branch)
    if [[ -z "$base_ref" ]]; then
        # for ad-hoc/manual runs with none given, default to "since this branch diverged from the repo's
        # default branch" -- the merge-base with origin/HEAD's target (e.g. origin/main) -- rather than
        # requiring the caller to already know a safe ref, or falling back to the root commit and
        # re-litigating the entire pre-convention history.
        local _default_ref=''

        # origin/HEAD, not @{upstream}, is the right signal
        _default_ref=$(git -C "$repo_path" symbolic-ref --short "${git_remotes_ns}origin/HEAD" 2>"$noise_sink") ||
            # here: @{upstream} means "the branch this one
            # pushes/pulls with," which for a normally-pushed feature branch (`git push -u origin <branch>`)
            # is a same-named remote branch, not the trunk it forked from -- its merge-base with HEAD is
            # HEAD itself, which would silently validate almost nothing. @{upstream} is only used as a
            # last-resort fallback, for a repo with no discoverable default branch at all.
            _default_ref=$(git -C "$repo_path" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>"$noise_sink") \
                                                                                                || true
        [[ -n $_default_ref ]]                                                                  || with_error _rc "$err_argument_value" "No base ref provided, there is no origin/HEAD default branch, and this branch has no" \
                                                                                                                                        "upstream tracking branch either. Pass a base ref explicitly, or set \$BASE_REF."
        ((_rc==success))                                                                        || return "$success"
        base_ref=$(git -C "$repo_path" merge-base HEAD "$_default_ref")                         || error "$err_argument_value" "Failed to compute the merge-base with '$_default_ref'."
        trace "No base ref given -- defaulting to the merge-base with '$_default_ref' (${base_ref:0:8})," \
              "i.e. commits since this branch diverged. Pass a base ref explicitly to check a different range."
    fi

    readonly repo_path
    readonly base_ref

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

        repo_path
        base_ref

        --header "Core State:"
        --core-state
    )

    dump_vars "${_args[@]}" "$@"
}
