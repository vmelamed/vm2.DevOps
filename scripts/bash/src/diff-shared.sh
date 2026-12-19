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
declare -x err_tool_error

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
declare -x restore_lock_files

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

declare -x update_lock_files

declare -x diff_tool
declare -x diff_command
declare -x merge_tool
declare -x merge_command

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
declare -i rc=$success
declare -i repo_errors=0
declare -i file_errors=0

# iterate through the target repositories
for (( targets_index=0; targets_index < ${#target_roots[@]}; targets_index++ )); do
    ! has_errors || ((++repo_errors))
    reset_errors
    rc=$success
    update_lock_files=false
    target_root="${target_roots[targets_index]}"
    target_path="${target_paths[targets_index]}"

    validate_repo_versions "$target_root" copy_toolchain_files                                  || rc=$?

    # Re/load tools and model from the global configuration
                       diff_tool=$config_diff_tool
                       diff_command=$config_diff_command
                       merge_tool=$config_merge_tool
                       merge_command=$config_merge_command

    ((rc!=success)) || configure_target_files "$target_root" target_files                       || rc=$?
                       source_files=("${config_source_files[@]}")
                       file_actions=("${config_file_actions[@]}")

    ((rc!=success)) || customize "$sot_path" "$target_root"                                     || rc=$?
    ((rc!=success)) || parameterize
    ((rc==success)) || {
                            warning "Skipping repository in '$target_root'."
                            continue
                       }

    add_summary_header "$target_path"

    for (( files_index=0; files_index < ${#source_files[@]}; files_index++ )); do
        if [[ -s ${target_files[files_index]} ]]; then
            act_on_present_target "$files_index" "$copy_toolchain_files" || ((++file_errors))
        else
            act_on_missing_target "$files_index" "$copy_toolchain_files" || ((++file_errors))
        fi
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

    if $update_lock_files && $restore_lock_files; then
        info "Updating the lock-files in repository '$target_root'"
        refresh_repo_lock_files "$target_root"                                                  || with_error rc "$err_tool_error" "Failed to regenerate the lock files in '$target_root'."
    fi

done # repositories loop
! has_errors || ((++repo_errors))

summarize

((repo_errors==0 && file_errors==0)) || exit "$failure"
