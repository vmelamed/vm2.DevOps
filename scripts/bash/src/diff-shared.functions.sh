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
declare -x err_unexpected_error
declare -x err_dotnet_version
declare -x err_dotnet_version
declare -x err_invalid_path
declare -x err_invalid_file

declare -x rc_equal
declare -x rc_greater_than
declare -x rc_less_than

# vm2 core lib constants
declare -x clr_reset
declare -x clr_red

declare -x not_eq_ch
declare -x equals_ch
declare -x check_ch
declare -x cross_ch

declare -x vm2_sot_repo_name
declare -x default_sot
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
declare -x diff_only
declare -x diff_command
declare -x merge_command

declare -x sot_tfm
declare -x sot_chn_ver
declare -x sot_sdk_ver

declare -xi sot_chn_maj sot_chn_min
declare -xi sot_sdk_maj sot_sdk_min

# follow the git diff and merge commands parameters naming convention
declare LOCAL=""
declare REMOTE=""

declare -x update_lock_files=false
declare -xra require_update_lock_files=("Directory.Build.props" "Directory.Packages.props" "global.json")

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

declare -x shared_begin_marker
declare -x shared_end_marker

# Additional 'are_different()' outcomes, alongside the existing '$positive'/'$negative':
declare -xri shared_equal=2
declare -xri shared_not_equal=3

declare -x config_is_toolchain  # array of boolean flags - true if the resp. SoT and target files are toolchain files

declare -x source_files         # array of the paths of the SoT files
declare -x target_files         # array of target paths corresponding to the SoT files by index
declare -x file_actions         # array of default action strings corresponding to the SoT files by index

