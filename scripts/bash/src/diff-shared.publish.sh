# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

#===============================================================================================
# The Git side of diff-shared.sh: what may be done in each target repository, and the branch, the commit, the push, and the
# pull request with the changes. The files themselves are handled in diff-shared.functions.sh.
#===============================================================================================

declare -x script_name

# vm2 core lib exit codes
declare -x success
declare -x negative
declare -x err_invalid_arguments
declare -x err_argument_value
declare -x err_invalid_nameref
declare -x err_not_directory
declare -x err_logic_error
declare -x err_tool_error

# vm2 core lib constants
declare -x vm2_devops_repo_name
declare -x vm2_sot_repo_name
declare -x default_default_branch
declare -x git_heads_ns

# this script arguments
declare -x vm2_repos
declare -x diff_only
declare -x files_only
declare -x in_place
declare -x create_pr

# The branch for the changes: the same name in every repository that this run changes
declare -x sync_branch
sync_branch="diff-shared/$(date +%Y-%m-%d-%H-%M-%S)"
readonly sync_branch

declare -xr sync_title="ci: sync the shared files with $vm2_sot_repo_name"

# What may be done in a target repository:
declare -x mode_publish      # edit the files on top of 'origin/main', commit them to a new branch, and push it
declare -x mode_inplace      # edit the files in the current branch, and leave them uncommitted
declare -x mode_skip         # touch nothing

#-----------------------------------------------------------------------------------------------
# @description Decides what may be done in a target repository, before anything is changed. Reads only, except for the fetch.
#
# Notes:
#   - vm2.DevOps and vm2.Templates are never switched or fast-forwarded: that would replace the running scripts or the
#     source of truth in the middle of the run.
#   - Untracked files count as uncommitted changes: otherwise they would get into the commit with the shared files.
#
# @arg $1 string The root of the repository's working tree.
# @arg $2 nameref Receives '$mode_publish', '$mode_inplace', or '$mode_skip'.
# @arg $3 nameref Receives the reason, for the user.
#
# @exitcode success=0: always.
#
# @example
#   plan_target "$target_root" mode reason
#-----------------------------------------------------------------------------------------------
function plan_target()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - the root of the repository" \
                                                                                                                                "  - the mode" \
                                                                                                                                "  - the reason"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1, the root of the repository, to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2 to name a writable variable for the mode (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the reason (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local _root=$1
    local -n __mode_out=$2
    local -n __reason_out=$3

    __mode_out=$mode_inplace

    if $diff_only || $files_only; then
        __reason_out="only the files: no Git operations"
        return "$success"
    fi

    if ! is_inside_work_tree "$_root"; then
        __reason_out="not a Git repository yet"
        return "$success"
    fi

    local _branch
    _branch=$(git -C "$_root" branch --show-current)    # empty when HEAD is detached, e.g. in the middle of a rebase

    if $in_place && [[ $_branch != "$default_default_branch" ]]; then
        __reason_out="on '${_branch:-a detached HEAD}': edited in place, nothing committed"
        return "$success"
    fi

    __mode_out=$mode_skip

    if [[ -n $(git -C "$_root" status --porcelain) ]]; then
        __reason_out="uncommitted changes on '${_branch:-a detached HEAD}'"
        return "$success"
    fi
    if [[ -z $_branch ]]; then
        __reason_out="HEAD is detached"
        return "$success"
    fi
    if ! git -C "$_root" remote get-url origin &> /dev/null; then
        __reason_out="no 'origin' remote to push to"
        return "$success"
    fi
    if ! git -C "$_root" fetch --quiet origin "$default_default_branch" &> /dev/null; then
        __reason_out="failed to fetch 'origin/$default_default_branch'"
        return "$success"
    fi

    # 'A...B' counts the commits that only A has and the commits that only B has
    local -i _behind=0 _ahead=0
    local _counts='0 0'
    if git -C "$_root" show-ref --verify --quiet "$git_heads_ns$default_default_branch"; then
        _counts=$(git -C "$_root" rev-list --left-right --count "origin/$default_default_branch...$default_default_branch")
    fi
    read -r _behind _ahead <<< "$_counts"
    if ((_ahead != 0)); then
        __reason_out="'$default_default_branch' has $_ahead commit(s) that are not in 'origin/$default_default_branch'"
        return "$success"
    fi

    if [[ $_root == "$vm2_repos/$vm2_devops_repo_name" || $_root == "$vm2_repos/$vm2_sot_repo_name" ]] &&
       { [[ $_branch != "$default_default_branch" ]] || ((_behind != 0)); }; then
        __reason_out="this run uses its files, so it must already be on an up-to-date '$default_default_branch'"
        return "$success"
    fi

    __mode_out=$mode_publish
    __reason_out="clean"
    [[ $_branch == "$default_default_branch" ]]                                                 || __reason_out+=", will switch from '$_branch' to '$default_default_branch'"
    ((_behind == 0))                                                                            || __reason_out+=", will pull $_behind commit(s)"
}

