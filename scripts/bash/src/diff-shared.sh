#!/usr/bin/env bash

# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

set -euo pipefail

script_name=$(basename "${BASH_SOURCE[0]}")
script_dir=$(dirname "$(realpath -e "${BASH_SOURCE[0]}")")
lib_dir=$(realpath -e "$script_dir/../lib")

declare -x script_name
declare -x script_dir
declare -x lib_dir

source "$lib_dir/core.sh"

# vm2 core lib exit codes
declare -x success
declare -x failure
declare -x positive
declare -x negative
declare -x err_logic_error
declare -x err_unexpected_error

# vm2 core lib constants
declare -x cross_ch
declare -x check_ch
declare -x equals_ch
declare -x not_eq_ch

declare -x vm2_sot_repo_name
declare -x vm2_repositories

# vm2 core lib variables
declare -x noise_sink

# this script's components
source "$script_dir/diff-shared.configuration.sh"
source "$script_dir/diff-shared.functions.sh"
source "$script_dir/diff-shared.args.sh"
source "$script_dir/diff-shared.usage.sh"
source "$script_dir/diff-shared.summary.sh"

# this script arguments:
get_arguments "$@"
declare -x vm2_repos
declare -x sot
declare -x target_repos
declare -x selectors_actions
declare -x diff_only
declare -x summary_file
declare -x sot_path

# this script variables
declare -x action_ignore
declare -x action_merge_or_copy
declare -x action_ask_to_merge
declare -x action_ask_to_copy
declare -x action_merge
declare -x action_copy
declare -x action_copy_shared
declare -x action_ask_to_copy_shared

declare -x shared_equal
declare -x shared_not_equal

# Summary variables:
declare -x summary_ignore_count
declare -x summary_shared_ignore_count
declare -x summary_skipped_count
declare -x summary_shared_skipped_count

declare -x target_roots
declare -x target_paths

# this is the data model of the script. Bash does not have complex data structures, so we use parallel arrays to store the
# source files, target files and actions. The index of the arrays corresponds to the same file pair and action. For example,
# source_files[0], target_files[0] and file_actions[0] correspond to the same file pair and action:
declare -xa source_files=()     # array of the paths of the SoT files
declare -xa target_files=()     # array of target paths corresponding to the SoT files by index
declare -xa file_actions=()     # array of default action strings corresponding to the SoT files by index

declare -x config_diff_tool
declare -x config_diff_command
declare -x config_merge_tool
declare -x config_merge_command

declare -xa config_source_files    # array of the paths of the SoT files
declare -xa config_file_actions    # array of default action strings corresponding to the SoT files by index
declare -xa config_is_toolchain

declare -x diff_tool
declare -x diff_command
declare -x merge_tool
declare -x merge_command

declare source_file
declare target_file
declare actions
declare -i difference
declare file_difference_txt todo_or_done_txt

declare -A repo_state=()
declare -x key_name
declare repo_name

declare -i targets_index
declare -i files_index
declare target_root
declare target_path

info "The Source of Truth '$sot' folder is in '$sot_path'"

{
    echo -e "# Summary\n"
    echo -e "## Source of truth: **$sot** (\`$sot_path\`)\n"
} >> "$summary_file"

validate_sot_versions "$vm2_repos"
configure "$sot_path"                                                                           || error "$err_logic_error" "Failed to load configuration from the SoT directory '$sot_path'."
                                                                                                exit_if_has_errors
trace "Configured from SoT '$sot_path'."

declare copy_toolchain_files
declare hold_file
declare -i rc=$success
declare -i repo_errors=0
declare -i file_errors=0
declare choice