#---------------------------------------------------------------------------------------------------------------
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
# @exitcode err_tool_error: 'git branch --show-current' failed against the resolved target repository (it appears corrupted)
#---------------------------------------------------------------------------------------------------------------
function resolve_target()
{
    (( $# == 4 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 4 arguments (provided $#):" \
                                                                                                                                "  - the directory of the repositories" \
                                                                                                                                "  - the directory name of the target repository" \
                                                                                                                                "  - the name of the variable to store the absolute path of the root of the target repository" \
                                                                                                                                "  - the name of the variable to store the absolute path of the target repository directory"
    [[ ! -v 1 || -n $1 && -d $1 ]]                                                              || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1, the directory of the vm2 repositories, to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 || -n $2 ]]                                                                       || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 2, the directory name of the target repository, to be an existing directory (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the root of the target repository's working tree (provided '${3-<missing>}')."
    [[ ! -v 4 ]] || is_mutable "$4"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 4 to name a writable variable for the path of the target repository directory (provided '${4-<missing>}')."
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

    # if it is a git repo, get its current branch (empty when HEAD is detached):
    # shellcheck disable=SC2015 # Note that A && B || C is not if-then-else. C may run when A is true.
    ((_rc!=success)) || _branch="$(git -C "$__target_root" branch --show-current 2>"$noise_sink")" \
                                                                                                || with_error _rc "$err_tool_error" "The repository in the specified target directory '$1' appears corrupted."

    ((_rc!=success)) || trace "The Git working tree root of the target repository is '$__target_root', on a branch '$_branch'."
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description deals with the case where there is a source file but the target file is missing.
#   For most cases it copies the source file over the target file unless:
#     - the script is invoked with '--diff' option
#     - it is a toolchain file and the validation of the target repo vs the SoT suppressed
#       copying toolchain files
#     - the action is an empty string, i.e. only a subset of files is processed (determined by
#       the CLI arguments) and this file is not in the subset
#
# @arg $1 non-negative integer _files_index - index of the files, actions, and configs
# @arg $2 boolean _copy_toolchain_files - whether actions on the toolchain files are allowed
#   (the repository's .NET versions match the SoT's)
#
# @exitcode $success=0
# @exitcode the result from copy
#-----------------------------------------------------------------------------------------------
function act_on_missing_target()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the index of the files in the 'source_files'/'target_files'/'actions'/'config_is_toolchain' arrays" \
                                                                                                                                "  - a boolean flag indicating that copying toolchain files is allowed or not"
    [[ ! -v 1 ]] || is_non_negative "$1"                                                        || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 1, the index of the files, to be a non-negative integer (provided '$1')."
    [[ ! -v 1 ]] || ! is_non_negative "$1" || (( $1 < ${#source_files[@]} ))                    || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the index of the files, to be less than the number of the files (provided '$1')."
    [[ ! -v 2 ]] || is_boolean "$2"                                                             || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 2, the boolean flag indicating that copying toolchain files is allowed or not, to be 'true' or 'false' (provided '$2')."
                                                                                                exit_if_has_bugs

    local -i _files_index=$1
    local _copy_toolchain_files=$2
    local _target_file=${target_files[_files_index]}

    [[ ! -s "$_target_file" ]]                                                                  || exit_with_bug "$err_invalid_file" "${FUNCNAME[0]}() requires that the target file '$_target_file' does not exist or is empty."

    trace "$(printf "%-s does not exist\n" "${_target_file#"$vm2_repos"/}")"
    local _source_file=${source_files[_files_index]}
    local _actions=${file_actions[_files_index]}

    if [[ -z $_actions ]]; then
        #  this file was excluded by the parameterize function
        trace_files 'skipped' "$_source_file" "$_target_file"
        return "$success"
    fi

    local _is_toolchain=${config_is_toolchain[_files_index]}
    local _hold_file=false
    [[ $_actions != "$action_ignore" ]] && $_is_toolchain && ! $_copy_toolchain_files && _hold_file=true

    local _file_difference_txt=" ✗ missing"
    local _todo_or_done_txt=$_actions
    local -i _rc=$success

    if $diff_only; then
        # no action to be taken => "to do": $actions
        ! $_hold_file                                                                           || _todo_or_done_txt="hold $_actions" # if different, todo/hold the actions
    elif $_hold_file; then
        (( ++summary_held_count ))                                                              && _todo_or_done_txt="held"
    else
        # action taken => "done": ...
        # shellcheck disable=SC2015 # Info: Note that A && B || C is not if-then-else. C may run when A is true.
        case $_actions in
            "$action_ignore" )
                (( ++summary_ignore_count ))                                                    && _todo_or_done_txt="ignored"
                ;;

            # if the target file does not exist - copy it or ask the user; if they say yes, then copy it
            # do not show visual diff for the actions that are not asking the user anything

            "$action_merge_or_copy" | \
            "$action_ask_to_merge"  | \
            "$action_ask_to_copy"   | \
            "$action_ask_to_copy_shared" )
                confirm "Target file '$_target_file' does not exist. Do you want to copy it from '$_source_file'?" "y" && {
                    copy_file "$_source_file" "$_target_file"                                   && _todo_or_done_txt="copied" || { _rc=$?; _todo_or_done_txt="copy failed"; }
                } || {
                    (( ++summary_skipped_count ))                                               && _todo_or_done_txt="skipped"
                }
                ;;

            "$action_merge" | \
            "$action_copy"  | \
            "$action_copy_shared" )
                # a missing target has no shared-block markers of its own to preserve --
                # bootstrap it with the whole SoT file, same as 'merge'/'copy' already do
                copy_file "$_source_file" "$_target_file"                                       && _todo_or_done_txt="copied" || { _rc=$?; _todo_or_done_txt="copy failed"; }
                ;;

            * )                                                                                 exit_with_bug "$err_logic_error" "Unknown action '$_actions' for files '$_source_file' and '$_target_file'."
                ;;
        esac
    fi
    add_summary_line "$_source_file" "$_target_file" "$_actions" "$_file_difference_txt" "$_todo_or_done_txt"
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description deals with the case where there are a source file and target file present.
#   The function asks the user (if required by the respective actions); reduces all actions
#   to just the three essentials: '$action_copy', '$action_merge', and '$action_copy_shared'.
#
# @arg $1 non-negative integer _files_index - index of the files, actions, and configs
# @arg $2 boolean _copy_toolchain_files - whether actions on the toolchain files are allowed
#   (the repository's .NET versions match the SoT's)
#
# @exitcode $success=0
# @exitcode the result from copy or copy_shared
#-----------------------------------------------------------------------------------------------
function act_on_present_target()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the index of the files in the 'source_files'/'target_files'/'actions'/'config_is_toolchain' arrays" \
                                                                                                                                "  - a boolean flag indicating that copying toolchain files is allowed or not"
    [[ ! -v 1 ]] || is_non_negative "$1"                                                        || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 1, the index of the files, to be a non-negative integer (provided '$1')."
    [[ ! -v 1 ]] || ! is_non_negative "$1" || (( $1 < ${#source_files[@]} ))                    || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the index of the files, to be less than the number of the files (provided '$1')."
    [[ ! -v 2 ]] || is_boolean "$2"                                                             || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 2, the boolean flag indicating that copying toolchain files is allowed or not, to be 'true' or 'false' (provided '$2')."
                                                                                                exit_if_has_bugs

    local -i _files_index=$1
    local _copy_toolchain_files=$2
    local _target_file=${target_files[_files_index]}

    [[ -s "$_target_file" ]]                                                                    || exit_with_bug "$err_not_file" "${FUNCNAME[0]}() requires that the target file '$_target_file' exists and is not empty."

    local _source_file=${source_files[_files_index]}
    local _actions=${file_actions[_files_index]}
    local _reduced_actions=$_actions

    if [[ -z $_actions ]]; then
        #  this file was excluded by the parameterize function
        trace_files 'skipped' "$_source_file" "$_target_file"
        return "$success"
    fi

    local _is_toolchain=${config_is_toolchain[_files_index]}
    local _hold_file=false
    [[ $_actions != "$action_ignore" ]] && $_is_toolchain && ! $_copy_toolchain_files && _hold_file=true

    local _file_difference_txt=''
    local _todo_or_done_txt=''
    local -i _rc=$success
    local _choice=0

    # calculate the difference and if required: warn about missing markers and/or show the files in the diff tool
    local _difference=$positive
    are_different "$_source_file" "$_target_file" "$_actions" "$_hold_file" || _difference=$?
    # are_different() reports four outcomes:
    #   - for files with no usable shared-block markers:
    #       - different ($positive - are different)
    #       - identical ($negative - are not different)
    #   - when both files have well-formed markers, the report is about the marked-off portion only:
    #       - shared different ($shared_not_equal - shared are different)
    #       - shared identical  ($shared_equal - shared are not different)
    case $_difference in
        "$positive" )                                                                           _file_difference_txt=" $not_eq_ch different" ;;
        "$negative" )                                                                           _file_difference_txt=" $equals_ch identical" ;;
        "$shared_not_equal" )                                                                   _file_difference_txt=" $cross_ch shared different" ;;
        "$shared_equal" )                                                                       _file_difference_txt=" $check_ch shared identical" ;;
        * )                                                                                     exit_with_bug "$err_unexpected_error" "Unexpected return code from 'are_different()': '$_difference'." ;;
    esac

    function __hold()           { (( ++summary_held_count ));            _todo_or_done_txt="held"; }
    function __ignore()         { (( ++summary_ignore_count ));          _todo_or_done_txt="ignored"; }
    function __skip()           { (( ++summary_skipped_count ));         _todo_or_done_txt="skipped"; }
    function __skip_shared()    { (( ++summary_shared_skipped_count ));  _todo_or_done_txt="skipped shared"; }

    if is_in "$_difference" "$negative" "$shared_equal"; then
        # nothing to do here
        _todo_or_done_txt=" --"
    elif $diff_only; then
        case $_difference in
            "$positive" )         $_hold_file &&                                                _todo_or_done_txt="hold $_actions" || _todo_or_done_txt="$_actions" ;;
            "$shared_not_equal" ) $_hold_file &&                                                _todo_or_done_txt="hold $_actions" || _todo_or_done_txt="$_actions" ;;
            * )                                                                                 exit_with_bug "$err_unexpected_error" "Unexpected return code '$_difference'.";;
        esac
    elif $_hold_file; then
        __hold
    else
        # Ask the user (if in the actions) and reduce all actions to '$action_copy', '$action_merge', and '$action_copy_shared'
        # shellcheck disable=SC2015 # Info: Note that A && B || C is not if-then-else. C may run when A is true.
        case $_actions in
            "$action_ignore" ) __ignore ;;
             # we'll do it below in the second case
            "$action_merge" | "$action_copy" ) ;;

            "$action_merge_or_copy" )
                choose "What do you want to do?" \
                    _choice \
                        "Do nothing - continue" \
                        "Merge the files" \
                        "Copy '$_source_file' file to '$_target_file'"
                case $_choice in
                    2 ) _reduced_actions=$action_merge ;;
                    3 ) _reduced_actions=$action_copy ;;
                    * ) __skip ;;
                esac ;;
            "$action_ask_to_merge" )    confirm "Do you want to merge '$_source_file' to file '$_target_file'?" "n" && _reduced_actions=$action_merge || __skip ;;
            "$action_ask_to_copy" )     confirm "Do you want to copy '$_source_file' to file '$_target_file'?" "n"  && _reduced_actions=$action_copy  || __skip ;;
            "$action_copy_shared" )
                case $_difference in
                    # we'll do it below in the second case
                    "$shared_not_equal" ) ;;

                    # shared-block markers missing/malformed in one of the files -- are_different()
                    # already warned; fall back to merge rather than risk clobbering private content
                    # with a full-file copy
                    * ) _reduced_actions=$action_merge ;;
                esac ;;

            "$action_ask_to_copy_shared" )
                case $_difference in
                    "$shared_not_equal" )   confirm "Do you want to copy the shared block from '$_source_file' to '$_target_file'?" "n" && _reduced_actions=$action_copy_shared || __skip_shared ;;

                    # shared-block markers missing/malformed -- fall back to asking to merge
                    * ) confirm "Do you want to merge '$_source_file' to file '$_target_file'?" "n" && _reduced_actions=$action_merge || __skip ;;
                esac ;;

            * )                                                                                 exit_with_bug "$err_logic_error" "Unknown action '$_actions' for files '$_source_file' and '$_target_file'." ;;
        esac

        # do the actual actions
        # shellcheck disable=SC2015 # Info: Note that A && B || C is not if-then-else. C may run when A is true.
        case $_reduced_actions in
            "$action_merge" )
                merge "$_source_file" "$_target_file" || _rc=$?
                case $_rc in
                    "$success" ) _todo_or_done_txt="merged" ;;
                    "$failure" ) _todo_or_done_txt="not merged"; _rc=$success ;;    # the user's choice, not an error
                    * )          _todo_or_done_txt="merge failed" ;;
                esac
                ;;
            "$action_copy" )        copy_file "$_source_file" "$_target_file"                   && _todo_or_done_txt="copied"        || { _rc=$?; _todo_or_done_txt="copy failed"; } ;;
            "$action_copy_shared" ) copy_shared_block "$_source_file" "$_target_file"           && _todo_or_done_txt="copied shared" || { _rc=$?; _todo_or_done_txt="copy shared failed"; } ;;
            * ) ;;
        esac
    fi

    add_summary_line "$_source_file" "$_target_file" "$_actions" "$_file_difference_txt" "$_todo_or_done_txt"
    return "$_rc"
}

