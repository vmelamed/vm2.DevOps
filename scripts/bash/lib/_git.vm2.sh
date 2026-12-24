# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

#===============================================================================================
# This script defines functions for working with the Git repositories of the vm2 environment.
# It includes functions for resolving the vm2_repos directory and checking the state of Git repositories.
# It is assumed that the vm2 repositories are cloned under a single parent directory, that can be specified by
# 1. a command line argument, or
# 2. the environment variable $VM2_REPOS or
# 3. the parent directory of the repo root of this script:
#    1) if this script is in $vm2_repos/vm2.DevOps/scripts/bash/lib
#    2) the repo root should be $vm2_repos/vm2.DevOps
#    3) the parent directory of the repo root should be $vm2_repos
# 4. the hard-coded default value $default_vm2_repos_path - $HOME/repos/vm2
#===============================================================================================

# Circular include guard
(( ${__VM2_LIB_GIT_VM2_SH_LOADED:-0} == 1 )) && return 0
declare -ri __VM2_LIB_GIT_VM2_SH_LOADED=1

declare -x script_dir
declare -x lib_dir
declare -x noise_sink

# vm2 core lib exit codes
declare -x success
declare -x failure
declare -x positive
declare -x negative
declare -x err_invalid_arguments
declare -x err_argument_type
declare -x err_argument_value
declare -x err_invalid_nameref
declare -x err_not_found
declare -x err_not_file
declare -x err_not_directory
declare -x err_not_git_root
declare -x err_behind_latest_stable_tag
declare -x err_invalid_repo
declare -x err_found_too_many
declare -x err_repo_with_no_ci
declare -x err_dir_with_ci
declare -x err_dir_with_no_ci
declare -x err_not_git_directory
declare -x err_logic_error
declare -x err_invalid_branch
declare -x err_invalid_path
declare -x err_unknown
declare -x err_unexpected_error
declare -x err_repo_not_in_vm2_repos
declare -x err_invalid_repo_name
declare -x err_invalid_branch_name

# vm2 core lib constants
declare -x default_vm2_repos_path
declare -x default_sot
declare -x vm2_devops_repo_name
declare -x vm2_sot_repo_name
declare -x default_default_branch

# how a repository may be changed:
declare -xr mode_publish="publish"      # edit the files on top of 'origin/main', commit them to a new branch, and push it
declare -xr mode_inplace="inplace"      # edit the files in the current branch, and leave them uncommitted
declare -xr mode_skip="skip"            # touch nothing

declare -xra repo_change_modes=(
    "$mode_publish"
    "$mode_inplace"
    "$mode_skip"
)
declare -x repo_change_modes_str
repo_change_modes_str=$(IFS=,; echo "${repo_change_modes[*]}")
readonly repo_change_modes_str


# get_devops_parent cache
declare __devops_parent=''

#-----------------------------------------------------------------------------------------------
# @description Returns the parent directory of the vm2.DevOps repository, which is expected to
#   be the parent of ALL vm2.* projects, because, the vm2.DevOps repository should be cloned
#   into the same parent directory as the other vm2.* repositories. This directory is often
#   referred to as $VM2_REPOS, and is used by scripts that operate on multiple vm2.*
#   repositories.
#
# Notes:
#   - The function caches the result in a private variable to avoid repeated computation.
#   - If the script is not located in a Git repository, or if the repository is in a detached
#     HEAD state, the function will exit with an error.
#
# @exitcode success=0: The parent directory was resolved (or was already cached).
# @exitcode err_logic_error=67: The parent directory could not be resolved (e.g. the script is
#   not inside a Git working tree, or the repository is in a detached HEAD state).
#
# @stdout The absolute path of the parent directory of the vm2.DevOps repository.
# @example
#   parent_dir=$(get_devops_parent)
#-----------------------------------------------------------------------------------------------
function get_devops_parent()
{
    if [[ -z $__devops_parent ]]; then
        local _root
        local -i _rc=$success

        # shellcheck disable=SC2015
        root_working_tree "$lib_dir" _root &&
        __devops_parent=$(dirname "$_root" 2> "$noise_sink")                                    || with_error _rc "$err_logic_error" "Failed to resolve the parent directory of the vm2.DevOps repo from the script directory '$lib_dir'." \
                                                                                                                                     "Ensure that the script is located in '$VM2_REPOS/vm2.DevOps/scripts/bash/lib' and" \
                                                                                                                                     "that the repository is not in a detached HEAD state."
        ((_rc==success))                                                                        || return "$_rc"

        readonly __devops_parent
    fi

    printf "%s\n" "$__devops_parent"
}