# iterate through the target repositories
for (( targets_index=0; targets_index < ${#target_roots[@]}; targets_index++ )); do
    ! has_errors || ((++repo_errors))
    reset_errors
    rc=$success
    target_root="${target_roots[targets_index]}"
    target_path="${target_paths[targets_index]}"

    validate_repo_versions "$target_root" copy_toolchain_files                                  ||  rc=$?

    # Re/load tools and model from the global configuration
                        diff_tool=$config_diff_tool
                        diff_command=$config_diff_command
                        merge_tool=$config_merge_tool
                        merge_command=$config_merge_command

    ((rc!=success)) ||  configure_target_files "$target_root" target_files                      || rc=$?
                        source_files=("${config_source_files[@]}")
                        file_actions=("${config_file_actions[@]}")

    ((rc!=success)) || customize "$sot_path" "$target_root"                                     || rc=$?

    ((rc!=success)) || if ! is_empty_array selectors_actions; then
                            parameterize "$diff_only"
                            trace "Parameterized for ${#source_files[@]} files with ${#selectors_actions[@]} actions."
                       fi
    ((rc==success)) || { warning "Skipping repository in '$target_root'."; continue; }

    add_summary_header "$target_path"

    # shellcheck disable=SC2015 # Note that A && B || C is not if-then-else. C may run when A is true.
    for (( files_index=0; files_index < ${#source_files[@]}; files_index++ )); do
        rc=$success
        # iterate through the source files for the current target repository
        source_file="${source_files[files_index]}"
        target_file="${target_files[files_index]}"
        actions="${file_actions[files_index]}"

        if ! "${config_is_toolchain[files_index]}" || "$copy_toolchain_files"; then
            hold_file=false
        else
            hold_file=true
        fi

        if [[ -z $actions ]]; then
            #  this file was excluded by the parameterize function
            trace "$(printf "%-84s ---- Skipping  ---- %-s\n" "${source_file#"$vm2_repos/$vm2_sot_repo_name/templates/"}" "${target_file#"$vm2_repos/"}")"
            continue
        fi

        trace "SoT File: '${source_file#"$vm2_repos/$vm2_sot_repo_name/templates/"}' vs Target File: '${target_file#"$vm2_repos/"}' with actions '$actions'..."

        file_difference_txt=''
        todo_or_done_txt=''

        if [[ ! -s "$target_file" ]]; then
            # if the target file does not exist - copy it or ask the user and if they say yes, then copy it
            # do not show visual diff for the actions that are not asking the user anything
            trace "$(printf "%-s does not exist\n" "${target_file#"$vm2_repos"/}")"

            file_difference_txt=" ✗ missing"

            if $diff_only; then
                # no action taken => "to do": $actions
                if $hold_file; then
                    todo_or_done_txt="hold $actions"            # if different, todo hold the actions
                else
                    todo_or_done_txt="$actions"                 # if different, todo the actions
                fi
            elif ! $hold_file; then
                # action taken => "done": ...
                case $actions in
                    "$action_ignore" )
                        (( ++summary_ignore_count ))
                        todo_or_done_txt="ignored"
                        ;;

                    "$action_merge_or_copy" | "$action_ask_to_merge" | "$action_ask_to_copy" | "$action_ask_to_copy_shared")
                        confirm "Target file '$target_file' does not exist. Do you want to copy it from '$source_file'?" "y" && {
                            copy_file "$source_file" "$target_file"                             || { rc=$?; todo_or_done_txt="copy failed"; }
                            ((rc!=success)) || todo_or_done_txt="copied"
                        } || {
                            (( ++summary_skipped_count ))
                            todo_or_done_txt="skipped"
                        }
                        ;;

                    "$action_merge" | "$action_copy" | "$action_copy_shared" )
                        # a missing target has no shared-block markers of its own to preserve -- bootstrap it
                        # with the whole SoT file, same as 'merge'/'copy' already do
                        copy_file "$source_file" "$target_file"                                 || { rc=$?; todo_or_done_txt="copy failed"; }
                        ((rc!=success)) || todo_or_done_txt="copied"
                        ;;

                    * )                                                                         error "$err_logic_error" "Unknown action '$actions' for files '$source_file' and '$target_file'."
                                                                                                todo_or_done_txt="error"
                                                                                                press_any_key
                        ;;
                esac
            else
                if [[ $actions == "$action_ignore" ]]; then
                    (( ++summary_ignore_count ))
                    todo_or_done_txt="ignored"
                else
                    (( ++summary_held_count ))
                    todo_or_done_txt="held"
                fi
            fi

            add_summary_line "$source_file" "$target_file" "$actions" "$file_difference_txt" "$todo_or_done_txt"
            ((rc==success)) || ((++file_errors))
            continue
        fi

        # calculate the difference and if required: warn about missing markers and/or show the files in the diff tool
        difference=$positive
        are_different "$source_file" "$target_file" "$actions" "$hold_file" || difference=$?

        # are_different() reports four outcomes:
        #   - for files with no usable shared-block markers:
        #       - identical ($negative)
        #       - plain different ($positive)
        #   - when both files have well-formed markers, the report is about the marked-off portion only:
        #       - shared_equal
        #       - shared_not_equal
        # Every non-identical outcome is still "different" for the purposes of every OTHER action below;
        # only 'copy shared'/'ask to copy shared' branch on the finer-grained code.

        case $difference in
            "$positive" )                                                                       file_difference_txt=" $not_eq_ch different" ;;
            "$negative" )                                                                       file_difference_txt=" $equals_ch identical" ;;
            "$shared_equal" )                                                                   file_difference_txt=" $check_ch shared identical" ;;
            "$shared_not_equal" )                                                               file_difference_txt=" $cross_ch shared different" ;;
            * )                                                                                 exit_with_bug "$err_unexpected_error" "Unexpected return code '$difference'." ;;
        esac
        if $diff_only; then
            case $difference in
                "$positive" )         $hold_file &&                                             todo_or_done_txt="hold $actions" || todo_or_done_txt="$actions" ;;
                "$negative" )                                                                   todo_or_done_txt=" --" ;;
                "$shared_equal" )                                                               todo_or_done_txt=" --" ;;
                "$shared_not_equal" ) $hold_file &&                                             todo_or_done_txt="hold $actions" || todo_or_done_txt="$actions" ;;
                * )                                                                             exit_with_bug "$err_unexpected_error" "Unexpected return code '$difference'.";;
            esac
            add_summary_line "$source_file" "$target_file" "$actions" "$file_difference_txt" "$todo_or_done_txt"
            continue;
        fi

        if ((difference == negative)); then
            todo_or_done_txt=" --" # if not different, done nothing
            add_summary_line "$source_file" "$target_file" "$actions" "$file_difference_txt" "$todo_or_done_txt"
            continue;
        fi

        if $hold_file; then
            (( ++summary_held_count )) &&
            todo_or_done_txt="held"
            add_summary_line "$source_file" "$target_file" "$actions" "$file_difference_txt" "$todo_or_done_txt"
            continue;
        fi

        case $actions in
            "$action_ignore" )
                (( ++summary_ignore_count ))
                todo_or_done_txt="ignored"
                ;;

            "$action_merge_or_copy" )
                choose "What do you want to do?" \
                    choice \
                        "Do nothing - continue" \
                        "Merge the files" \
                        "Copy '$source_file' file to '$target_file'"
                case $choice in
                    2 ) merge "$source_file" "$target_file" &&
                            todo_or_done_txt="merged" ||
                            todo_or_done_txt="not merged"
                        ;;
                    3 ) copy_file "$source_file" "$target_file"                                 || { rc=$?; todo_or_done_txt="copy failed"; }
                        ((rc!=success)) || todo_or_done_txt="copied"
                        ;;
                    * ) (( ++summary_skipped_count ))
                        todo_or_done_txt="skipped"
                        ;;
                esac
                ;;

            "$action_ask_to_merge" )
                confirm "Do you want to merge '$source_file' to file '$target_file'?" "n" && {
                    merge "$source_file" "$target_file" &&
                        todo_or_done_txt="merged" ||
                        todo_or_done_txt="not merged"
                } || {
                    (( ++summary_skipped_count ))
                    todo_or_done_txt="skipped"
                }
                ;;

            "$action_merge" )
                merge "$source_file" "$target_file" &&
                    todo_or_done_txt="merged" ||
                    todo_or_done_txt="not merge"
                ;;

            "$action_ask_to_copy" )
                confirm "Do you want to copy '$source_file' to file '$target_file'?" "n" && {
                    copy_file "$source_file" "$target_file"                                     || { rc=$?; todo_or_done_txt="copy failed"; }
                    ((rc!=success)) || todo_or_done_txt="copied"
                } || {
                    (( ++summary_skipped_count ))
                    todo_or_done_txt="skipped"
                }
                ;;

            "$action_copy" )
                copy_file "$source_file" "$target_file"                                         || { rc=$?; todo_or_done_txt="copy failed"; }
                ((rc!=success)) || todo_or_done_txt="copied"
                ;;

            "$action_copy_shared" )
                case $difference in
                    "$shared_equal" )
                        (( ++summary_shared_ignore_count ))
                        todo_or_done_txt="ignored shared"
                        ;;

                    "$shared_not_equal" )
                        copy_shared_block "$source_file" "$target_file"                         || { rc=$?; todo_or_done_txt="copy shared failed"; }
                        ((rc!=success)) || todo_or_done_txt="copied shared"
                        ;;

                    * ) # shared-block markers missing/malformed in one of the files -- are_different()
                        # already warned; fall back to merge rather than risk clobbering private content
                        # with a full-file copy
                        merge "$source_file" "$target_file" &&
                            todo_or_done_txt="merged" ||
                            todo_or_done_txt="not merged"
                        ;;
                esac
                ;;

            "$action_ask_to_copy_shared" )
                case $difference in
                    "$shared_equal" )
                        (( ++summary_shared_ignore_count ))
                        todo_or_done_txt="ignored shared"
                        ;;

                    "$shared_not_equal" )
                        # shellcheck disable=SC2015 # Note that A && B || C is not if-then-else. C may run when A is true.
                        confirm "Do you want to copy the shared block from '$source_file' to '$target_file'?" "n" && {
                            copy_shared_block "$source_file" "$target_file"                     || { rc=$?; todo_or_done_txt="copy shared failed"; }
                            ((rc!=success)) || todo_or_done_txt="copied shared"
                        } || {
                            (( ++summary_shared_skipped_count ))
                            todo_or_done_txt="skipped"
                        }
                        ;;

                    # shared-block markers missing/malformed -- fall back to asking to merge
                    * ) confirm "Do you want to merge '$source_file' to file '$target_file'?" "n" && {
                            merge "$source_file" "$target_file" &&
                                todo_or_done_txt="merged" ||
                                todo_or_done_txt="not merged"
                        } || {
                            (( ++summary_skipped_count ))
                            todo_or_done_txt="skipped"
                        }
                        ;;
                esac
                ;;

            * ) bug "$err_logic_error" "Unknown action '$actions' for files '$source_file' and '$target_file'."
                                                                                                todo_or_done_txt="error!"
                press_any_key
                ;;
        esac
        add_summary_line "$source_file" "$target_file" "$actions" "$file_difference_txt" "$todo_or_done_txt"
        ((rc==success)) || ((++file_errors))
    done # SoT files loop

    echo "" >> "$summary_file"

    get_repo_state "$target_root" repo_state false || true
    repo_name=${repo_state[$key_name]}
    if [[ -n "$repo_name" ]] && ! is_in "$repo_name" "${vm2_repositories[@]}"; then
        warning "The repository '$repo_name' is not in the list 'vm2_repositories' (see \$VM2_REPOS/vm2.DevOps/scripts/bash/lib/_constants.sh)."  \
                "Any vm2 script that works on all vm2 repositories or uses the '--all-repositories' switch will ignore the '$repo_name' in their operations." \
                "If it SHOULD be included, ensure that '$repo_name' is added to the 'vm2_repositories' list."
        press_any_key
    fi

done # repositories loop
! has_errors || ((++repo_errors))

summarize

((repo_errors==0 && file_errors==0)) || exit "$failure"