#---------------------------------------------------------------------------------------------------------------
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
#---------------------------------------------------------------------------------------------------------------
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

#---------------------------------------------------------------------------------------------------------------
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
#---------------------------------------------------------------------------------------------------------------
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

#---------------------------------------------------------------------------------------------------------------
# @description Compares two files with a fast whitespace/blank-line-insensitive 'diff -q -w -B'. If they are identical,
# returns immediately. If they differ, also scans both files for a single '$shared_begin_marker'/'$shared_end_marker'
# pair and, when both are found and well-formed, compares only the content between them -- letting a caller sync just
# the "shared" portion of an otherwise private/local file (see 'copy_shared_block()'). If either file's markers are
# missing or malformed, falls back to the plain whole-file result, so a broken marker never blocks the file --
# warning about it only for the 'copy shared' and 'ask to copy shared' actions: the other actions do not understand shared
# blocks, and most files have no markers, so a warning on every one of them would be noise.
# A held file is compared only as a whole, by design: its action does not apply until the .NET versions of the repository
# match the SoT's, so there is no point in looking into its shared block.
# If the files differ, also launches the configured (or default) visual diff tool via '$diff_command' against the global
# 'LOCAL'/'REMOTE' variables, which this function sets before evaluating it -- but only for the actions that ask the user
# what to do, and never for a held file or with '--diff' ('$diff_only').
#
# Notes:
#   - Will exit the script if an invalid argument(s) is/are provided with exit codes
#
# @arg $1 string SoT (source of truth) file path; assigned to the global 'LOCAL' for '$diff_command' to use
# @arg $2 string target file path; assigned to the global 'REMOTE' for '$diff_command' to use
# @arg $3 string what action is requested for the files; must be one of 'valid_actions'
# @arg $4 bool whether the action is held
#
# @exitcode negative=1: the files are identical
# @exitcode positive=0: the files differ; their shared blocks were not compared: the action is not about shared blocks, the
#   file is held, or either file lacks a well-formed marker pair
# @exitcode $shared_equal=2: the files differ, but their shared blocks (between the markers) are identical
# @exitcode $shared_not_equal=3: the files differ, and their shared blocks also differ
#
# @example
#   are_different "$source_file" "$target_file" "$action_copy_shared" false
#---------------------------------------------------------------------------------------------------------------
function are_different()
{
    (( $# == 4 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 4 arguments (provided $#):" \
                                                                                                                                "  - the SoT file" \
                                                                                                                                "  - the target file" \
                                                                                                                                "  - what actions are requested for the files" \
                                                                                                                                "  - whether the actions are held"
    [[ ! -v 1 || -s $1 ]]                                                                       || bug "$err_not_file"          "${FUNCNAME[0]}() requires argument 1, the SoT file, to be an existing, non-empty file (provided '${1-<missing>}')."
    [[ ! -v 2 || -s $2 ]]                                                                       || bug "$err_not_file"          "${FUNCNAME[0]}() requires argument 2, the target file, to be an existing, non-empty file (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_in "$3" "${valid_actions[@]}"                                            || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 3, what actions are requested for the files, to be one of $valid_actions_str (provided '${3-<missing>}')."
    [[ ! -v 4 ]] || is_boolean "$4"                                                             || bug "$err_argument_type"     "${FUNCNAME[0]}() requires argument 4, whether the actions are held for these files, to be 'true' or 'false' (provided '${4-<missing>}')."
                                                                                                exit_if_has_bugs

    # follow the git diff command parameters naming convention, so the eval command can use them correctly
    LOCAL=$1
    REMOTE=$2
    local _actions=$3
    local _hold_file=$4

    # compare fast, return fast, if no significant diffs; otherwise continue with the fancy diff tool of choice
    if diff -q -w -B "$LOCAL" "$REMOTE" > "$noise_sink"; then
        trace_files "identical" "$LOCAL" "$REMOTE"
        (( ++summary_identical_count ))
        return "$negative" # NOT different!
    fi

    trace_files "different" "$LOCAL" "$REMOTE"

    # the actions for each file determines the visual feedback from the function
    # 'are_different()' when comparing the current file with the respective one in SoT
    local _shared_section=false

    if ! $_hold_file; then
        [[ $_actions == "$action_copy_shared" || $_actions == "$action_ask_to_copy_shared" ]] &&
            _shared_section=true
        ! $diff_only && is_in "$_actions" "$action_merge_or_copy" "$action_ask_to_merge" "$action_ask_to_copy" "$action_ask_to_copy_shared" &&
            eval "$diff_command"
    fi

    local _source_shared _target_shared
    local -i _rc=$success

    if $_shared_section && get_shared_block "$LOCAL" _source_shared && get_shared_block "$REMOTE" _target_shared; then
        # create temporary files for the shared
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

    $_shared_section && warning "Failed to find a single, well-formed shared-content marker pair ('$shared_begin_marker' / '$shared_end_marker') in '$LOCAL' and/or '$REMOTE' -- falling back to the whole-file result."

    return "$positive"
}

#---------------------------------------------------------------------------------------------------------------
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
# @exitcode err_tool_error=66: the merge tool failed
#
# @example
#   merge "$source_file" "$target_file"
#---------------------------------------------------------------------------------------------------------------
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

    local -i _rc=$success

    local before after
    before=$(sha256sum "$LOCAL")
    execute eval "$merge_command"                                                               || with_error _rc "$err_tool_error" "The merge command '$merge_command' failed."
    ((_rc!=success)) || after=$(sha256sum "$MERGED")
    ((_rc==success))                                                                            || return "$_rc"

    # shellcheck disable=SC2015 # Suppress warnings about using '&&' and '||' for control flow instead of 'if' statements
    ! is_dry_run && [[ "$before" == "$after" ]] && {
        trace_files "not_changed" "$REMOTE" "$LOCAL"
        (( ++summary_not_merged_count ))
        return "$failure"
    } || {
        trace_files "merged" "$REMOTE" "$LOCAL"
        is_in "$(basename "$MERGED")" "${require_update_lock_files[@]}" && update_lock_files=true
        (( ++summary_merged_count ))
        return "$success"
    }
}

#---------------------------------------------------------------------------------------------------------------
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
#---------------------------------------------------------------------------------------------------------------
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

                             [[ -d "$_dest_dir" ]] || execute mkdir -p -- "$_dest_dir"          || with_error _rc "$err_io_failure" "Failed to create the directory '$_dest_dir'."
    ((_rc!=success))      || execute cp -- "$_src_file" "$_dest_file"                           || with_error _rc "$err_io_failure" "Failed to copy file '$_src_file' over '$_dest_file'"
    ((_rc!=success))      || trace_files "copied" "$_src_file" "$_dest_file"
    ((_rc!=success))      || {
                                is_in "$(basename "$_dest_file")" "${require_update_lock_files[@]}" &&
                                update_lock_files=true
                             }
    ((_rc!=success))      || (( ++summary_copied_count ))
    return "$_rc"
}

