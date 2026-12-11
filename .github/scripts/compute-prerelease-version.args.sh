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
declare -x err_logic_error
declare -x err_tool_error
declare -x err_tool_not_found

# vm2 core lib constants
declare -x ci

# vm2 core lib defaults
declare -x default_minver_tag_prefix
declare -x default_minver_prerelease_id

# vm2 core lib variables

# this script's arguments
declare -x minver_tag_prefix=${MINVERTAGPREFIX:-"$default_minver_tag_prefix"}
declare -x minver_prerelease_id=${MINVERDEFAULTPRERELEASEIDENTIFIERS:-"$default_minver_prerelease_id"}  # the value comes from the CLI, or fromGitHub Actions vars MINVERDEFAULTPRERELEASEIDENTIFIERS, or $default_minver_prerelease_id. It must not be empty for pre-release.
declare -x reason=${REASON:-"pre-release build"}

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
            --minver-tag-prefix|-mp )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for ${_option,,}"
                minver_tag_prefix="$1"; shift
                ;;

            --minver-prerelease-id|-mi )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for ${_option,,}"
                minver_prerelease_id="$1"; shift
                ;;

            --reason|-r )
                (( $# >= 1 ))                                                                   || usage "$err_missing_argument" "Missing value for ${_option,,}"
                reason="$1"; shift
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

function verify_environment()
{
    verify_git                                                                                  || true
    return "$success"
}

function resolve_arguments()
{
    is_valid_minver_settings "$minver_tag_prefix" "$minver_prerelease_id"                       || true
    is_safe_gh_reason "$reason"                                                                 || true

    readonly minver_tag_prefix
    readonly minver_prerelease_id
    readonly reason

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

        minver_tag_prefix
        minver_prerelease_id
        reason

        --header "Core State:"
        --core-state
    )

    dump_vars "${_args[@]}" "$@"
}
