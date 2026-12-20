# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

# length-review: keep together -- Git-focussed functions

#===============================================================================================
# This script defines functions for working with Git repositories.
#===============================================================================================

# Circular include guard
(( ${__VM2_LIB_GIT_SH_LOADED:-0} == 1 )) && return 0
declare -ri __VM2_LIB_GIT_SH_LOADED=1

# vm2 core lib exit codes
declare -x success
declare -x failure
declare -x positive
declare -x negative
declare -x err_invalid_arguments
declare -x err_invalid_nameref
declare -x err_argument_type
declare -x err_argument_value
declare -x err_logic_error
declare -x err_not_directory
declare -x err_not_git_directory
declare -x err_root_not_repo_name
declare -x err_tool_error
declare -x err_invalid_branch
declare -x err_invalid_branch_name
declare -x err_invalid_tag
declare -x err_invalid_sha
declare -x err_no_stable_tag
declare -x err_behind_latest_stable_tag
declare -x err_not_after_latest_stable_tag

# vm2 core lib constants
declare -x semverTagReleaseRegex
declare -x hex_digits_set

#   Git popular namespaces
declare -xr git_tags_ns='refs/tags/'                                            # The namespace of the tag refs: 'refs/tags/v1.2.3' is the full ref of the tag 'v1.2.3'
declare -xr git_heads_ns='refs/heads/'
declare -xr git_remotes_ns='refs/remotes/'                                      # usage: "$git_remotes_ns$remote/$branch"

# vm2 core lib variables
declare -x noise_sink

#-----------------------------------------------------------------------------------------------
# @description Tests if the specified branch name is valid according to Git's rules.
#
# @arg $1 string _branch the branch name to validate.
#
# @exitcode positive=0: if the branch name is valid.
# @exitcode negative=1: if the branch name is invalid.
#
# @example
#   if is_branch_name "main"; then echo "Valid branch name"; fi
#-----------------------------------------------------------------------------------------------
function is_branch_name()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): a branch name."
                                                                                                exit_if_has_bugs

    local _branch=${1#"$git_heads_ns"}

    [[ -n $_branch ]]                                                                           || return "$negative"
    git check-ref-format --branch "$_branch" &> "$noise_sink"                                   || return "$negative"
}

#-----------------------------------------------------------------------------------------------
# @description Tests if the specified tag name is valid according to Git's rules. It also
#   rejects a leading -, because git tag refuses it even though git check-ref-format accepts it.
#
# @arg $1 string _tag the tag name to validate, may or may not be prefixed by 'refs/tags/'
#
# @exitcode positive=0: if the tag name is valid.
# @exitcode negative=1: if the tag name is invalid.
#
# @example
#   if is_tag_name "v1.2.3"; then echo "Valid tag name"; fi
#-----------------------------------------------------------------------------------------------
function is_tag_name()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): a tag name."
                                                                                                exit_if_has_bugs

    local _tag=$1

    [[ -n $_tag && $_tag != -* ]]                                                               || return "$negative"
    git check-ref-format "$git_tags_ns$_tag" &> "$noise_sink"                                   || return "$negative"
}

#-----------------------------------------------------------------------------------------------
# @description Validates a tag name according to Git's rules, like `is_tag_name`, and reports an
#   error when it is invalid. It also rejects a leading -, because git tag refuses it even though
#   git check-ref-format accepts it.
#
# @arg $1 string _tag the tag name to validate, may or may not be prefixed by 'refs/tags/'
#
# @exitcode success=0: if the tag name is valid.
# @exitcode err_invalid_tag=94: if the tag name is invalid.
#
# @example
#   is_valid_tag_name "$new_tag" || _rc=$?
#-----------------------------------------------------------------------------------------------
function is_valid_tag_name()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): a tag name."
                                                                                                exit_if_has_bugs

    local -i _rc=$success
    local _tag=${1#"$git_tags_ns"}

    is_tag_name "$_tag"                                                                         || with_error _rc "$err_invalid_tag" "Invalid Git tag '$_tag': it cannot be empty or start with a hyphen, and it must be a valid refname." "See <https://git-scm.com/docs/git-check-ref-format>."

    return "$_rc"
}