#---------------------------------------------------------------------------------------------------------------
# @description Splices the SoT file's shared block (the content between '$shared_begin_marker'
# and '$shared_end_marker') into the target file, replacing the target's own shared block in
# place while leaving everything before and after it untouched. Goes through 'execute', so it is
# skipped (and only printed) in dry-run mode.
#
# Notes:
#   - Callers MUST have already confirmed (e.g. via 'are_different()' returning
#     '$shared_not_equal') that both files have exactly one well-formed marker pair; at that
#     point a missing/malformed marker is a caller contract violation, not an expected runtime
#     outcome, so this function bug-exits instead of degrading.
#   - Will exit the script if an invalid argument(s) is/are provided with exit codes
#
# @arg $1 string SoT (source of truth) file path to copy the shared block from
# @arg $2 string target file path to splice the shared block into, in place
#
# @exitcode success=0: the splice (or dry-run print) succeeded
#
# @example
#   copy_shared_block "$source_file" "$target_file"
#---------------------------------------------------------------------------------------------------------------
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

    ((_rc!=success)) || execute cp -- "$_tmp_file" "$_dest_file"                                || with_error _rc "$err_io_failure" "Failed to copy the temporary file '$_tmp_file' over '$_dest_file'"
    ((_rc!=success)) || {
                            trace_files "copied" "$_src_file" "$_dest_file"
                            is_in "$(basename "$_dest_file")" "${require_update_lock_files[@]}" &&
                            update_lock_files=true
                            (( ++summary_shared_copied_count ))
                        }
    rm -f "$_tmp_file"
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Validates that the respective files in the SoT directory contain .NET versions
#   that are compatible with and are actively supported by the .NET releases
#
# @arg $1 string vm2_repos The directory - parent to all vm2 repos.
#
# @exitcode $success=0 Validation succeeded
# @exitcode $err_logic_error=68 The major and minor components of the SDK version and the channel
#   version must match
# @exitcode $err_dotnet_version=73 A .NET version is invalid, unsupported, or not installed.
# @exitcode $err_tool_error=66 Failed to run 'dotnet <option>' or failed to extract release
#   <field name> versions.
# @exitcode err_io_error=21 Failed to read from a response
#-----------------------------------------------------------------------------------------------
function validate_sot_versions()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): the parent directory of all the vm2 repos."
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory" "${FUNCNAME[0]}() requires argument 1, the parent directory of all the vm2 repos, to be an existing directory (provided '${1-<missing>}')."
                                                                                                exit_if_has_bugs

    local _vm2_repos=$1
    local -i _rc=$success

                        get_sot_sdk_version "$_vm2_repos" sot_sdk_ver                           || _rc=$?
    ((_rc!=success)) || get_sot_tfm "$_vm2_repos" sot_tfm                                       || _rc=$?
    ((_rc!=success)) || tfm_to_channel_version "$sot_tfm" sot_chn_ver                           || _rc=$?

    ((_rc!=success)) || [[ $sot_chn_ver =~ $channelVerRegex ]]
    ((_rc!=success)) || sot_chn_maj=${BASH_REMATCH[$channel_major]}
    ((_rc!=success)) || sot_chn_min=${BASH_REMATCH[$channel_minor]}

    ((_rc!=success)) || [[ $sot_sdk_ver =~ $sdkVerRegex ]]
    ((_rc!=success)) || sot_sdk_maj=${BASH_REMATCH[$sdk_ver_major]}
    ((_rc!=success)) || sot_sdk_min=${BASH_REMATCH[$sdk_ver_minor]}

    # the <major>.<minor> of the channel ver. and the SDK ver. should be the same
    ((_rc!=success)) || [[ "$sot_chn_maj" == "$sot_sdk_maj" &&
                           "$sot_chn_min" == "$sot_sdk_min" ]]                                  || with_error _rc "$err_logic_error" "The SoT channel version and the major and minor components of the SDK version must match (channel version: '$sot_chn_ver', SDK version: '$sot_sdk_ver')."

    # make sure the SoT SDK is installed
    local -a _installed_sdks=()

    ((_rc!=success)) || get_dotnet_installed 'sdk' _installed_sdks                              || _rc=$?
    ((_rc!=success)) || is_in "$sot_sdk_ver" "${_installed_sdks[@]}"                            || with_error _rc "$err_dotnet_version" "The SoT specified SDK version '$sot_sdk_ver' is not installed."
    # if we cannot read local installations, local files, the files are broken, or the versions are mixed-up, stop here - this MUST be fixed first
                                                                                                exit_if_has_errors

    # freeze these - we'll need them for comparing with each repo's
    readonly sot_tfm
    readonly sot_chn_ver
    readonly sot_sdk_ver

    readonly sot_chn_maj sot_chn_min
    readonly sot_sdk_maj sot_sdk_min
