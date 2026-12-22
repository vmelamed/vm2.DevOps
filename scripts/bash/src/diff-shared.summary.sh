# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

declare -x script_name
declare -x script_dir
declare -x lib_dir

# vm2 core lib exit codes
declare -x err_invalid_arguments
declare -x err_argument_value
declare -x err_not_directory

# vm2 core lib constants
declare -x clr_reset
declare -x clr_red
declare -x clr_green
declare -x clr_yellow
declare -x clr_blue
declare -x clr_light_grey

# this script variables
declare -x diff_only
declare -x summary_file
declare -x target_paths
declare -x target_modes
declare -x target_statuses

# Summary variables:
# Found in state:
declare -xi summary_identical_count=0
declare -xi summary_diff_count=0
declare -xi summary_ignore_count=0
declare -xi summary_held_count=0

declare -xi summary_shared_identical_count=0
declare -xi summary_shared_diff_count=0

# Actions taken:
declare -xi summary_skipped_count=0
declare -xi summary_not_merged_count=0
declare -xi summary_merged_count=0
declare -xi summary_copied_count=0

declare -xi summary_shared_skipped_count=0
declare -xi summary_shared_copied_count=0

declare -x repo_errors
declare -x file_errors

function add_summary_header()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): the path to the target directory."
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_not_directory" "${FUNCNAME[0]}() requires argument 1 to be the path to the target directory (provided '${1-<missing>}')."
                                                                                                exit_if_has_bugs

    local target_path="$1"
    local target=${target_path#"$vm2_repos/"}
    local target=${target%%/*}

    # shellcheck disable=SC2015 # Note that A && B || C is not if-then-else. C may run when A is true.
    $diff_only && {
        echo -e "### Target Repository: $target ($target_path)\n"
        echo -e "| Source Path | Target Path | Filename | Actions: | Difference | To do: |"
        echo -e "|:------------|:------------|:---------|:---------|:-----------|:-------|"
    } >> "$summary_file" || {
        echo -e "### Target Repository: $target ($target_path)\n"
        echo -e "| Source Path | Target Path | Filename | Actions: | Difference | Done:  |"
        echo -e "|:------------|:------------|:---------|:---------|:-----------|:-------|"
    } >> "$summary_file"

    info "Target repository '$target' ($target_path)..."

    target_dump_vars=(
        --quiet
        --header "Configuration for Target '$target':"
        diff_tool
        diff_command
        merge_tool
        merge_command
        --header "Data Model:"
        source_files
        target_files
        file_actions
    )

    dump_vars "${target_dump_vars[@]}"
}

function add_summary_line()
{
    (( $# == 5 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 5 arguments (provided $#):" \
                                                                                                                                "  - the source file" \
                                                                                                                                "  - the target file" \
                                                                                                                                "  - the actions associated with the file" \
                                                                                                                                "  - the differences" \
                                                                                                                                "  - the action taken"

    local source_file="$1"
    local target_file="$2"
    local actions="$3"
    local difference="$4"
    local action="$5"

    filename="$(basename "$source_file")"

    rel_source_path="$(dirname "$source_file")"
    rel_source_file="${rel_source_path#"$vm2_repos/"}"

    rel_target_path="$(dirname "$target_file")"
    rel_target_file="${rel_target_path#"$vm2_repos/"}"

    echo "| $rel_source_file | $rel_target_file | $filename | $actions | $difference | $action |" >> "$summary_file"
}

#-------------------------------------------------------------------------------------------
# @description Traces the status of files (identical, different, etc.) with color-coded output.
#
# @arg $1 string status of the file (identical, different, etc.)
# @arg $2 string path to the file
# @arg $3 string additional information (optional)
#
# @exitcode 0: the status was successfully traced.
#-----------------------------------------------------------------------------------------------
function trace_files()
{
    local _format
    local _clr

    case "${1,,}" in
        identical )
            _clr=$clr_green
            _format="%-84s ${_clr}==== Identical ====${clr_reset} %-s\n"
            ;;
        ignored )
            _clr=$clr_light_grey
            _format="%-84s ${_clr}~~~~ Ignored ~~~~${clr_reset} %-s\n"
            ;;
        different )
            _clr=$clr_red
            _format="%-84s ${_clr}≠≠≠≠ Different ≠≠≠≠${clr_reset} %-s\n"
            ;;
        not_changed )
            _clr=$clr_yellow
            _format="%-84s ${_clr}←→←→ No change ←→←→${clr_reset} %-s\n"
            ;;
        merged )
            _clr=$clr_blue
            _format="%-84s ${_clr}→←→← Merged    →←→←${clr_reset} %-s\n"
            ;;
        copied )
            _clr=$clr_green
            _format="%-84s ${_clr}→→→→ Copied    →→→→${clr_reset} %-s\n"
            ;;
        skipped )
            _clr=$clr_yellow
            _format="%-84s ${_clr}---- Skipping  ----${clr_reset} %-s\n"
            ;;
        * )
            _format="%-84s ??????????????????? %-s\n"
    esac
    # shellcheck disable=SC2059 # Suppress warnings about printf format strings being non-literal
    trace "$(printf "$_format" "${2#"$vm2_repos/$vm2_sot_repo_name/templates/"}" "${3#"$vm2_repos/"}")"
}

function summarize()
{
    declare -a args=(
        --force
        --quiet
        --markdown
        --header "Summary:"
        --header "  Found:"
        --nameref "Identical"           summary_identical_count
        --nameref "Different"           summary_diff_count
        --nameref "Ignored"             summary_ignore_count
        --nameref "Held"                summary_held_count
        --blank
        --nameref "Shared Identical"    summary_shared_identical_count
        --nameref "Shared Different"    summary_shared_diff_count
        --header "  Actions:"
        --nameref "Copied"              summary_copied_count
        --nameref "Skipped"             summary_skipped_count
        --nameref "Merged"              summary_merged_count
        --nameref "Not Merged"          summary_not_merged_count
        --blank
        --nameref "Shared Copied"       summary_shared_copied_count
        --nameref "Shared Skipped"      summary_shared_skipped_count
        --header "  Errors:"
        --nameref "Failed Repos"        repo_errors
        --nameref "Failed Files"        file_errors
    )
    dump_vars "${args[@]}" >> "$summary_file"

    # shellcheck disable=SC2015 # A && B || C is not if-then-else. C may run when A is true but B is false.
    is_tool_present glow &&
        glow "$summary_file" -w 180 ||
        cat "$summary_file"
}

#-----------------------------------------------------------------------------------------------
# @description Adds to the summary what was done in each target repository.
#-----------------------------------------------------------------------------------------------
function add_summary_targets()
{
    local -i _i
    {
        echo -e "## Repositories\n"
        echo -e "| Repository | Mode | Status |"
        echo -e "|:-----------|:-----|:-------|"
        for (( _i=0; _i < ${#target_paths[@]}; _i++ )); do
            echo "| ${target_paths[_i]#"$vm2_repos/"} | ${target_modes[_i]} | ${target_statuses[_i]} |"
        done
        echo
    } >> "$summary_file"
}