#-----------------------------------------------------------------------------------------------
# @description Validates that:
#   1) the specified directory (or repository name $1 - resolved under "$vm2_repos") exists
#   2) it is the root of a Git repository working tree
#   3) it has GitHub Actions workflows in the .github/workflows directory
#   4) it is on the specified branch (or the currently checked-out branch if none is
#      specified)
#   5) it is at or ahead of the latest stable tag of that branch
#
# @arg $1 string _repo the repository name, or a path (absolute or relative) of the
#   repository, e.g. "vm2.MyRepo" or "repos/vm2/vm2.MyRepo".
# @arg $2 string _vm2_repos the parent directory of all vm2 repositories, where the repository
#   named by $2 can also be located if it is given by name only. MUST be previously resolved,
#   e.g., by `resolve_vm2_repos`.
# @arg $3 string _branch the branch to check against the latest stable tag (optional, default:
#   the currently checked-out branch)
# @arg $4 bool _should_fetch flag whether to ensure fresh Git status (optional, default:
#   'true').
#
# Note: this function is internal and should not be called directly from outside the script.
#
# @exitcode success=0: the repository directory exists and meets all the criteria above
# @exitcode err_not_found=9: could not find the repository directory from $repo_name and
#   $vm2_repos
# @exitcode err_not_git_directory=80: the resolved path is not a Git repository
# @exitcode err_not_git_root=81: the resolved path exists and is inside a Git repository, but
#   is not the working tree root
# @exitcode err_behind_latest_stable_tag=82: the repository is behind the latest stable tag of
#   the specified branch
# @exitcode err_repo_with_no_ci=85: the repository has no GitHub Actions workflows in
#   '$repo_path/.github/workflows'
# @exitcode err_invalid_branch=84: the repository is not on the expected branch (when $3 is
#   given)
# @exitcode N Whatever `verify_on_or_after_latest_stable_tag` returns on error.
#
# @stdout the absolute path to the working tree root of the resolved repository
#
# @example
#   __validate_repo_root "$vm2_repos" "vm2.Glob"
#-----------------------------------------------------------------------------------------------
function __validate_repo_root()
{
    (( $# >= 2 && $# <= 4 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 or 3 arguments (provided $#):" \
                                                                                                                                "  - repository name, or, the absolute or relative path to the repository, e.g. 'vm2.MyRepo' or './my_repos/vm2_packages/vm2.MyRepo'" \
                                                                                                                                "  - the parent directory of all vm2 repositories where the repository can be located as well (e.g. \$VM2_REPOS or \$(get_devops_parent))" \
                                                                                                                                "  - the branch to check against the latest stable tag (optional, default: the currently checked out branch)"
    [[ ! -v 1 || -n $1 ]]                                                                       || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the repository name or path, to be non-empty (provided '${1-<missing>}')."
    [[ ! -v 2 || -d $2 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 2, the vm2 repositories parent, to be a path to a directory resolved by 'resolve_vm2_repos()' (provided '${2-<missing>}')."
    [[ ! -v 3 || -z $3 ]] || is_branch_name "$3"                                                || bug "$err_invalid_branch_name" "${FUNCNAME[0]}() requires optional argument 3 to be a valid Git branch name (provided '${3-<missing>}')."
    [[ ! -v 4 ]] || is_boolean "$4"                                                             || bug "$err_argument_type"     "${FUNCNAME[0]}() requires optional argument 4 to be 'true' or 'false' (provided '${4-<missing>}')."
                                                                                                exit_if_has_bugs

    # Since this is an internal function, it is expected to be called only from within this script and not directly by the user,
    # so all bad inputs should've been already validated by the caller (from this script), therefore are considered bugs

    local _repo=$1
    local _vm2_repos=$2
    local _branch=${3:-}
    local _should_fetch=${4:-true}
    local _path # the full repo path
    local -i _rc=$success
    local _root

    # try to resolve repo_path relative to $_vm2_repos

    # 1) the specified directory exists
    #    - try to resolve the repository path from the parameter alone,
    #      i.e., the current working directory or the absolute path provided as the first argument
    #    - or try to resolve the repository path relative to $_vm2_repos
                            _path=$(realpath -e -- "$_repo" 2> "$noise_sink") ||
                            _path=$(realpath -e -- "$_vm2_repos/${_repo#/}" 2> "$noise_sink")   || with_error _rc "$err_not_found" "Failed to find the repository '$_repo' in the current directory or in '$_vm2_repos'."
    ((_rc==success))                                                                            || return "$_rc"

    trace "Resolved the path of the repository '$_repo' as '$_path' from the _repo parameter directly, or from vm2_repos/_repo"

    # 2) it is a root of the Git repository's working directory
    ((_rc!=success)) || root_working_tree "$_path" _root 2> "$noise_sink"                       || with_error _rc "$err_not_git_directory" "The repository '${_repo}' at '${_path}' path is not a git repository."
    ((_rc!=success)) || [[ "$_path" == "$_root" ]]                                              || with_error _rc "$err_not_git_root" "The repository '${_repo}' at '${_path}' is not the root of the git repository working tree."
    ((_rc==success))                                                                            || return "$_rc"

    # 3) it has GitHub Actions workflows in the .github/workflows directory
    ((_rc!=success)) || [[ -d "$_path/.github/workflows" ]]                                     || with_error _rc "$err_repo_with_no_ci" "The  repository'${_repo}' does not have GitHub Actions workflows in '${_path}/.github/workflows'."

    # 4) it is on the specified branch (if not empty which stands also for "the current branch")
    local _current_branch
    _current_branch=$(git -C "$_path" branch --show-current 2>"$noise_sink")

    ((_rc!=success)) || [[ -z "${_branch:-}" || "$_branch" == "$_current_branch" ]]             || with_error _rc "$err_invalid_branch" "The repository '${_repo}' at '${_path}' is not on the branch '${_branch}'."

    # 5) it is at or ahead of the latest stable tag (possibly forcing fetch) of the current branch.
    ((_rc!=success)) || verify_on_or_after_latest_stable_tag "$_path" "$_should_fetch"          || _rc=$?

    return "$_rc"
}

declare -a vm2_repos_instructions=(
    "Create a single directory for all vm2.* repositories. "
    "Clone the vm2.DevOps, vm2.Templates, and all vm2.* repositories that you work on into it."
    "Then, either:"
    "  - provide the path to that directory as an argument to the script using the '--vm2-repos <path>' option, or"
    "  - set the environment variable \$VM2_REPOS to the path of that directory, or"
    "  - start the script from the cloned vm2.DevOps repository in that directory."
)

#-----------------------------------------------------------------------------------------------
# @description Resolves the vm2_repos directory (the parent directory of all vm2 repositories)
#   from, in order of preference:
#   1) the parameter $1 (usually coming from the command-line option --vm2-repos), or
#   2) the environment variable $VM2_REPOS, or
#   3) the parent directory of vm2.DevOps's own repository root (via get_devops_parent), or
#   4) the hard-coded default default_vm2_repos_path "$HOME/repos/vm2"
#
# Once resolved, it also validates that:
#   1) the directory is the parent of the vm2.DevOps repository
#   2) that vm2.DevOps is on the branch specified by @arg3
#   3) that vm2.DevOps is at or ahead of its latest stable tag
#   4) the directory is the parent of the SoT repository - vm2.Templates
#   5) that vm2.Templates (SoT) is on the branch specified by @arg4
#   6) that vm2.Templates (SoT) is at or ahead of its latest stable tag
#
# @arg $1 nameref to a variable referencing the path to the directory to use as the parent
#   directory of all vm2 repositories (can be empty, default: $VM2_REPOS, or the parent
#   directory of vm2.DevOps's repository root). Usually used with a parameter like
#   '--vm2-repos' on the command line. The resolved directory is returned back via the nameref
#   provided here - in argument 1.
# @arg $2 string the branch name for the vm2.DevOps repository (optional, default: the current
#   branch). The function checks if the vm2.DevOps repository is on this branch.
# @arg $3 string the branch name for the vm2.Templates repository (optional, default: the
#   current branch). The function checks if the vm2.Templates repository is on this branch.
#
# @exitcode success=0: the vm2_repos directory was successfully resolved and validated
# @exitcode err_not_directory=17: the parameter, $VM2_REPOS, or the resolved default is not a
#   valid, existing directory
# @exitcode N propagated from __validate_repo_root (e.g. $err_not_found, $err_repo_with_no_ci,
#   $err_behind_latest_stable_tag) if vm2.DevOps or vm2.Templates fail validation under the
#   resolved directory
#
# @example
#   resolve_vm2_repos vm2_repos "main" "main"
#-----------------------------------------------------------------------------------------------
# shellcheck disable=SC2120
function resolve_vm2_repos()
{
    (( $# >= 1 && $# <= 3 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 to 3 arguments (provided $#):" \
                                                                                                                                "  - name of a variable to store the vm2_repos directory" \
                                                                                                                                "  - the branch name for the vm2.DevOps repository (optional, default: the current branch)." \
                                                                                                                                "  - the branch name for the vm2.Templates repository (optional, default: the current branch)."
    [[ ! -v 1 ]] || is_mutable "$1"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 1 to name a writable variable for the vm2 repositories directory (provided '${1-<missing>}')."
                                                                                                exit_if_has_bugs

    local -n __vm2_repos="$1"
    local _repos=$__vm2_repos
    local -i _rc="$success"

    [[ -z "$_repos" || -d "$_repos" ]]                                                          || with_error _rc "$err_not_directory"  "Invalid vm2 repositories directory '${_repos-<missing>}': it does not exist."
    [[ -z ${2:-} ]] || is_valid_branch_name "$2"                                                || _rc=$?
    [[ -z ${3:-} ]] || is_valid_branch_name "$3"                                                || _rc=$?
    ((_rc==success))                                                                            || return "$_rc"

    local _devops_branch=${2:-}
    local _sot_branch=${3:-}

    # try to resolve vm2_repos in the order of preference:
    #   1) argument $1 (usually coming from a script command line option --vm2-repos)
    #   2) environment variable $VM2_REPOS
    #   3) the lib/ directory
    #   4) the hardcoded default location ${HOME}/repos/vm2_repos

    # #1: argument $1 (usually coming from a script command line option --vm2-repos)
    if [[ -n "${_repos:-}" && -d "$_repos" ]]; then
        trace "vm2_repos='$_repos' from argument '$1'"
    # #2: environment variable $VM2_REPOS
    elif [[ -n "${VM2_REPOS:-}" && -d "$VM2_REPOS" ]]; then
        _repos="$VM2_REPOS"
        trace "vm2_repos='$_repos' from environment variable '\$VM2_REPOS=$VM2_REPOS'"
    # #3: the lib/ directory
    elif _repos="$(get_devops_parent)"; then
        trace "vm2_repos='$_repos' from the location of $vm2_devops_repo_name."
    # #4: the hardcoded default location ${HOME}/repos/vm2_repos
    else
        [[ -d $default_vm2_repos_path ]]                                                        || with_error _rc "$err_not_directory" "Failed to resolve the parent directory of the vm2 repositories." \
                                                                                                                                       "${vm2_repos_instructions[@]}"
        ((_rc!=success)) || _repos=$default_vm2_repos_path
        ((_rc!=success)) || trace "vm2_repos='$_repos' from the default location '$default_vm2_repos_path'"
    fi

    ((_rc==success))                                                                            || with_error _rc "$err_not_directory" "Failed to resolve the parent directory of the vm2 repositories." \
                                                                                                                                       "${vm2_repos_instructions[@]}"

    # ensure $vm2_repos is an existing, absolute path:
    ((_rc!=success)) || _repos=$(realpath -e "$_repos" 2> "$noise_sink")                        || with_error _rc "$err_not_directory" "The resolved parent directory for the vm2 repositories '$_repos' does not exist or is not a directory." \
                                                                                                                                       "${vm2_repos_instructions[@]}"

    # 1) validate that $vm2_repos is the parent directory of the git repository vm2.DevOps;
    # 2) it is on the specified branch;
    # 3) it is at or ahead of the latest stable tag:
    ((_rc!=success)) || __validate_repo_root "$vm2_devops_repo_name" "$_repos" "$_devops_branch" \
                                                                                                || with_error _rc "$err_logic_error" "The branch '$_devops_branch' of the repository '$vm2_devops_repo_name' does not appear in a clean state:" \
                                                                                                                                     "$(error_message $?)"

    # validate that $vm2_repos is the parent directory of the git repository vm2.Templates;
    # it is on the main branch;
    # and it is at or ahead of the latest stable tag:
    ((_rc!=success)) || __validate_repo_root "$vm2_sot_repo_name" "$_repos" "$_sot_branch"      || with_error _rc "$err_logic_error" "The branch '$_sot_branch' of the repository '$vm2_sot_repo_name' does not appear in a clean state:" \
                                                                                                                                     "$(error_message $?)"

    ((_rc!=success)) || __vm2_repos="$_repos"
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Internal helper used by resolve_repo_root. Searches for a directory with the
#   given name (or relative path) under a specified parent directory, skipping common noise
#   directories (.git, node_modules, .cache, bin, obj, TestResults, etc.) during the search.
#
# @arg $1 string start_from - parent directory under which to search for the specified
#   directory
# @arg $2 string look_for - directory name or relative path to search for
# @arg $3 nameref _result_dir - name of a variable to receive the resolved directory path
#
# @exitcode success=0: exactly one matching directory is found, and it is inside a Git
#   repository
# @exitcode err_not_git_directory=80: exactly one matching directory is found, but it is not
#   inside a Git repository
# @exitcode err_found_too_many=10: multiple matching directories are found
# @exitcode err_not_found=9: no matching directory is found
#
# @example
#   __search_repo_dir <start-from> <directory-name> <variable-name-to-receive-result>
#-----------------------------------------------------------------------------------------------
function __search_repo_dir()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - the search root" \
                                                                                                                                "  - the directory name or relative path to find" \
                                                                                                                                "  - the name of a variable to receive the resolved directory path"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1, the search root, to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_path "$2"                                                                || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 2, the directory name or relative path to find, to be valid path (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the found directory (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    # Since this is an internal function, it is expected to be called only from within this script and not directly by the user,
    # so all bad inputs should've been already validated by the caller (from this script), therefore are considered bugs

    local _start_from=$1
    local _look_for=$2
    local -n __result_dir="$3"
    [[ $_start_from == /* ]] || _start_from=./$_start_from


    local _found_repo_dirs=0
    local _found_dirs=0
    local _in_repo_dir=""
    local _dir=""

    local _dir_rel_path
    # remove the start_from prefix and the following slash, so that the path is relative to the search root and can be concatenated with the search prefix '*/'
    _dir_rel_path="${_look_for#"$_start_from"}"
    _dir_rel_path="${_dir_rel_path#/}"

    local _d
    while IFS= read -r _d; do

        if is_inside_work_tree "$_d"; then
            # good candidate - inside a git repository
            _in_repo_dir="$_d"
            (( ++_found_repo_dirs ))
        else
            # plain directory, it is not inside a git repository
            _dir="$_d"
            (( ++_found_dirs ))
        fi

    done < <(find "$_start_from" \
                  \( -name .git \
                  -o -name node_modules \
                  -o -name .cache \
                  -o -name .nuget \
                  -o -name .dotnet \
                  -o -name .local \
                  -o -name .npm \
                  -o -name .cargo \
                  -o -name .rustup \
                  -o -name __pycache__ \
                  -o -name bin \
                  -o -name obj \
                  -o -name artifacts \
                  -o -name TestResults \
                  -o -name BenchmarkDotNet.Artifacts \
                  \) -prune \
                  -o -type d -path "*/$_dir_rel_path" -print 2>"$noise_sink")

    (( _found_repo_dirs + _found_dirs == 0 ))                                       && return "$err_not_found"
    (( _found_repo_dirs == 1 ))                     && __result_dir="$_in_repo_dir" && return "$success"
    (( _found_repo_dirs == 0 && _found_dirs == 1 )) && __result_dir="$_dir"         && return "$err_not_git_directory"

    return "$err_found_too_many"
}

#-----------------------------------------------------------------------------------------------
# @description Finds the root directory of a Git repository working tree by searching for a
#   directory with the given name (or relative path) under a specified vm2 parent directory
#   (expected to be already resolved, or falling back to a slower search under $HOME). The
#   target directory does not need to be a Git repository. If it is not, the resolved "root"
#   is instead the nearest parent directory containing a '.github/workflows' directory, or the
#   found directory itself if no such parent is found.
#
#   Note: This method uses `find` and parent directory traversal, so it is slow!
#   Prefer functions like `root_working_tree` that operate directly on known Git repository
#   directories, or `$initial_cwd`.
#
# @arg $1 string vm2_repos - parent directory under which to search for the specified
#   directory (resolved vm2_repos)
# @arg $2 string dir_path - directory name or relative path to search for (if empty, the
#   default is the current directory)
# @arg $3 nameref to a variable to store the absolute path of the root of the Git repository
#   containing the found directory (or, if the found directory is not a Git repository, the
#   nearest ancestor with CI configuration -- or the found directory itself if none exists)
# @arg $4 nameref to a variable to store the absolute path of the found directory
#
# @exitcode success=0: exactly one matching directory with a Git repository is found
#   and it has CI configuration
# @exitcode err_not_found=9: no matching directory was found, neither under $vm2_repos nor
#   under $HOME (fatal)
# @exitcode err_found_too_many=10: multiple matching directories were found (fatal)
# @exitcode err_invalid_repo=83: the matching directory's Git working tree root could not be
#   resolved
# @exitcode err_repo_with_no_ci=85: exactly one matching Git repository working tree directory
#   was found, but it has no CI configuration
# @exitcode err_repo_not_in_vm2_repos=91: the root of the found repository is not a direct child
#   of $vm2_repos
# @exitcode err_dir_with_ci=86: exactly one matching directory is found; it is not in a Git
#   repository, but it or one of its ancestors has CI configuration (the namerefs are set: that
#   ancestor is the root to initialize as a repository)
# @exitcode err_dir_with_no_ci=87: exactly one matching directory is found, but it is not a
#   Git repository and no ancestor up to $HOME (or /) has CI configuration
# @exitcode err_not_directory=17: argument 1 is not an existing directory
#
# @example
#   local repo_root abs_repo_path
#   resolve_repo_root "$vm2_repos" "$repo_path" repo_root abs_repo_path || rc=$?
#   (( rc == success || rc == err_dir_with_ci )) || exit "$rc"
#-----------------------------------------------------------------------------------------------
function resolve_repo_root()
{
    (( $# == 4 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 4 arguments (provided $#):" \
                                                                                                                                "  - the parent directory under which to search for the vm2 repository (resolved vm2_repos)" \
                                                                                                                                "  - path to a directory inside the vm2 repository working tree (if empty, the default is the current directory)" \
                                                                                                                                "  - the name of the variable to store the absolute path of the root of the Git repository containing the found directory" \
                                                                                                                                "  - the name of the variable to store the absolute path of the found directory"
    [[ ! -v 1 ]] || is_path "$1"                                                                || bug "$err_invalid_path"      "${FUNCNAME[0]}() requires argument 1, the path to the parent of all vm2 repositories, to be a valid path (provided '${1-<missing>}')."
    [[ ! -v 2 || -z $2 ]] || is_path "$2"                                                       || bug "$err_invalid_path"      "${FUNCNAME[0]}() requires argument 2, the path to a directory inside the vm2 repository working tree, to be a valid path (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the root of the Git repository that contains the found directory (provided '${3-<missing>}')."
    [[ ! -v 4 ]] || is_mutable "$4"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 4 to name a writable variable for the absolute path of the found directory (provided '${4-<missing>}')."
                                                                                                exit_if_has_bugs

    local -i _rc="$success"

    [[ ! -v 1 || -d $1 ]]                                                                       || with_error _rc "$err_not_directory" "Invalid path to the parent of all vm2 repositories '${1-<missing>}'."
    ((_rc==success))                                                                            || return "$_rc"

    local _repos=$1
    local _dir_path="${2:-"$(pwd)"}"
    local -n __repo_root_ref="$3"
    local -n __in_repo_dir_ref="$4"

    __repo_root_ref=''
    __in_repo_dir_ref=''

    trace "Searching for '${_dir_path-<missing>}' under '\$vm2_repos=${_repos-<missing>}'..."

    local _in_repo_dir=''
    local _dir=''
    local _repo_root=''
    local _found_dir=''

    # find a directory with the same sub-path under $vm2_repos and check if it is a git work tree root (if root_only is true)
    __search_repo_dir "$_repos" "$_dir_path" _found_dir || _rc=$?
    if (( _rc == err_not_found )); then
        # we didn't find it under vm2_repos, let's search under $HOME - it will take a lot longer though...
        trace "Searching for '${_dir_path-<missing>}' under '\$HOME=$HOME'..."
        __search_repo_dir "$HOME" "$_dir_path" _found_dir || _rc=$?
    fi

    case "$_rc" in
        "$success" )
            # we found repo directory, find the root of the repository and check if it has CI configuration
            _in_repo_dir=$_found_dir
            root_working_tree "$_in_repo_dir" _repo_root                                        || with_error _rc "$err_invalid_repo" "Failed to get the root of the repository working tree for '$_in_repo_dir'."

            # check if the root is under _repos (VM2_REPOS) as it should be
            local _repo_root_parent
            ((_rc!=success)) || {
                                    _repo_root_parent=$(realpath "$(dirname "$_repo_root")")
                                    [[ $_repo_root_parent == "$_repos" ]]
                                }                                                               || with_error _rc "$err_repo_not_in_vm2_repos" "The repository root '$_repo_root' is not under the expected VM2 repositories directory '$_repos'."
            ((_rc==success))                                                                    || return "$_rc"

            # check if the repository has CI configuration (is it initialized with setup-repo.sh)?
            [[ -d "$_repo_root/.github/workflows" ]]                                            || _rc="$err_repo_with_no_ci"
            ;;

        "$err_not_git_directory" )
            # the directory exists but is not a git repository
            _dir=$_found_dir

            # walk the path up until we find a CI configuration
            _rc=$err_dir_with_ci
            while [[ ! -d "$_found_dir/.github/workflows" ]]; do
                _found_dir=$(dirname "$_found_dir")
                [[ $_found_dir == "$HOME" || $_found_dir == "/" ]] && _rc="$err_dir_with_no_ci" && break
            done

            case "$_rc" in
                "$err_dir_with_ci" )
                    # we found a CI configuration, return
                    #   - the directory with the CI configuration as the repo root, but
                    #   - the found directory as the resolved path and
                    #   - with the error code indicating that it is not a git repository (yet?)
                    # the root can be initialized as a repository
                    _repo_root="$_found_dir"
                    _in_repo_dir="$_dir"
                    ;;

                "$err_dir_with_no_ci" )
                    # we didn't find CI configuration, return
                    #   - the found directory as the repo root (it may not be a repository, but at least it is the closest we got to the provided path)
                    #   - the found directory also as the resolved path and
                    #   - with the error code indicating that it's a directory with no CI configuration
                    _repo_root="$_dir"
                    _in_repo_dir="$_dir"
                    ;;

                * ) exit_with_bug "$err_unexpected_error" "${FUNCNAME[0]}() caught the unexpected error code '$_rc'."
            esac
            ;;

        "$err_not_found" )
            error "$_rc" "Failed to find the repository directory '${_dir_path-<missing>}' under '${_repos-<missing>}' or under '\$HOME'."
            return "$_rc"
            ;;

        "$err_found_too_many" )
            error "$_rc" "Found more than one the repository directories '${_dir_path-<missing>}'."
            return "$_rc"
            ;;

        * ) error "$err_unexpected_error"
            ;;
    esac

    __repo_root_ref="$_repo_root"
    __in_repo_dir_ref="$_in_repo_dir"

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Resolves the path to the SoT (Source of Truth) shared content directory inside
#   the vm2.Templates repository (named by $vm2_sot_repo_name), expected to be located under
#   $vm2_repos.
#
# @arg $1 string vm2_repos - the parent directory where all the vm2 repositories are cloned
#   (required, non-empty, must be an existing directory)
# @arg $2 string _repo_root_ref - the name of the variable to store the absolute path of the
#   path to the SoT shared content directory (required, non-empty)
# @arg $3 string sot - the SoT directory name relative to the vm2.Templates repository
#   (optional, non-empty, defaults to '$default_sot')
#
# @exitcode success=0: the SoT shared content directory is found at the expected location
# @exitcode err_not_directory=17: the SoT shared content directory does not exist at the
#   expected conventional location  ('$vm2_repos/$vm2_sot_repo_name/templates/$sot/content')
#
# @stdout the absolute path to the SoT shared content directory
#
# @example
#   get_vm2_sot_path "$vm2_repos" sot_path "AddNewPackage"
#-----------------------------------------------------------------------------------------------
function get_vm2_sot_path()
{
    (( $# == 2 || $# == 3 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 or 3 arguments (provided $#):" \
                                                                                                                                "  - the path to the parent directory of all vm2 repositories (use resolve_vm2_repos function, usually \$VM2_REPOS)" \
                                                                                                                                "  - the name of a variable to store the absolute path of the path to the source of truth (SoT)" \
                                                                                                                                "  - the SoT directory name (optional, defaults to '$default_sot')"
    [[ ! -v 1 ]] || is_path "$1"                                                                || bug "$err_invalid_path"      "${FUNCNAME[0]}() requires argument 1, the vm2 repositories parent directory, to be a valid, existing path (provided '${1-<missing>}'). Use the function resolve_vm2_repos()."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2 to name a writable variable for the path to the SoT shared content directory (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_filename "$3"                                                            || bug "$err_invalid_path"      "${FUNCNAME[0]}() requires optional argument 3 to be the name of a source-of-truth (SoT) directory (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local -i _rc="$success"

    [[ -d $1 ]]                                                                                 || with_error _rc "$err_not_directory" "${FUNCNAME[0]}() requires argument 1, the vm2 repositories parent directory, to be a valid, existing path (provided '${1-<missing>}'). Use the function resolve_vm2_repos()."
    ((_rc==success))                                                                            || return "$_rc"

    local _vm2_repos="$1"
    local -n __vm2_sot="$2"
    local _source="${3:-$default_sot}"
    local _sot_dir="$_vm2_repos/$vm2_sot_repo_name/templates/$_source/content"

                        [[ -d "$_sot_dir" ]]                                                    || with_error _rc "$err_not_directory" "The SoT shared content directory is not found at the expected conventional location '$_sot_dir'. Make sure it exists or correct the parameter/environment variable."
    ((_rc!=success)) || __vm2_sot=$_sot_dir

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Decides how a repository may be changed:
#   - 'publish': on '$default_default_branch', clean, and identical to its 'origin' counterpart after a fetch, so a branch
#     can be created, committed, and pushed
#   - 'inplace': the files are edited in the current branch and nothing is committed; also for a directory that is not
#     a Git repository yet (e.g. a project that setup-repo.sh has not initialized)
#   - 'skip': uncommitted changes exist, so the repository is left untouched
#
# @arg $1 string Path to the repository's working tree, or to a directory that is not a Git repository yet.
# @arg $2 nameref Receives 'publish', 'inplace', or 'skip'.
# @arg $3 nameref Receives a human-readable explanation for the summary.
#
# @exitcode success=0: always.
#
# @example
#   classify_repo "$VM2_REPOS/vm2.Ulid" mode reason; [[ $mode == publish ]] || echo "$reason"
#-----------------------------------------------------------------------------------------------
function classify_repo()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - the repository path" \
                                                                                                                                "  - the mode" \
                                                                                                                                "  - the reason"
    [[ ! -v 1 || -d "$1" ]]                                                                     || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1 to be a valid repository path (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2 to name a writable variable for the update mode (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the reason for the mode (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local _repo=$1
    local -n __mode_ref=$2
    local -n __reason_ref=$3
    local _branch

    # first: every git command below would fail here, and the empty output would read as "clean, on branch ''"
    if ! is_inside_work_tree "$_repo"; then
        __mode_ref=$mode_inplace
        __reason_ref="not a Git repository; edited in place, nothing committed"
        return "$success"
    fi

    if [[ -n $(git -C "$_repo" status --porcelain) ]]; then
        __mode_ref=$mode_skip
        __reason_ref="uncommitted changes; left untouched"
        return "$success"
    fi

    _branch=$(git -C "$_repo" branch --show-current)
    if [[ $_branch != "$default_default_branch" ]]; then
        __mode_ref=$mode_inplace
        __reason_ref="on branch '$_branch', not '$default_default_branch'; edited in place, nothing committed"
        return "$success"
    fi

    if ! git -C "$_repo" remote get-url origin > /dev/null 2>&1; then
        __mode_ref=$mode_inplace
        __reason_ref="no 'origin' remote; edited in place, nothing committed"
        return "$success"
    fi

    if ! git -C "$_repo" fetch --quiet origin "$default_default_branch" > /dev/null 2>&1; then
        __mode_ref=$mode_inplace
        __reason_ref="could not fetch 'origin/$default_default_branch'; edited in place, nothing committed"
        return "$success"
    fi

    if [[ $(git -C "$_repo" rev-list --count "origin/$default_default_branch...$default_default_branch") != 0 ]]; then
        __mode_ref=$mode_inplace
        __reason_ref="not identical to 'origin/$default_default_branch'; edited in place, nothing committed"
        return "$success"
    fi

    __mode_ref=$mode_publish
    __reason_ref="on '$default_default_branch', clean, identical to 'origin/$default_default_branch'"
}
