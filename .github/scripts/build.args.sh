# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

declare -x script_name

# vm2 core lib exit codes
declare -x success
declare -x err_not_found
declare -x err_too_many_arguments
declare -x err_unknown_argument
declare -x err_tool_not_found

# vm2 core lib constants
declare -x ci
declare -x dump_common_dotnet_args

# vm2 core lib defaults

# vm2 core lib variables

# this scripts arguments
build_project=${BUILD_PROJECT:-}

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
        _option="$1"
        shift
        get_common_arg "$_option" && continue

        get_common_dotnet_arg "$_option" "${1:-}" && {
            (( $# >= 1 )) && shift
            continue
        }

        [[ "$_option" != -* ]]                                                                  || usage "$err_unknown_argument" "Unknown argument: $_option"

        ! $_positional_arg_set                                                                  || usage "$err_too_many_arguments" "Multiple build projects specified: $_option"
        build_project="$_option"
        _positional_arg_set=true
    done

    return "$success"
}

function verify_environment
{
    verify_dotnet                                                                               || true

    return "$success"
}

function resolve_arguments()
{
    # sanitize inputs
    if [[ -z $build_project ]]; then
        local -a _projects=()

        begin_scope
        set_null_glob true

            # search for *.slnx|*.sln|*.csproj file in the current directory
            _projects=(./*.slnx)
            (( ${#_projects[@]} > 0 )) || _projects=(./*.sln)
            (( ${#_projects[@]} > 0 )) || _projects=(./*.csproj)

        end_scope

        (( ${#_projects[@]} > 0 ))                                                              || error "$err_not_found" "No build project (*.slnx, *.sln, *.csproj) was specified or found in the current directory."
        build_project=${_projects[0]:-}
        (( ${#_projects[@]} == 1 ))                                                             || warning "Multiple projects found: (${_projects[*]}), using the first one: '$build_project'."
        trace "Auto-detected build project: $build_project"
    fi

    is_safe_path "$build_project"                                                               || true
    sanitize_common_dotnet_args "$build_project"

    readonly build_project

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

        build_project

        "${dump_common_dotnet_args[@]}"

        --header "Core State:"
        --core-state
    )

    dump_vars "${_args[@]}" "$@"
}
