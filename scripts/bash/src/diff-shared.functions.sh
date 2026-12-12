# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

#===============================================================================================
# Functions for performing diff and merge operations, including shared blocks, in the VM2 DevOps scripts.
#===============================================================================================

declare -x script_name
declare -x script_dir
declare -x lib_dir

# vm2 core lib exit codes
declare -x success
declare -x failure
declare -x positive
declare -x negative
declare -x err_argument_value
declare -x err_invalid_nameref
declare -x err_not_directory
declare -x err_invalid_arguments
declare -x err_logic_error
declare -x err_tool_error
declare -x err_dir_with_ci
declare -x err_argument_type
declare -x err_not_file
declare -x err_io_failure
declare -x rc_equal
declare -x rc_greater_than
declare -x rc_less_than
declare -x err_unexpected_error
declare -x err_dotnet_version
declare -x err_dotnet_version

# vm2 core lib constants
declare -x clr_reset
declare -x clr_red

declare -x tfmRegex
declare -x channelVerRegex
declare -x sdkVerRegex
declare -x dotnet_releases_index_url

declare -x channel_major
declare -x channel_minor

declare -x sdk_ver_major
declare -x sdk_ver_minor

# vm2 core lib variables
declare -x noise_sink

# this script variables
declare -x diff_command
declare -x merge_command

declare -x sot_tfm
declare -x sot_chn_ver
declare -x sot_sdk_ver

declare -xi tfm_maj tfm_min
declare -xi sdk_maj sdk_min


# follow the git diff and merge commands parameters naming convention
declare LOCAL=""
declare REMOTE=""

declare -xr action_ignore="ignore"
declare -xr action_merge_or_copy="merge or copy"
declare -xr action_ask_to_merge="ask to merge"
declare -xr action_merge="merge"
declare -xr action_ask_to_copy="ask to copy"
declare -xr action_copy="copy"
declare -xr action_copy_shared="copy shared"
declare -xr action_ask_to_copy_shared="ask to copy shared"

declare -xra valid_actions=(
    "$action_ignore"
    "$action_merge_or_copy"
    "$action_ask_to_merge"
    "$action_merge"
    "$action_ask_to_copy"
    "$action_copy"
    "$action_copy_shared"
    "$action_ask_to_copy_shared"
)

declare -x valid_actions_str
valid_actions_str=$(IFS=,; echo "${valid_actions[*]}")
readonly valid_actions_str

declare -x valid_actions_rex
valid_actions_rex=$(IFS='|'; echo "${valid_actions[*]}")
readonly valid_actions_rex

declare -x shared_begin_marker
declare -x shared_end_marker

# Additional 'are_different()' outcomes, alongside the existing '$positive'/'$negative':
declare -xri shared_equal=2
declare -xri shared_not_equal=3