declare -r __commit_sha_regex="^[${hex_digits_set}]{4,64}$"

#-----------------------------------------------------------------------------------------------
# @description Validates that a string can be a commit SHA, or an abbreviation of one: 4 to 64
#   hexadecimal digits, and reports an error when it cannot. Checks the format only: only git can
#   tell if the commit exists and if an abbreviation is unique (e.g. `git cat-file -e
#   "$sha^{commit}"`). 4 is the shortest abbreviation git accepts; 64 is the length of a SHA-256
#   hash, in repositories that use it.
#
# @arg $1 string The string to validate.
#
# @exitcode success=0: the string has the format of a commit SHA.
# @exitcode err_invalid_sha=95: otherwise, including an empty string.
#
# @example
#   is_valid_commit_sha "$commit_sha" || _rc=$?
#-----------------------------------------------------------------------------------------------
function is_valid_commit_sha()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): a SHA string."
                                                                                                exit_if_has_bugs

    local -i _rc=$success

    [[ $1 =~ $__commit_sha_regex ]]                                                             || with_error _rc "$err_invalid_sha" "Invalid commit SHA '$1'."

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Validates that the specified repository branch name is valid according to Git
#   branch naming rules, i.e. it is a valid Git ref name.
#
# Notes:
#   - See [git-check-ref-format](https://git-scm.com/docs/git-check-ref-format) for details on
#     valid Git ref names.
#
# @arg $1 string The repository branch name to validate.
#
# @exitcode success=0: If the branch name is valid.
# @exitcode err_invalid_branch_name=93: If the branch name is not a valid Git ref name.
#
# @example
#   if is_valid_branch_name "main"; then echo "Valid branch name"; fi
# @example
#   enter_value "Default branch name" branch_name "$default_default_branch" false is_valid_branch_name)
#-----------------------------------------------------------------------------------------------
function is_valid_branch_name()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): a branch name."
                                                                                                exit_if_has_bugs

    local -i _rc="$success"

    is_branch_name "$1"                                                                         || with_error _rc "$err_invalid_branch_name" "Invalid branch name '$1': it must be a valid refname." "See <https://git-scm.com/docs/git-check-ref-format>."

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Tests if the current or the specified directory is inside a Git working tree.
#
# @arg $1 string Path to the directory to test (optional, default: `$initial_cwd`).
#
# @exitcode positive=0: If the directory is inside a Git working tree.
# @exitcode negative=1: If it is not.
#
# @example
#   if is_inside_work_tree "$PWD"; then echo "Inside Git repo"; fi
#-----------------------------------------------------------------------------------------------
function is_inside_work_tree()
{
    (( $# == 0 || $# == 1 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 0 or 1 arguments (provided $#): path to a directory."
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires optional argument 1 to be an existing directory (provided '${1-<missing>}')."
                                                                                                exit_if_has_bugs

    local _path="${1:-$initial_cwd}"

    # normalize to $positive/$negative -- `git rev-parse` exits 128 (its generic "fatal" code),
    # not 1, when the directory is not inside a work tree.
    git -C "$_path" rev-parse --is-inside-work-tree &> "$noise_sink" && return "$positive"      || return "$negative"
}

#-----------------------------------------------------------------------------------------------
# @description Retrieves the root of the Git repository working tree for the specified
#   directory, or the current directory.
#
# @arg $1 string Path to a directory inside a Git repository working tree.
# @arg $2 nameref `_repo_root` to a variable to store the absolute path of the root of
#   the Git repository containing the found directory.
#
# @exitcode success=0: The Git working tree root was resolved.
# @exitcode err_not_git_directory=80: Argument 1 (or the current directory) is not inside of a
#   Git working tree.
#
# @example
#   root_working_tree "$PWD" _root
#-----------------------------------------------------------------------------------------------
function root_working_tree()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - a directory inside a Git working tree" \
                                                                                                                                "  - the name of the variable to store the absolute path of the root of the Git working tree containing the found directory"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1 to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2 to name a writable variable for the root of the Git working tree (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs # gate here: $2 must be validated before creating a nameref from it below

    local _path=$1
    local -n __repo_root_ref=$2
    local -i _rc=$success

                        is_inside_work_tree "$_path"                                            || with_error _rc "$err_not_git_directory" "The directory '$_path' is not in a Git working tree."

    ((_rc!=success)) || __repo_root_ref=$(git -C "$_path" rev-parse --show-toplevel 2> "$noise_sink")
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether local Git metadata is stale enough to justify fetching before
#   evaluating latest-stable-tag predicates.
#
# Notes:
#   - Conservative by design: uncertain states return `$positive` (fetch recommended).
#   - Compares the local vs. remote branch tip SHA, and the latest local vs. remote stable
#     release tag name.
#
# @arg $1 string _dir Path to a Git repository (optional, if the remaining parameters are not
#   provided; default: `$initial_cwd`).
# @arg $2 string _branch The branch to compare against (optional, default: `main`).
#
# @exitcode positive=0: If a fetch is recommended.
# @exitcode negative=1: If local metadata appears fresh.
#
# @example
#   if should_fetch_for_latest_stable_tag "$repo_dir"; then git fetch ...; fi
# @example
#   should_fetch_for_latest_stable_tag "$repo_dir" && git -C "$repo_dir" fetch
#   origin --tags --quiet
#-----------------------------------------------------------------------------------------------
function should_fetch_for_latest_stable_tag()
{
    local -i _rc="$success"

    (( $# <= 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires at most 2 arguments (provided $#):" \
                                                                                                                                "  - path to an existing directory (Git repository) (optional if the remaining parameters are not provided, default: current working directory)" \
                                                                                                                                "  - the branch name to compare against (optional, default: main)"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires optional argument 1 to be an existing Git repository directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_branch_name "$2"                                                         || bug "$err_argument_value"    "${FUNCNAME[0]}() requires optional argument 2 to be a valid Git branch name (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local _dir=${1:-$initial_cwd}
    local _branch=${2:-main}

    is_inside_work_tree "$_dir"                                                                 ||  {
                                                                                                        with_error _rc "$err_not_git_directory" "Invalid directory '$_dir': it is not in a Git working tree."
                                                                                                        return "$_rc"
                                                                                                    }

    # Shallow repositories can miss history or tags needed by release predicates - yes we need a fetch
    [[ $(git -C "$_dir" rev-parse --is-shallow-repository 2>"$noise_sink") != true ]]           || return "$positive"
    local _local_sha _remote_sha

    # no locally-cached SHA - no fetch needed
    _local_sha=$(git -C "$_dir" rev-parse --verify "${git_remotes_ns}origin/$_branch" 2>"$noise_sink") \
                                                                                                || return "$negative"
    # no remote SHA for the branch - no fetch needed
    _remote_sha=$(git -C "$_dir" ls-remote --heads origin "$_branch" 2>"$noise_sink" | awk 'NR==1 {print $1}')
    [[ -n "$_remote_sha" ]]                                                                     || return "$negative"
    # SHAs are equal - no fetch needed
    [[ "$_local_sha" != "$_remote_sha" ]]                                                       || return "$negative"

    local _local_stable_tag _remote_stable_tag

    # Get latest stable tag
    _local_stable_tag=$(
        git -C "$_dir" tag |
        grep -E "$semverTagReleaseRegex" |
        sort -V |
        tail -n1
    )
    # no local stable tags - fetch needed
    [[ -n "$_local_stable_tag" ]]                                                               || return "$positive"
    # Get latest stable tag from remote
    _remote_stable_tag=$(
        git -C "$_dir" ls-remote --tags --refs origin 2>"$noise_sink" |
        awk '{print $2}' |
        sed "s#${git_tags_ns}##" |
        grep -E "$semverTagReleaseRegex" |
        sort -V |
        tail -n1
    )
    # no local stable tags - fetch needed
    [[ -n "$_remote_stable_tag" ]]                                                              || return "$positive"
    # stable tags are not the same - fetch needed
    [[ "$_local_stable_tag" == "$_remote_stable_tag" ]]                                         && return "$negative"

    # fetch needed
    return "$positive"
}

#-----------------------------------------------------------------------------------------------
# @description Ensures that the Git repository in the specified directory has fresh metadata,
#   by fetching from the remote if `should_fetch_for_latest_stable_tag` recommends it.
#
# @arg $1 string Path to a Git repository (optional, if the remaining parameters are not
#   provided; default: `$initial_cwd`).
# @arg $2 string The branch to compare against (optional, default: `main`).
#
# @exitcode success=0: If no fetch was needed, or the fetch succeeded.
# @exitcode N If `git fetch` failed (`err_logic_error`), or if
#   `should_fetch_for_latest_stable_tag` itself returned an error (e.g. invalid arguments, not
#   a Git directory).
#
# @example
#   ensure_fresh_git_state "$repo_dir"
#-----------------------------------------------------------------------------------------------
function ensure_fresh_git_state()
{
    local -i _rc=$success

    should_fetch_for_latest_stable_tag "$@" || _rc=$?

    if (( _rc == "$positive" )); then
        trace "Git metadata of repository '$1' branch '${2:-main}' appears stale or repository is shallow. Fetching from origin..."
        git -C "$1" fetch origin "${2:-main}" --quiet 2> "$noise_sink"                          || with_error _rc "$err_logic_error" "Failed to fetch from origin."
    else
        _rc=$success
        trace "Git metadata of repository '$1' branch '${2:-main}' appears fresh. No fetch needed."
    fi

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Gets the commit hash of the latest stable tag in the specified Git repository.
#
# @arg $1 string _dir path to a Git repository.
# @arg $2 bool _should_fetch flag whether to ensure fresh Git status.
# @arg $3 string the name of a variable to receive the latest stable tag hash
#
# @exitcode success=0: On success.
# @exitcode err_not_git_directory=80: Argument 1 is not inside a Git working tree.
# @exitcode err_no_stable_tag=96: If no tags marking stable releases are found.
# @exitcode err_tool_error=66: Git failure
# @exitcode N propagated from `ensure_fresh_git_state()` if `$2` is true and fetching fails.
#
# @example
#   local _latest_hash
#   get_latest_stable_tag_hash "$repo_dir" true _latest_hash
#-----------------------------------------------------------------------------------------------
function get_latest_stable_tag_hash()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - a directory" \
                                                                                                                                "  - flag whether to fetch the latest changes in main from remote" \
                                                                                                                                "  - the name of a variable to receive the hash at the tag of the latest stable release"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1 to be an existing Git repository directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_boolean "$2"                                                             || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 2, the fetch flag, to be 'true' or 'false' (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the hash of the tag of the latest stable release (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local _dir=$1
    local _should_fetch=$2
    local -n __latest_stable_hash=$3

    local -i _rc=$success

    is_inside_work_tree "$_dir"                                                                 || with_error _rc "$err_not_git_directory" "The directory '$_dir' is not in a Git working tree."
    ((_rc!=success)) || ! $_should_fetch || ensure_fresh_git_state "$_dir"                      || with_error _rc $? "Failed to ensure fresh Git state for '$_dir': $?"
    ((_rc==success)) ||                                                                         return "$_rc"

    local _latest_stable_tag

    # Get latest stable tag (excludes pre-release tags with -)
    _latest_stable_tag=$(
        git -C "$_dir" tag |
        grep -E "$semverTagReleaseRegex" |
        sort -V |
        tail -n1
    )                                                                                           ||  {
                                                                                                        error "$err_tool_error" "Failed to get tags from Git."
                                                                                                        return "$err_tool_error"
                                                                                                    }
    [[ -n $_latest_stable_tag ]]                                                                || with_error _rc "$err_no_stable_tag" "The repository in '$_dir' has no tag that marks a stable release."
    ((_rc==success)) ||                                                                         return "$_rc"

    # get the hash of the commit of the latest stable tag
    __latest_stable_hash=$(git -C "$_dir" rev-parse "$_latest_stable_tag^{commit}" 2>"$noise_sink") \
                                                                                                || with_error _rc "$err_tool_error" "Failed to get the hash of the tag of the latest stable release from Git."

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Verifies that the current commit in the specified directory is after the latest
#   stable tag. Depends on `get_latest_stable_tag_hash`.
#
# @arg $1 string _dir path to a Git repository.
# @arg $2 bool _should_fetch flag whether to ensure fresh Git status.
#
# @exitcode success=0: If the current commit is after the latest stable tag.
# @exitcode err_not_after_latest_stable_tag=97: The repository is not after the tag of the latest
#   stable release.
# @exitcode err_tool_error=66: Git failure
# @exitcode N Whatever `get_latest_stable_tag_hash` returns on error (e.g. no stable tags,
#   not a Git directory) -- its own argument-count/type bugs are also caught by this
#   function's identical, direct validation gate above.
#
# @example
#   if verify_after_latest_stable_tag "$repo_dir"; then echo "Beyond latest stable"; fi
#-----------------------------------------------------------------------------------------------
function verify_after_latest_stable_tag()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - a directory" \
                                                                                                                                "  - flag whether to fetch the latest changes in main from remote"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1 to be an existing Git repository directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_boolean "$2"                                                             || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 2, the fetch flag, to be 'true' or 'false' (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local _latest_stable_hash

    # get commit of the latest stable tag
    get_latest_stable_tag_hash "$@" _latest_stable_hash                                         || return $?

    local _commits_after_latest_stable

    # How many commits since the latest stable tag
    _commits_after_latest_stable=$(git -C "$1" rev-list "$_latest_stable_hash..HEAD" --count 2>"$noise_sink") \
                                                                                                ||  {
                                                                                                        error "$err_tool_error" "Could not get the list of commits from Git."
                                                                                                        return "$err_tool_error"
                                                                                                    }
    (( _commits_after_latest_stable > 0 ))                                                      ||  {
                                                                                                        error "$err_not_after_latest_stable_tag" "The current branch of the repository in '$1' is not after the tag of the latest stable release."
                                                                                                        return "$err_not_after_latest_stable_tag"
                                                                                                    }
}

#-----------------------------------------------------------------------------------------------
# @description Verifies that the current commit in the specified directory is on or after the
#   latest stable tag. Depends on `get_latest_stable_tag_hash`.
#
# @arg $1 string _dir path to a Git repository.
# @arg $2 bool _should_fetch flag whether to ensure fresh Git status.
#
# @exitcode success=0: If the current commit is on or after the latest stable tag.
# @exitcode err_behind_latest_stable_tag=82: The current branch of the repository is behind the
#   latest stable tag.
# @exitcode err_tool_error=66: Git failure
# @exitcode N Whatever `get_latest_stable_tag_hash` returns on error (e.g. no stable tags, not
#   a Git directory).
#
# @example
#   if verify_on_or_after_latest_stable_tag "$repo_dir"; then echo "Ready for release"; fi
#-----------------------------------------------------------------------------------------------
function verify_on_or_after_latest_stable_tag()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - a directory" \
                                                                                                                                "  - flag whether to fetch the latest changes in main from remote"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1 to be an existing Git repository directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_boolean "$2"                                                             || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 2, the fetch flag, to be 'true' or 'false' (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local -i _rc=$success
    local _latest_stable_tag_hash

    # get commit of the latest stable tag
    get_latest_stable_tag_hash "$@" _latest_stable_tag_hash                                     || return $?

    # Check if current commit is on or after the latest tag
    # Returns 0 if tag commit is an ancestor of HEAD (i.e., HEAD is at or after the tag)
    git -C "$1" merge-base --is-ancestor "$_latest_stable_tag_hash" HEAD &> "$noise_sink"       ||  {
                                                                                                        # shellcheck disable=SC2015 # Info: Note that A && B || C is not if-then-else. C may run when A is true.
                                                                                                        (( $? == negative )) &&
                                                                                                            with_error _rc "$err_behind_latest_stable_tag" "The current branch of the repository in '$1' is behind the tag of the latest stable release." ||
                                                                                                            with_error _rc "$err_tool_error" "Failed to query Git if the merge base is an ancestor."
                                                                                                    }
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Switches a repository to a branch: to the existing local one, else to the existing one on 'origin' (as a
#   tracking branch), else to a new one created from the current HEAD. Reusing an existing branch, rather than recreating
#   it, avoids a later non-fast-forward push.
#
# @arg $1 string Path to the repository's working tree.
# @arg $2 string Name of the branch.
#
# @exitcode success=0: the branch is checked out (new, or an existing local/remote one).
# @exitcode err_tool_error: git failed.
#
# @example
#   switch_or_create_branch "$repo" "deps/update-packages-$(date +%Y-%m-%d-%H-%M-%S)"
#-----------------------------------------------------------------------------------------------
function switch_or_create_branch()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the repository path" \
                                                                                                                                "  - the branch name"
    [[ ! -v 1 || -d "$1" ]]                                                                     || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1 to be a valid repository path (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_branch_name "$2"                                                         || bug "$err_invalid_branch_name" "${FUNCNAME[0]}() requires argument 2 to be a valid branch name (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    if git -C "$1" show-ref --verify --quiet "$git_heads_ns$2"; then
        execute --quiet git -C "$1" switch "$2"                                                 || return "$err_tool_error"
        trace "Switched to the existing local branch '$2' in '$1'."
        return "$success"
    fi

    if git -C "$1" show-ref --verify --quiet "${git_remotes_ns}origin/$2"; then
        execute --quiet git -C "$1" switch -c "$2" --track "origin/$2"                          || return "$err_tool_error"
        trace "Checked out the existing remote branch '$2' in '$1'."
        return "$success"
    fi

    execute --quiet git -C "$1" switch -c "$2"                                                  || return "$err_tool_error"

    trace "Created and switched to branch '$2' in '$1'."
}

#-----------------------------------------------------------------------------------------------
# @description Commits the given paths on the current branch of a repository. A path pattern is staged only when it matches
#   something that changed (modified, deleted, or new), so a pattern such as '*packages.lock.json' is harmless when no
#   lock file changed. Changes staged for any other path stay staged, and out of the commit. In a dry run nothing is
#   staged, so the result is 'nothing had changed'.
#
# @arg $1 string Path to the repository's working tree.
# @arg $2 string Commit message.
# @arg $3..$@ string Paths or patterns to commit, relative to the repository root.
#
# @exitcode success=0: a new commit was made.
# @exitcode negative=1: nothing had changed; no commit was made. The caller MUST NOT push or open a PR in this case.
# @exitcode err_tool_error: git failed.
#
# @example
#   commit_paths "$repo" 'chore: update the lock files' '*packages.lock.json'
#-----------------------------------------------------------------------------------------------
function commit_paths()
{
    (( $# >= 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires at least 3 arguments (provided $#):" \
                                                                                                                                "  - the repository path" \
                                                                                                                                "  - the commit message" \
                                                                                                                                "  - the paths or patterns to commit"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1, the repository path, to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 || -n $2 ]]                                                                       || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 2, the commit message, to be non-empty."
                                                                                                exit_if_has_bugs

    local _repo=$1
    local _message=$2
    local _pathspec
    local -a _changed=()

    shift 2
    # git refuses a pathspec that matches nothing, so keep only the ones with a change, staged or not
    for _pathspec in "$@"; do
        [[ -z $(git -C "$_repo" status --porcelain -- "$_pathspec") ]]                          || _changed+=("$_pathspec")
    done
    # without this check, the 'diff' and the 'commit' below would get no paths, and that means the entire index
    ! is_empty_array _changed                                                                   || return "$negative"

    execute git -C "$_repo" add -A -- "${_changed[@]}"                                          || return "$err_tool_error"
    ! git -C "$_repo" diff --cached --quiet -- "${_changed[@]}"                                 || return "$negative"
    execute git -C "$_repo" commit --quiet -m "$_message" -- "${_changed[@]}"                   || return "$err_tool_error"
}