#------------------
    # Compare the SoT channel with the .NET active channels:
    local -a _channels=()
    local -i _i0=0
    local -i _iN=0

    ((_rc!=success)) || get_active_channels_field 'channel-version' _channels                   || _rc=$?
    ((_rc!=success)) || (( ${#_channels[@]} != 0 ))                                             || with_error _rc "$err_dotnet_version" "The .NET release index lists no active channels. Something is broken."
    ((_rc!=success)) || _iN=$(( ${#_channels[@]} - 1 ))

    # compare the SoT channel to the latest active .NET channel version
    local -i _cmp0=$rc_equal # SoT channel version compared to the latest channel
    local -i _cmpN=$rc_equal # SoT channel version compared to the earliest channel

    # the channels are not semver - they have only <major>.<minor>, so we append .<patch> - '.0' - to leverage compare_semver
    ((_rc!=success)) || compare_semver "${sot_chn_ver}.0" "${_channels[_i0]}.0" || _cmp0=$?    # here we expect comparison result, not error
                        # SoT channel compared to the latest active channel
    ((_rc!=success)) || case $_cmp0 in
                            "$rc_greater_than") info "The SoT channel version is ahead (prerelease?) of the latest active .NET channel version (SoT channel version: '$sot_chn_ver', latest active .NET channel version: '${_channels[_i0]}')." ;;
                            "$rc_equal")        info "The SoT channel version is the same as the latest active .NET channel version (SoT channel version: '$sot_chn_ver', latest active .NET channel version: '${_channels[_i0]}')." ;;
                            "$rc_less_than")    trace "The SoT channel version is behind the latest active .NET channel version (SoT channel version: '$sot_chn_ver', latest active .NET channel version: '${_channels[_i0]}')."
                                                # SoT channel compared to the oldest active channel
                                                compare_semver "$sot_chn_ver.0" "${_channels[_iN]}.0" || _cmpN=$?
                                                case $_cmpN in
                                                    "$rc_greater_than") warning "There is a later active .NET channel (SoT channel version: '$sot_chn_ver', latest active .NET channel version: '${_channels[_i0]}').";;
                                                    "$rc_equal")        warning "The SoT channel version is the oldest active .NET channel. There is a later active .NET channel (SoT channel version: '$sot_chn_ver', latest active .NET channel version: '${_channels[_i0]}')." ;;
                                                    "$rc_less_than")    warning "${clr_red}The SoT channel version is not on an active .NET channel (SoT channel version: '$sot_chn_ver', latest active .NET channel version: '${_channels[_i0]}').${clr_reset}";;
                                                    * )                                         bug "$err_unexpected_error" "Comparing the SoT channel version and the oldest active channel version returned unexpected result - '$_cmpN' (SoT channel version: $sot_chn_ver, oldest channel version: '${_channels[_iN]}')." ;;
                                                esac ;;
                            * )                                                                 bug "$err_unexpected_error" "Comparing the SoT channel version and the latest active channel version returned unexpected result - '$_cmp0' (SoT channel version: $sot_chn_ver, latest channel version: '${_channels[_i0]}')." ;;
                        esac
                                                                                                exit_if_has_bugs

    #------------------
    # Compare the SoT SDK version with the .NET active SDK versions from the same channel (release)

    local -a _sdks=()

    ((_rc!=success)) || get_active_channels_field 'latest-sdk' _sdks 'channel-version' "$sot_chn_ver" \
                                                                                                || _rc=$?
    ((_rc!=success)) || (( ${#_sdks[@]} != 0 ))                                                 || return "$success"     # the SoT channel is not active: already reported above

    # compare the SoT SDK to the latest active sdk
    _cmp0=$rc_equal # SoT SDK compared to the latest sdk
    ((_rc!=success)) || compare_semver "$sot_sdk_ver" "${_sdks[_i0]}" || _cmp0=$?
    ((_rc!=success)) || case $_cmp0 in
                            "$rc_greater_than") info "The SoT SDK version is ahead (prerelease?) of the latest active .NET SDK (SoT SDK version: '$sot_sdk_ver', latest active .NET SDK version: '${_sdks[_i0]}')." ;;
                            "$rc_equal")        info "The SoT SDK version is on the latest active .NET SDK (SoT SDK version: '$sot_sdk_ver', latest active .NET SDK version: '${_sdks[_i0]}')." ;;
                            "$rc_less_than")    warning "A newer .NET SDK version is available (SoT SDK version: '$sot_sdk_ver', latest active .NET SDK version: '${_sdks[_i0]}')." ;;
                            * )                                                                 bug "$err_unexpected_error" "Comparing SoT SDK version and the latest active .NET SDK version returned unexpected result - '$_cmp0' (SoT SDK version: $sot_sdk_ver, latest active .NET SDK version: ${_sdks[_i0]})." ;;
                        esac
                                                                                                exit_if_has_bugs

    ((_rc==success)) || {
                            warning "It appears that there were problems while obtaining the .NET releases index:" -ec "$_rc"
                            confirm "Would you like to proceed?" && set_errors 0
                        }
                                                                                                exit_if_has_errors

    return "$success"
}