#-----------------------------------------------------------------------------------------------
# @description Brings a repository in '$mode_publish' mode to an up-to-date 'main', before its configuration and versions are
#   read: they may differ between the branches.
#
# @arg $1 string The root of the repository's working tree.
# @arg $2 nameref Receives the branch to return to if nothing changes; empty if the repository was already on 'main'.
#
# @exitcode success=0: the repository is ready.
# @exitcode err_logic_error: the repository has got uncommitted changes since 'plan_target' checked it.
# @exitcode err_tool_error: git failed.
#-----------------------------------------------------------------------------------------------
function prepare_target()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the root of the repository" \
                                                                                                                                "  - the branch to return to"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1, the root of the repository, to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2 to name a writable variable for the branch to return to (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local _root=$1
    local -n __start_branch_out=$2
    local -i _rc=$success
    local _branch

    __start_branch_out=''

    # the questions about the other repositories may have taken a while, so check again
    [[ -z $(git -C "$_root" status --porcelain) ]]                                              || with_error _rc "$err_logic_error" "The repository '$_root' has uncommitted changes."
    ((_rc==success))                                                                            || return "$_rc"

    _branch=$(git -C "$_root" branch --show-current)

    # a second target in the same repository: its changes go on top of the first one's
    [[ $_branch != "$sync_branch" ]]                                                            || return "$success"

    if [[ $_branch != "$default_default_branch" ]]; then
        ! is_dry_run                                                                            || warning "'$_root' is on '$_branch': this dry run compares the files there, the real run will compare the ones on '$default_default_branch'."
        execute --quiet git -C "$_root" switch "$default_default_branch"                        || with_error _rc "$err_tool_error" "Failed to switch '$_root' to '$default_default_branch'."
        ((_rc!=success)) || __start_branch_out=$_branch
    fi

    # --ff-only moves 'main' forward to 'origin/main', and never creates a merge commit
    ((_rc!=success)) || execute --quiet git -C "$_root" merge --ff-only "origin/$default_default_branch" \
                                                                                                || with_error _rc "$err_tool_error" "Failed to fast-forward '$default_default_branch' in '$_root'."
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Switches a repository in which nothing has changed back to the branch it was on.
#
# @arg $1 string The root of the repository's working tree.
# @arg $2 string The branch, as received from 'prepare_target'; empty - there is nowhere to return to.
#
# @exitcode success=0: the repository is on its branch.
# @exitcode err_tool_error: git failed.
#-----------------------------------------------------------------------------------------------
function return_to_branch()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the root of the repository" \
                                                                                                                                "  - the branch to return to"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1, the root of the repository, to be an existing directory (provided '${1-<missing>}')."
                                                                                                exit_if_has_bugs

    local -i _rc=$success

    [[ -z $2 ]] || execute --quiet git -C "$1" switch "$2"                                      || with_error _rc "$err_tool_error" "Failed to switch '$1' back to '$2'."
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Commits all changes in a repository to the new branch '$sync_branch', pushes it,
#   and opens a pull request, unless '--no-pr' is specified. The repository stays on the new
#   branch, so that the changes can be reviewed.
#
# Notes:
#   - 'git switch --create' takes the uncommitted changes along, so 'main' remains as it was.
#   - No review is requested for the pull request: the changes have been reviewed in the source of truth.
#
# @arg $1 string The root of the repository's working tree.
# @arg $2 boolean Whether to commit. 'false' - something has failed: the changes are left uncommitted on the new branch.
# @arg $3 nameref Receives what was done, for the user.
#
# @exitcode success=0: done; when the pull request could not be opened too, because the branch is already pushed.
# @exitcode err_tool_error: git failed.
#-----------------------------------------------------------------------------------------------
function publish_target()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - the root of the repository" \
                                                                                                                                "  - whether to commit the changes" \
                                                                                                                                "  - what was done"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1, the root of the repository, to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_boolean "$2"                                                             || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 2, whether to commit, to be 'true' or 'false' (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 3 to name a writable variable for what was done (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local _root=$1
    local _commit=$2
    local -n __done_out=$3
    local -i _rc=$success

    switch_or_create_branch "$_root" "$sync_branch"                                             || with_error _rc "$err_tool_error" "Failed to create the branch '$sync_branch' in '$_root'."
    ((_rc==success))                                                                            ||  {
                                                                                                        __done_out="failed to create '$sync_branch': the changes are uncommitted on '$default_default_branch'"
                                                                                                        return "$_rc"
                                                                                                    }
    if ! $_commit; then
        __done_out="there were errors: the changes are uncommitted on '$sync_branch'"
        warning "'$_root': $__done_out."
        return "$success"
    fi

    local _sot_commit
    _sot_commit=$(git -C "$vm2_repos/$vm2_sot_repo_name" rev-parse --short HEAD)

    local -i _commit_rc=$success
    commit_paths "$_root" "$sync_title"$'\n\n'"Source: $vm2_sot_repo_name@$_sot_commit" .       || _commit_rc=$?
    # in a dry run no file has changed, so there is nothing to commit
    ((_commit_rc==success)) || { is_dry_run && ((_commit_rc==negative)); }                      || with_error _rc "$err_tool_error" "Failed to commit the changes in '$_root'."
    ((_rc==success))                                                                            ||  {
                                                                                                        __done_out="failed to commit: the changes are uncommitted on '$sync_branch'"
                                                                                                        return "$_rc"
                                                                                                    }

    ! is_dry_run                                                                                || info "'$_root': the real run would commit the changes here: '$sync_title'."

    execute --quiet git -C "$_root" push --set-upstream origin "$sync_branch"                   || with_error _rc "$err_tool_error" "Failed to push '$sync_branch' in '$_root'."
    ((_rc==success))                                                                            ||  {
                                                                                                        __done_out="committed to '$sync_branch', but the push failed"
                                                                                                        return "$_rc"
                                                                                                    }

    if is_dry_run; then
        __done_out="would commit the changes to '$sync_branch' and push it"
    else
        __done_out="pushed to '$sync_branch'"
        info "'$_root' is now on the new branch '$sync_branch'. To go back: git switch '$default_default_branch'"
    fi

    $create_pr                                                                                  || return "$success"

    local _url=''
    local _body
    _body="Syncs the files shared by all vm2 repositories with \`$vm2_sot_repo_name@$_sot_commit\`. Created by \`$script_name\`."
    # shellcheck disable=SC2016 # the backticks are Markdown, not a command
    is_dry_run                                                                                  || _body+=$'\n\n'$(git -C "$_root" show --name-only --format= HEAD | sed 's/.*/- `&`/')

    if ! open_pull_request "$_root" "$sync_branch" "$sync_title" "$_body" _url; then
        warning "'$_root': the branch was pushed, but opening a pull request failed. Run 'gh pr create' there."
        __done_out+=", but the pull request was not created"
    elif is_dry_run; then
        __done_out+=", and open a pull request"
    else
        __done_out+=", pull request: $_url"
    fi
}