#-----------------------------------------------------------------------------------------------
# @description Resolves the target repository directory and ensures it is in a valid state.
#
# Notes:
#   - Will exit the script if an invalid argument(s) is/are provided with exit codes
#
# @arg $1 string the directory of the vm2 repositories (must be an existing directory)
# @arg $2 string the directory name of the target repository
# @arg $3 string nameref to the variable to store the absolute path of the root of the target repository
# @arg $4 string nameref to the variable to store the absolute path of the target repository directory
#
# @exitcode success=0: the target repository directory is resolved and in a valid state
# @exitcode err_not_directory=17: the target repository directory does not exist or is not a valid git repository with CI configured
# @exitcode err_logic_error: the target repository is a git repository but is not in a clean working-tree state
# @exitcode err_tool_error: 'git branch --show-current' failed against the resolved target repository (it appears corrupted)
#-----------------------------------------------------------------------------------------------
function resolve_target()
{
    (( $# == 4 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 4 arguments (provided $#):" \
                                                                                                                                "  - the directory of the repositories" \
                                                                                                                                "  - the directory name of the target repository" \
                                                                                                                                "  - the name of the variable to store the absolute path of the root of the target repository" \
                                                                                                                                "  - the name of the variable to store the absolute path of the target repository directory"
    [[ ! -v 1 || -n $1 && -d $1 ]]                                                              || bug "$err_not_directory" "${FUNCNAME[0]}() requires argument 1, the directory of the vm2 repositories, to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 || -n $2 ]]                                                                       || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 2, the directory name of the target repository, to be an existing directory (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the root of the target repository's working tree (provided '${3-<missing>}')."
    [[ ! -v 4 ]] || is_mutable "$4"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 4 to name a writable variable for the path of the target repository directory (provided '${4-<missing>}')."
                                                                                                exit_if_has_bugs

    local _repos="$1"
    local _r="$2"
    local -n __target_root="$3"
    local -n __target_path="$4"
    local _branch="<not a git repository>"
    local -i _rc="$success"

    resolve_repo_root "$_repos" "$_r" "${!__target_root}" "${!__target_path}"                   || _rc=$?

    ((_rc==err_dir_with_ci)) && {
                                    warning "The root directory of the target project is '$__target_root'. It is not a git repository yet."
                                    return "$success"
                                }

    # We can only work with git repos or directories that have CI configured:
    ((_rc==success))                                                                            || with_error _rc "$_rc" "The specified target directory '${_repos%/}/${_r#/}' is invalid. It should have CI configured in '.github/workflows'."

    # if it is a git repo then make sure it is in a clean state:
    # shellcheck disable=SC2015 # Note that A && B || C is not if-then-else. C may run when A is true.
    ((_rc!=success)) || _branch="$(git -C "$__target_root" branch --show-current 2>"$noise_sink")" \
                                                                                                || with_error _rc "$err_tool_error" "The repository in the specified target directory '$1' appears corrupted."
    ((_rc!=success)) || ensure_fresh_git_state "$__target_root" "$_branch"                      || with_error _rc "$err_logic_error" "The specified target repository at '$__target_root' on branch '$_branch' is not in a clean state." \
                                                                                                                                     "Commit or stash your changes."

    ((_rc!=success)) || trace "The Git working tree root of the target repository is '$__target_root', on a branch '$_branch'."
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Locates a single well-formed '$shared_begin_marker'/'$shared_end_marker' pair in the given file
# and reports their 1-based line numbers via the two nameref output variables.
#
# Notes:
#   - Fails (without a bug-exit -- this is an expected runtime outcome, not a caller contract violation) if the
#     file has zero or more than one begin marker, zero or more than one end marker, or the begin marker is not
#     strictly before the end marker. Only a single shared block per file is supported.
#
# @arg $1 string path to the file to scan
# @arg $2 string name of the variable to receive the begin marker's line number
# @arg $3 string name of the variable to receive the end marker's line number
#
# @exitcode positive=0: exactly one well-formed marker pair was found; the two nameref outputs were set.
# @exitcode negative=1: no well-formed, single marker pair could be found; the nameref outputs were not set.
#-----------------------------------------------------------------------------------------------
function __find_shared_markers()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - the file to scan for a shared-content marker pair" \
                                                                                                                                "  - the name of the variable to receive the begin marker's line number" \
                                                                                                                                "  - the name of the variable to receive the end marker's line number"
    [[ ! -v 1 || -f $1 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 1, the file to scan, to be an existing file (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 2 to name a writable variable for the line number of the begin marker (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the line number of the end marker (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local -n __begin_line_out="$2"
    local -n __end_line_out="$3"

    local -i _begin_count _end_count

    _begin_count=$(grep -Fc -- "$shared_begin_marker" "$1")                                     || true
    _end_count=$(grep -Fc -- "$shared_end_marker" "$1")                                         || true

    (( _begin_count == 1 && _end_count == 1 ))                                                  || return "$negative"

    __begin_line_out=$(grep -Fn -- "$shared_begin_marker" "$1" | cut -d: -f1)
    __end_line_out=$(grep -Fn -- "$shared_end_marker" "$1" | cut -d: -f1)

    (( __begin_line_out < __end_line_out ))                                                     || return "$negative"
    return "$positive"
}

#-----------------------------------------------------------------------------------------------
# @description Extracts the content strictly between a single '$shared_begin_marker'/'$shared_end_marker' pair
# in the given file, via the nameref output variable. The two marker lines themselves are excluded.
#
# Notes:
#   - Fails (without a bug-exit -- see '__find_shared_markers()') if no well-formed, single marker pair exists.
#
# @arg $1 string path to the file to scan
# @arg $2 string name of the variable to receive the extracted shared block content
#
# @exitcode positive=0: exactly one well-formed marker pair was found; the shared block content
#   (possibly empty) was stored in the output variable
# @exitcode negative=1: no well-formed, single marker pair could be found
#
# @example
#   get_shared_block "$source_file" _shared_content || warning "..."
#-----------------------------------------------------------------------------------------------
function get_shared_block()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the file to scan for a shared-content marker pair" \
                                                                                                                                "  - the name of the variable to receive the extracted shared content"
    [[ ! -v 1 || -f $1 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 1, the file to scan, to be an existing file (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 2 to name a writable variable for the shared content (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local -n __shared_content_out="$2"
    local -i _begin_line
    local -i _end_line

    __find_shared_markers "$1" _begin_line _end_line                                            || return "$negative"
    __shared_content_out=$(sed -n "$((_begin_line + 1)),$((_end_line - 1))p" "$1")

    return "$success"
}

#-----------------------------------------------------------------------------------------------
# @description Compares two files with a fast whitespace/blank-line-insensitive 'diff -q -w -B'. If they are identical,
# returns immediately. If they differ, also scans both files for a single '$shared_begin_marker'/'$shared_end_marker'
# pair and, when both are found and well-formed, compares only the content between them -- letting a caller sync just
# the "shared" portion of an otherwise private/local file (see 'copy_shared_block()'). If either file's markers are
# missing or malformed, falls back to the plain whole-file result, so a broken marker never blocks the file --
# warning about it only when 'warn_no_markers' is true (callers whose action doesn't understand shared blocks at
# all, e.g. plain 'copy'/'merge'/'ignore', pass false, since most files have no markers and a warning on every one
# of them would be noise; it still traces at the lower verbosity level either way).
# If 'show_diff' is true and the whole files differ, also launches the configured (or default) visual diff tool via
# '$diff_command' against the global 'LOCAL'/'REMOTE' variables, which this function sets before evaluating it.
#
# Notes:
#   - Will exit the script if an invalid argument(s) is/are provided with exit codes
#
# @arg $1 string SoT (source of truth) file path; assigned to the global 'LOCAL' for '$diff_command' to use
# @arg $2 string target file path; assigned to the global 'REMOTE' for '$diff_command' to use
# @arg $3 bool _show_in_diff_tool whether to also display the visual diff when the files differ
# @arg $4 bool _has_shared whether the files contain well-formed shared-block markers
#
# @exitcode negative=1: the files are identical
# @exitcode positive=0: the files differ, and either file lacks a well-formed shared-block marker pair
# @exitcode $shared_equal=2: the files differ, but their shared blocks (between the markers) are identical
# @exitcode $shared_not_equal=3: the files differ, and their shared blocks also differ
#
# @example
#   are_different "$source_file" "$target_file" false true
#-----------------------------------------------------------------------------------------------
function are_different()
{
    (( $# == 4 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 4 arguments (provided $#):" \
                                                                                                                                "  - the SoT file" \
                                                                                                                                "  - the target file" \
                                                                                                                                "  - the display-diff flag." \
                                                                                                                                "  - the warning if no shared-block markers flag."
    [[ ! -v 1 || -s $1 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 1, the SoT file, to be an existing, non-empty file (provided '${1-<missing>}')."
    [[ ! -v 2 || -s $2 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 2, the target file, to be an existing, non-empty file (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_boolean "$3"                                                             || bug "$err_argument_type" "${FUNCNAME[0]}() requires argument 3, the display-diff flag, to be 'true' or 'false' (provided '${4-<missing>}')."
    [[ ! -v 4 ]] || is_boolean "$4"                                                             || bug "$err_argument_type" "${FUNCNAME[0]}() requires argument 4, the warn if shared-block markers are missing or malformed flag, to be 'true' or 'false' (provided '${4-<missing>}')."
                                                                                                exit_if_has_bugs

    # follow the git diff command parameters naming convention, so the eval command can use them correctly
    LOCAL=$1
    REMOTE=$2

    local _show_in_diff_tool=$3
    local _has_shared=$4

    # compare fast, return fast, if no significant diffs; otherwise continue with the fancy diff tool of choice
    if diff -q -w -B "$LOCAL" "$REMOTE" > "$noise_sink"; then
        trace_files "identical" "$LOCAL" "$REMOTE"
        (( ++summary_identical_count ))
        return "$negative" # NOT different!
    fi

    trace_files "different" "$LOCAL" "$REMOTE"
    $_show_in_diff_tool && eval "$diff_command"

    local _source_shared _target_shared
    local -i _rc=$success

    if $_has_shared && get_shared_block "$LOCAL" _source_shared && get_shared_block "$REMOTE" _target_shared; then
        local _source_shared_file=''
        local _target_shared_file=''
        _source_shared_file=$(mktemp)                                                           || with_error _rc "$err_io_failure" "Failed to create a temporary file."
        ((_rc!=success)) || _target_shared_file=$(mktemp)                                       || with_error _rc "$err_io_failure" "Failed to create a temporary file."
        ((_rc==success))                                                                        ||  {
                                                                                                        rm -f "$_source_shared_file" "$_target_shared_file"
                                                                                                        return "$_rc"
                                                                                                    }

        printf '%s\n' "$_source_shared" > "$_source_shared_file"
        printf '%s\n' "$_target_shared" > "$_target_shared_file"

        local -i _shared_rc
        if diff -q -w -B "$_source_shared_file" "$_target_shared_file" > "$noise_sink"; then
            _shared_rc=$shared_equal
            (( ++summary_shared_identical_count ))
        else
            _shared_rc=$shared_not_equal
            (( ++summary_shared_diff_count ))
        fi

        rm -f "$_source_shared_file" "$_target_shared_file"
        return "$_shared_rc"
    else
        (( ++summary_diff_count ))
    fi

    $_has_shared && warning "Failed to find a single, well-formed shared-content marker pair ('$shared_begin_marker' / '$shared_end_marker') in '$LOCAL' and/or '$REMOTE' -- falling back to the whole-file result."

    return "$positive"
}

#-----------------------------------------------------------------------------------------------
# @description Runs the configured (or default) merge tool via '$merge_command' to merge the SoT file into the target
# file in place. Follows the Git merge parameter naming convention ('LOCAL', 'REMOTE', 'MERGED', 'BASE') so that
# '$merge_command' can reference these globals. Detects whether the merge actually changed the target file by comparing
# a SHA-256 hash of the target file before and after running the tool.
#
# Notes:
#   - Will exit the script if an invalid argument(s) is/are provided with exit codes
#
# @arg $1 string SoT (source of truth) file path; assigned to the globals 'REMOTE' and 'BASE'
# @arg $2 string target file path; assigned to the globals 'LOCAL' and 'MERGED' (the file the merge tool is expected to
#   modify in place)
#
# @exitcode success=0: the target file's content changed as a result of the merge
# @exitcode failure=1: the target file's content is unchanged after the merge tool ran
#
# @example
#   merge "$source_file" "$target_file"
#-----------------------------------------------------------------------------------------------
function merge()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the SoT file" \
                                                                                                                                "  - the target file"
    [[ ! -v 1 || -f $1 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 1, the SoT file, to be an existing file (provided '${1-<missing>}')."
    [[ ! -v 2 || -f $2 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 2, the target file, to be an existing file (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    # follow the git merge command parameters naming convention, so the eval command can use them correctly
    LOCAL=$2
    REMOTE=$1
    MERGED=$2
    # BASE=$1 not used for now...

    before=$(sha256sum "$LOCAL")
    execute eval "$merge_command"
    after=$(sha256sum "$MERGED")

    # shellcheck disable=SC2015 # Suppress warnings about using '&&' and '||' for control flow instead of 'if' statements
    [[ "$before" == "$after" ]] && {
        trace_files "not_changed" "$REMOTE" "$LOCAL"
        (( ++summary_not_merged_count ))
        return "$failure"
    } || {
        trace_files "merged" "$REMOTE" "$LOCAL"
        (( ++summary_merged_count ))
        return "$success"
    }
}

#-----------------------------------------------------------------------------------------------
# @description Copies the source file over the destination file, creating the destination directory first if it does
# not already exist. Both the directory creation and the copy go through 'execute', so they are skipped (and only
# printed) in dry-run mode.
#
# Notes:
#   - Will exit the script if an invalid argument(s) is/are provided with exit codes
#
# @arg $1 string source file path to copy from
# @arg $2 string destination file path to copy to
#
# @exitcode success=0: the copy (or dry-run print) succeeded
#
# @example
#   copy_file "$source_file" "$target_file"
#-----------------------------------------------------------------------------------------------
function copy_file()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the source file path" \
                                                                                                                                "  - destination file path."
    [[ ! -v 1 || -f $1 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 1, the source file, to be an existing file (provided '${1-<missing>}')."
    [[ ! -v 2 || -n $2 ]]                                                                       || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 2, the destination file path, to be non-empty (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local -i _rc=$success
    local _src_file="$1"
    local _dest_file="$2"
    local _dest_dir

    _dest_dir=$(dirname "$_dest_file")

                             [[ -d "$_dest_dir" ]] || execute mkdir -p "$_dest_dir"             || with_error _rc "$err_io_failure" "Failed to create the directory '$_dest_dir'."
    ((_rc!=success))      || execute cp "$_src_file" "$_dest_file"                              || with_error _rc "$err_io_failure" "Failed to copy file '$_src_file' over '$_dest_file'"
    ((_rc!=success))      || trace_files "copied" "$_src_file" "$_dest_file"
    (( ++summary_copied_count ))
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Splices the SoT file's shared block (the content between '$shared_begin_marker' and
# '$shared_end_marker') into the target file, replacing the target's own shared block in place while leaving
# everything before and after it untouched. Goes through 'execute', so it is skipped (and only printed) in
# dry-run mode.
#
# Notes:
#   - Callers MUST have already confirmed (e.g. via 'are_different()' returning '$shared_not_equal') that both
#     files have exactly one well-formed marker pair; at that point a missing/malformed marker is a caller
#     contract violation, not an expected runtime outcome, so this function bug-exits instead of degrading.
#   - Will exit the script if an invalid argument(s) is/are provided with exit codes
#
# @arg $1 string SoT (source of truth) file path to copy the shared block from
# @arg $2 string target file path to splice the shared block into, in place
#
# @exitcode success=0: the splice (or dry-run print) succeeded
#
# @example
#   copy_shared_block "$source_file" "$target_file"
#-----------------------------------------------------------------------------------------------
function copy_shared_block()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the SoT file to copy the shared block from" \
                                                                                                                                "  - the target file to splice the shared block into"
    [[ ! -v 1 || -f $1 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 1, the SoT file, to be an existing file (provided '${1-<missing>}')."
    [[ ! -v 2 || -f $2 ]]                                                                       || bug "$err_not_file" "${FUNCNAME[0]}() requires argument 2, the target file, to be an existing file (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local _src_file="$1"
    local _dest_file="$2"
    local -i _rc=$success
    local _shared_content
    local -i _dest_begin_line _dest_end_line

    get_shared_block "$_src_file" _shared_content                                               || bug "$err_logic_error" "${FUNCNAME[0]}() requires the SoT file '$_src_file' to already have a single, well-formed shared-content marker pair (the caller is expected to have checked this via are_different())."
    __find_shared_markers "$_dest_file" _dest_begin_line _dest_end_line                         || bug "$err_logic_error" "${FUNCNAME[0]}() requires the target file '$_dest_file' to already have a single, well-formed shared-content marker pair (the caller is expected to have checked this via are_different())."
                                                                                                exit_if_has_bugs

    local _tmp_file=''
    _tmp_file=$(mktemp)                                                                         || with_error _rc "$err_io_failure" "Failed to create a temporary file."

    ((_rc!=success)) || {
                            sed -n "1,${_dest_begin_line}p" "$_dest_file"
                            printf '%s\n' "$_shared_content"
                            sed -n "${_dest_end_line},\$p" "$_dest_file"
                        } > "$_tmp_file"

    ((_rc!=success)) || execute cp "$_tmp_file" "$_dest_file"                                   || with_error _rc "$err_io_failure" "Failed to copy the temporary file '$_tmp_file' over '$_dest_file'"
    ((_rc!=success)) || {
                            trace_files "copied" "$_src_file" "$_dest_file"
                            (( ++summary_shared_copied_count ))
                        }
    rm -f "$_tmp_file"
    return "$_rc"
}

#-------------------------------------------------------------------------------
# @description Validates the respective files in the SoT directory contain .NET
#   versions that are compatible and are actively supported
#
# @arg $1 string vm2_repos The directory - parent to all vm2 repos.
#
# @exitcode $success=0 Validation succeeded
# @exitcode $err_logic_error=68 The major and minor components of the SDK
#   version and the TFM must match
# @exitcode $err_dotnet_version=73 A .NET version is invalid, unsupported, or not
#   installed.
# @exitcode $err_tool_error=66 Failed to run 'dotnet <option>' or failed to extract
#   release <field name> versions.
# @exitcode err_io_error=21 Failed to read from a response
#-------------------------------------------------------------------------------
function validate_sot_versions()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#) - the parent directory of all the vm2 repos."
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory" "${FUNCNAME[0]}() the argument 1 must be the parent directory of all the vm2 repos (provided '${1-<missing>}')."
                                                                                                exit_if_has_bugs

    local _vm2_repos=$1
    local -i _rc=$success

    ((_rc!=success)) || get_sot_sdk_version "$_vm2_repos" sot_sdk_ver                           || _rc=$?
    ((_rc!=success)) || get_sot_tfm "$_vm2_repos" sot_tfm                                       || _rc=$?
    ((_rc!=success)) || tfm_to_channel_version "$sot_tfm" sot_chn_ver                           || _rc=$?

    ((_rc!=success)) || [[ $sot_chn_ver =~ $channelVerRegex ]]                                  || bug "$err_unexpected_error" "tfm_to_channel_version() did not convert '$sot_tfm' to a proper channel version '$sot_chn_ver'"
    ((_rc!=success)) || tfm_maj=${BASH_REMATCH[$channel_major]}
    ((_rc!=success)) || tfm_min=${BASH_REMATCH[$channel_minor]}

    ((_rc!=success)) || [[ $sot_sdk_ver =~ $sdkVerRegex ]]                                      || bug "$err_unexpected_error" "get_sot_sdk_version() did not get a proper SDK version '$sot_sdk_ver'"
    ((_rc!=success)) || sdk_maj=${BASH_REMATCH[$sdk_ver_major]}
    ((_rc!=success)) || sdk_min=${BASH_REMATCH[$sdk_ver_minor]}

    # the <major>.<minor> of the TFM and the SDK ver. should be the same
    ((_rc!=success)) || [[ $sdk_maj == "$tfm_maj" &&
                           $sdk_min == "$tfm_min" ]]                                            || with_error _rc "$err_logic_error" "The major and minor components of the SDK version and the TFM must match (SDK ver: $sot_sdk_ver, TFM: $sot_tfm)."

    # make sure the SoT SDK is installed
    local -a _installed_sdks=()

    ((_rc!=success)) || get_dotnet_installed 'sdk' _installed_sdks                              || _rc=$?
    ((_rc!=success)) || is_in "$sot_sdk_ver" "${_installed_sdks[@]}"                            || with_error _rc "$err_dotnet_version" "The SoT specified SDK version '$sot_sdk_ver' is not installed."
                                                                                                exit_if_has_errors # if we cannot read local installations, local files, the files are broken, or the versions are mixed, stop here - this MUST be fixed

    # freeze these - we'll need them for comparing with each repo's
    readonly sot_tfm
    readonly sot_chn_ver
    readonly sot_sdk_ver

    readonly tfm_maj tfm_min
    readonly sdk_maj sdk_min
#------------------
    # Compare the SoT TFM with the .NET active channels:
    local -a _channels=()
    local _msg_sot_tfm_channel=''
    local -i _i0=0
    local -i _iN=0

    ((_rc!=success)) || get_active_channels_field 'channel-version' _channels                   || _rc=$?
    ((_rc!=success)) || (( ${#_channels[@]} != 0 ))                                             || with_error _rc "$err_dotnet_version" "The .NET release index lists no active channels. Something is broken."
    ((_rc!=success)) || _iN=$(( ${#_channels[@]} - 1 ))
    ((_rc!=success)) || _msg_sot_tfm_channel="SoT TFM: $sot_tfm, latest active .NET channel: ${_channels[_i0]}"

    # compare the SoT TFM to the latest active channel
    local -i _tfm_cmp0=$rc_equal # SoT TFM compared to the latest channel

    # the channels are not semver - they have only <major>.<minor>, so we append .<patch> - '.0' - to leverage compare_semver
    ((_rc!=success)) || compare_semver "${sot_chn_ver}.0" "${_channels[_i0]}.0" || _tfm_cmp0=$?    # here we expect comparison result, not error
    ((_rc!=success)) || case $_tfm_cmp0 in
                    "$rc_greater_than" )
                        info "SoT TFM is ahead (prerelease?) of the latest active .NET channel ($_msg_sot_tfm_channel)."
                        ;;

                    "$rc_equal" )
                        info "SoT TFM is on the latest active .NET channel ($_msg_sot_tfm_channel)."
                        ;;

                    "$rc_less_than" )
                        trace "SoT TFM is behind the latest active .NET channel ($_msg_sot_tfm_channel)."

                        # compare the SoT TFM to the earliest active channel
                        local -i _tfm_cmpN=$rc_equal  # SoT TFM compared to the oldest active active channel

                        compare_semver "$sot_chn_ver.0" "${_channels[_iN]}.0" ||
                        _tfm_cmpN=$?
                        case $_tfm_cmpN in
                            "$rc_equal" )
                                warning "SoT TFM is the oldest active .NET channel. There is a higher active .NET channel ($_msg_sot_tfm_channel)."
                                ;;

                            "$rc_greater_than" )
                                warning "There is a later active .NET channel ($_msg_sot_tfm_channel)."
                                ;;

                            "$rc_less_than" )
                                warning "${clr_red}SoT TFM is too old - it is not on an active .NET channel ($_msg_sot_tfm_channel).${clr_reset}"
                                ;;

                            * )                                                                 bug "$err_unexpected_error" "Comparing SoT TFM and the oldest active channel returned unexpected result - '$_tfm_cmpN' (SoT TFM: '$sot_tfm', oldest channel: '${_channels[_iN]}')."
                                                                                                ;;
                        esac
                        ;;
                    * )                                                                         bug "$err_unexpected_error" "Comparing SoT TFM and the latest active channel returned unexpected result - '$_tfm_cmp0' ($_msg_sot_tfm_channel)."
                                                                                                ;;
                esac
                                                                                                exit_if_has_bugs

    #------------------
    # Compare the SoT SDK version with the .NET active SDK versions from the same channel (release)

    local -a _sdks=()
    local _msg_sot_sdk_sdk=''
    ((_rc!=success)) || get_active_channels_field 'latest-sdk' _sdks 'channel-version' "$sot_chn_ver" \
                                                                                                || _rc=$?
    ((_rc!=success)) || (( ${#_sdks[@]} != 0 ))                                                 || return "$success"     # the SoT channel is not active: already reported above
    ((_rc!=success)) || _msg_sot_sdk_sdk="SoT SDK: $sot_sdk_ver, latest active .NET SDK: ${_sdks[_i0]}"

    # compare the SoT SDK to the latest active sdk
    local -i _sdk_cmp0=$rc_equal # SoT SDK compared to the latest sdk
    ((_rc!=success)) || compare_semver "$sot_sdk_ver" "${_sdks[_i0]}" || _sdk_cmp0=$?
    ((_rc!=success)) || case $_sdk_cmp0 in
                        "$rc_greater_than" )
                            info "SoT SDK is ahead (prerelease?) of the latest active .NET SDK ($_msg_sot_sdk_sdk)."
                            ;;

                        "$rc_equal" )
                            info "SoT SDK is on the latest active .NET SDK ($_msg_sot_sdk_sdk)."
                            ;;

                        "$rc_less_than" )
                            warning "A newer .NET SDK '${_sdks[_i0]}' is available ($_msg_sot_sdk_sdk)."
                            ;;

                        * )
                                                                                                bug "$err_unexpected_error" "Comparing SoT SDK and the latest active sdk returned unexpected result - '$_sdk_cmp0' ($_msg_sot_sdk_sdk)."
                                                                                                ;;
                    esac
                                                                                                exit_if_has_bugs

    ((_rc==success)) || {
                            warning "It appears that there were problems while obtaining the .NET releases index:" -ec "$_rc"
                            confirm "Would you like to proceed?" &&
                            set_errors 0
                        }
                                                                                                exit_if_has_errors

    return "$success"
}
