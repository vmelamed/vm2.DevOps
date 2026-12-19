# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This file is intended to be sourced, not executed directly.

# constants from lib:
declare -x success
declare -x err_invalid_arguments
declare -x err_argument_value
declare -x err_invalid_nameref

declare -x fail_em
declare -x question_em
declare -x right_arrow_em
declare -x check_em
declare -x up_arrow_em

# timing variables for performance measurement. us stands for microseconds.
declare -x search_us
declare -x search_count

#-----------------------------------------------------------------------------------------------
# @description Checks the versions of one section of a 'Directory.Packages.props' file against NuGet and upgrades what
#   can be upgraded. Each result is recorded as a row: 'label|package|current|new|result'.
#   In dry-run mode the file is not changed; the rows say what would be updated.
#
# @arg $1 string Path to 'Directory.Packages.props'.
# @arg $2 string Section to process: 'shared' or 'repo'.
# @arg $3 string Label for the summary (e.g., the repository name).
# @arg $4 nameref Array that receives the summary rows.
#
# @exitcode success=0: the section was processed.
#-----------------------------------------------------------------------------------------------
function update_section_versions()
{
    (( $# == 4 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 4 arguments (provided $#):" \
                                                                                                                                "  - the path of the file to be updated" \
                                                                                                                                "  - the flag designating which section of the file must be updated must be either 'shared' or 'repo'" \
                                                                                                                                "  - the summary label" \
                                                                                                                                "  - the name of the summary rows array."
    [[ ! -v 1 || -f $1 ]]                                                                       || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the path of the file to be updated, to be a path to an existing file (provided '${1-<missing>}')."
    [[ ! -v 2 || $2 == shared || $2 == repo ]]                                                  || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 2, the section of the file to update, to be 'shared' or 'repo' (provided '${2-<missing>}')."
    [[ ! -v 3 || -n $3 ]]                                                                       || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 3, the label, to be non-empty."
    [[ ! -v 4 ]] || { is_indexed_array "$4" && is_mutable "$4"; }                               || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 4 to name a writable indexed array for the summary rows (provided '${4-<missing>}')."
                                                                                                exit_if_has_bugs

    local _file=$1
    local _section=$2
    local _label=$3
    local -n __rows_ref=$4   # The summary rows array that will receive the results of processing this section

    local -A _versions=()   # Associative array of package ID => current version
    local -a _ids=()        # array of package IDs
    local -a _found=()      # array of versions found for the package
    local _current _selected _candidate _result _all_prerelease _query_rc _t0

    read_package_versions "$_file" "$_section" _versions
    (( ${#_versions[@]} > 0 )) && readarray -t _ids < <(printf '%s\n' "${!_versions[@]}" | sort -f)

    local _id
    local _current          # the current version of the package _id

    for _id in "${_ids[@]}"; do
        _current=${_versions[$_id]}

        trace "$_label: checking '$_id' (current: $_current)..."
        _t0=$(now_us)
        query_package_versions "$_id" _found && _query_rc=0 || _query_rc=$?
        _t1=$(now_us)
        search_us=$(( search_us + _t1 - _t0 ))    # accumulate the search durations: (( _t1 - _t0 )) is the duration of this search
        search_count=$(( search_count + 1 ))

        if (( _query_rc != success )); then
            __rows_ref+=("$_label|$_id|$_current|-|$fail_em search failed")
            continue
        fi
        if (( ${#_found[@]} == 0 )); then
            __rows_ref+=("$_label|$_id|$_current|-|$question_em not found in any source")
            continue
        fi

        _selected=$_current
        select_upgrade_version "$_current" _selected "${_found[@]}"

        if [[ $_selected == "$_current" ]]; then
            _all_prerelease=true
            for _candidate in "${_found[@]}"; do
                is_semver_release "$_candidate" && _all_prerelease=false
            done
            if $_all_prerelease; then
                _result="$right_arrow_em prerelease only"
            else
                _result="$check_em already latest"
            fi
            __rows_ref+=("$_label|$_id|$_current|$_selected|$_result")
            continue
        fi

        if set_package_version "$_file" "$_section" "$_id" "$_selected"; then
            _result="$up_arrow_em updated"
        else
            _result="$fail_em failed to write"
        fi
        __rows_ref+=("$_label|$_id|$_current|$_selected|$_result")
    done
}