#-----------------------------------------------------------------------------------------------
# @description Validates that the respective files in a vm2 repository directory contain .NET
#   versions that are compatible with and are actively supported by the SoT and the .NET
#   releases.
#
# @arg $1 string target_root The root of the working tree of the repository to be validated.
#   Should be resolved by 'resolve_target()' ('resolve_repo_root()')
# @arg $2 string name of a variable that receives 'true' when the SoT and the repository have
#   the same channel and SDK versions, so the shared section of the toolchain files can be
#   copied; 'false' otherwise.
#
# @exitcode $success=0 Validation succeeded
# @exitcode $err_logic_error=68 The major and minor components of the SDK version and the
#   channel version must match
# @exitcode $err_dotnet_version=73 A .NET version is invalid, unsupported, or not installed.
# @exitcode $err_tool_error=66 Failed to run 'dotnet <option>' or failed to extract release
#   <field name> versions.
# @exitcode err_io_error=21 Failed to read from a response
#-----------------------------------------------------------------------------------------------
function validate_repo_versions()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the target repository working tree root" \
                                                                                                                                "  - the name of a variable that receives 'true' when the SoT and the repository have the same channel and SDK versions; 'false' otherwise"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory"     "${FUNCNAME[0]}() requires argument 1, the root of the working tree of the repository, to be an existing directory (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the nameref to a 'true'/'false' variable, to be the name of a writable variable (provided '${2-<missing>}')."
    [[ -n $sot_chn_ver ]]                                                                       || bug "$err_logic_error"       "${FUNCNAME[0]}() requires 'validate_sot_versions()' to be called first."
                                                                                                exit_if_has_bugs

    local _repo_root=$1
    local -n __copy_toolchain_files=$2
    __copy_toolchain_files=false

    # a repository without a .NET toolchain (e.g. vm2.DevOps) has no versions to compare: only its toolchain files are held
    [[ -s $_repo_root/global.json || -s $_repo_root/Directory.Build.props ]]                    || return "$success"

    local _repo=${_repo_root##*/}
    local -i _rc=$success

    local _tfm
    local _chn_ver
    local _sdk_ver

    local -i _chn_maj _chn_min
    local -i _sdk_maj _sdk_min

    ((_rc!=success)) || get_repo_tfm "$_repo_root" _tfm                                         || _rc=$?
    ((_rc!=success)) || tfm_to_channel_version "$_tfm" _chn_ver                                 || _rc=$?
    ((_rc!=success)) || get_repo_sdk_version "$_repo_root" _sdk_ver                             || _rc=$?

    ((_rc!=success)) || [[ $_chn_ver =~ $channelVerRegex ]]
    ((_rc!=success)) || _chn_maj=${BASH_REMATCH[$channel_major]}
    ((_rc!=success)) || _chn_min=${BASH_REMATCH[$channel_minor]}

    ((_rc!=success)) || [[ $_sdk_ver =~ $sdkVerRegex ]]
    ((_rc!=success)) || _sdk_maj=${BASH_REMATCH[$sdk_ver_major]}
    ((_rc!=success)) || _sdk_min=${BASH_REMATCH[$sdk_ver_minor]}

    # the <major>.<minor> of the channel version and the SDK version should be the same
    ((_rc!=success)) || [[ "$_chn_maj" == "$_sdk_maj" &&
                           "$_chn_min" == "$_sdk_min" ]]                                        || with_error _rc "$err_logic_error" "The major and minor components of the channel version and the SDK version of the repository must match (repository SDK version: '$_sdk_ver', channel: '$_chn_ver')."

    # make sure the repo's SDK is installed
    local -a _installed_sdks=()

    ((_rc!=success)) || get_dotnet_installed 'sdk' _installed_sdks                              || _rc=$?
    ((_rc!=success)) || is_in "$_sdk_ver" "${_installed_sdks[@]}"                               || with_error _rc "$err_dotnet_version" "The .NET SDK version '$_sdk_ver' of the repository '$_repo' is not installed."
    # if we cannot read local installations, local files, the files are broken, or the versions are mixed-up, stop here - this repo MUST be fixed first
    ((_rc==success)) || return "$_rc"

    local -i _cmp

    # compare repo's channel with SoT's channel
    _cmp=$rc_equal
    compare_semver "$_chn_ver.0" "${sot_chn_ver}.0" || _cmp=$?
    case $_cmp in
        "$rc_equal")        info "The channel version of the repository '${_repo}' is the same as the SoT .NET channel version (channel: '$_chn_ver')."
                            ;;
        "$rc_greater_than") warning "The channel version of the repository '${_repo}' is ahead of the SoT .NET channel (repository channel: '$_chn_ver', SoT channel: '$sot_chn_ver')." \
                            "The SoT shared content of the toolchain files will not be copied from SoT."
                            return "$success"
                            ;;
        "$rc_less_than")    warning "The channel version of the repository '${_repo}' is behind the SoT .NET channel version (repository channel: '$_chn_ver', SoT channel: '$sot_chn_ver')." \
                            "The SoT shared content of the toolchain files will not be copied from SoT."
                            return "$success"
                            ;;
        * )                                                                                     bug "$err_unexpected_error" "Comparing the repository '${_repo}' channel version and the SoT channel version returned unexpected result - '$_cmp' (repository channel: '$_chn_ver', SoT channel: '$sot_chn_ver')." ;;
    esac
                                                                                                exit_if_has_bugs

    # compare repo's SDK version with SoT's SDK version
    _cmp=$rc_equal
    compare_semver "$_sdk_ver" "$sot_sdk_ver" || _cmp=$?

    ((_cmp==rc_equal)) ||   {
                                warning "The repository '${_repo}' .NET SDK version is not equal to the SoT .NET SDK version (repository .NET SDK: '$_sdk_ver', SoT .NET SDK: '$sot_sdk_ver')." \
                                        "The SoT shared content of the toolchain files will not be copied from SoT."
                                return "$success"
                            }

    __copy_toolchain_files=true
    info "The .NET SDK version of the repository '${_repo}' is the same as the SoT .NET SDK version (.NET SDK: '$_sdk_ver')." \
         "The SoT shared content of the toolchain files will be copied from SoT."
    return "$success"
}
