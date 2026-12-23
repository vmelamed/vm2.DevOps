# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This file is intended to be sourced, not executed directly.

# constants from lib:
declare -x success
declare -x negative
declare -x err_invalid_arguments
declare -x err_argument_value
declare -x err_logic_error
declare -x err_tool_error
declare -x err_invalid_item
declare -x err_io_failure
declare -x err_invalid_nameref

declare -x fail_em
declare -x question_em
declare -x right_arrow_em
declare -x check_em
declare -x up_arrow_em
declare -x hold_em

# this script's arguments
declare -x allow_major

# timing variables for performance measurement. us stands for microseconds.
declare -x search_us
declare -x search_count

# One PackageVersion element on ONE line, Include before Version, double quotes. Groups: 1 prefix, 2 id, 3 middle,
# 4 version, 5 suffix -- set_package_version reassembles 1..5 with a new 4, so the line's original spacing survives.
# Anything else (multi-line elements, other attribute order, single quotes) is rejected by is_valid_packages_file
# before a run writes anything, instead of being silently skipped.
declare -xr package_regex='^([[:space:]]*<PackageVersion[[:space:]]+Include=")([^"]+)("[[:space:]]+Version=")([^"]+)("[[:space:]]*/>.*)$'

#-----------------------------------------------------------------------------------------------
# @description Verifies that every PackageVersion element in a 'Directory.Packages.props' file has the one-line shape
#   that read_package_versions and set_package_version understand ($package_regex). Reports EVERY offending line, with
#   file and line number, so the caller can stop before anything is written instead of silently skipping packages.
#   Lines containing '<!--' or '-->' are ignored, the same way the reader ignores them.
#
# Note: the XML parsing is sub-optimal and it is expected that additional rules are followed:
#   - the file is well-formed XML
#   - all comments are single line: '<!-- valid single line comment -->'
#   - the comments are not mixed with XML elements on the same line '<!-- invalid single comment mixed with element --><PackageVersion...>'
#   - the XML elements specifying package versions are single-line elements of the form: <PackageVersion Include="..." Version="..." />
#
# @arg $1 string Path to 'Directory.Packages.props'.
#
# @exitcode success=0: every PackageVersion line has the supported shape.
# @exitcode err_invalid_item=14: at least one does not (each one is reported via error()).
#-----------------------------------------------------------------------------------------------
function is_valid_packages_file()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): the path to 'Directory.Packages.props'."
    [[ ! -v 1 || -f $1 ]]                                                                       || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 1 to be a path to an existing file (provided '${1-<missing>}')."
                                                                                                exit_if_has_bugs

    local -i _rc=$success

    local _file=$1
    local _line
    local _line_number=0

    while IFS= read -r _line || [[ -n $_line ]]; do
        (( ++_line_number ))
        [[ $_line == *"<PackageVersion"* ]]           || continue # skip non-PackageVersion lines, e.g., "<ItemGroup..."
        [[ $_line == *"<!--"* || $_line == *"-->"* ]] && continue # skip comments, e.g., <!-- <PackageVersion... /> -->
        [[ $_line =~ $package_regex ]]                && continue # validate PackageVersion lines, e.g., <PackageVersion Include="<id>" Version="<version>" />

        _rc=$err_invalid_item
        error "$_rc" "$_file:$_line_number: unsupported PackageVersion format; expected one line in the form" \
                     "  <PackageVersion Include=\"<id>\" Version=\"<version>\" />" \
                     "  but found: $_line"
    done < "$_file"

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Finds, among the candidate versions of a package, the two versions it can be updated to. Only stable
#   release versions are considered, and neither result is ever lower than the current version (never a downgrade):
#     - the highest candidate compatible with the current version (`is_semver_compatible`: the same major version, or
#       the same 0.minor for a 0.x package), or the current version when there is none;
#     - the highest candidate overall, a new major version included, or the current version when there is none.
#   The function only reports what is available; the caller decides which one to take (e.g. '--allow-major').
#
# @arg $1 string The package's current version, as written in 'Directory.Packages.props': a SemVer 2.0.0 version.
# @arg $2 nameref The name of a variable that receives the highest compatible version.
# @arg $3 nameref The name of a variable that receives the highest version.
# @arg $@ string Candidate versions found by the search (zero or more; prereleases and non-SemVer versions are ignored).
#
# @exitcode success=0: always.
#
# @example
#   select_update_version 10.0.5 compatible latest 10.0.15 11.0.1 11.1.0-preview.1    # compatible=10.0.15 latest=11.0.1
#-----------------------------------------------------------------------------------------------
function select_update_version()
{
    (( $# >= 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires at least 3 arguments (provided $#):" \
                                                                                                                                "  - the current version" \
                                                                                                                                "  - the name of the variable that receives the highest compatible version" \
                                                                                                                                "  - the name of the variable that receives the highest version" \
                                                                                                                                "  - zero or more candidate versions"
    [[ ! -v 1 ]] || is_semver "$1"                                                              || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 1, the current version, to be a valid Semantic Versioning 2.0.0 string (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 2 to name a writable variable for the highest compatible version (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the highest version (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local _current=$1
    local -n __compatible=$2
    local -n __latest=$3

    __compatible=$_current
    __latest=$_current

    local _candidate

    shift 3
    for _candidate in "$@"; do
        is_semver_release "$_candidate"                                                         || continue
        if semver_gt "$_candidate" "$__latest"; then
            __latest=$_candidate
        fi
        if semver_gt "$_candidate" "$__compatible" && is_semver_compatible "$_current" "$_candidate"; then
            __compatible=$_candidate
        fi
    done

    return "$success"
}

#-----------------------------------------------------------------------------------------------
# @description Markers that delimit a "shared" block within an otherwise private/local file -- content between them is expected
#   to stay synced with the SoT, while everything outside is left entirely to the target repository. Matched as a plain
#   substring anywhere on a line; any trailing text after the marker on that line (e.g. a human-readable "Beginning of shared
#   content" label) is purely descriptive and ignored by the scanner. The two marker LINES themselves are delimiters and are
#   never considered part of the shared content.
#-----------------------------------------------------------------------------------------------
declare -x shared_begin_marker
declare -x shared_end_marker

#-----------------------------------------------------------------------------------------------
# @description Returns the section of 'Directory.Packages.props' a package line belongs to: the shared block between
#   the 'begin/end shared content' markers, or the repository-specific part outside them.
#
# Note: the XML parsing is sub-optimal and it is expected that additional rules are followed:
#   - the file is well-formed XML
#   - all comments are single line: '<!-- valid single line comment -->'
#   - the comments are not mixed with XML elements on the same line '<!-- invalid single comment mixed with element --><PackageVersion...>'
#   - the XML elements specifying package versions are single-line elements of the form: <PackageVersion Include="..." Version="..." />
#
# @arg $1 string The section to match: 'shared' or 'repo'.
# @arg $2 string A line of the file.
# @arg $3 nameref The name of a variable that tracks whether the current line is inside the shared block.
#
# @exitcode success=0: the line belongs to the requested section.
# @exitcode negative=1: the line belongs to the other section, or is a marker line.
#-----------------------------------------------------------------------------------------------
function _props_line_in_section()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - the section to match ('shared' or 'repo')" \
                                                                                                                                "  - the line of the file to test" \
                                                                                                                                "  - the name of the variable that tracks whether the current line is inside the shared block"
    [[ ! -v 1 || $1 == shared || $1 == repo ]]                                                  || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 1, the section to match, to be 'shared' or 'repo' (provided '${1-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 3 to name a writable variable that tracks whether the line is inside the shared block (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    [[ -z ${2-} ]] && return "$negative" # shortcut for empty XML lines

    local _section=$1
    local _line=$2
    local -n __in_shared_ref=$3

    [[ $_line != *"$shared_begin_marker"* ]] || { __in_shared_ref=true; return "$negative"; }
    [[ $_line != *"$shared_end_marker"* ]]   || { __in_shared_ref=false; return "$negative"; }

    [[ $_section == shared && $__in_shared_ref == true ]] && return "$success"
    [[ $_section == repo && $__in_shared_ref != true ]] && return "$success"

    return "$negative"
}

#-----------------------------------------------------------------------------------------------
# @description Reads the package versions of one section of a 'Directory.Packages.props' file. Commented-out lines are
#   ignored. The keys keep the casing used in the file.
#
# Note: the XML parsing is sub-optimal and it is expected that additional rules are followed:
#   - the file is well-formed XML
#   - all comments are single line: '<!-- valid single line comment -->'
#   - the comments are not mixed with XML elements on the same line '<!-- invalid single comment mixed with element --><PackageVersion...>'
#   - the XML elements specifying package versions are single-line elements of the form: <PackageVersion Include="..." Version="..." />
#
# @arg $1 string Path to 'Directory.Packages.props'.
# @arg $2 string The section to read: 'shared' or 'repo'.
# @arg $3 nameref Associative array that receives package ID => version.
#
# @exitcode success=0: the file was read.
#-----------------------------------------------------------------------------------------------
function read_package_versions()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - the path to 'Directory.Packages.props' file" \
                                                                                                                                "  - the section ('shared' or 'repo')" \
                                                                                                                                "  - the name of the variable that receives the versions"
    [[ ! -v 1 || -f $1 ]]                                                                       || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 1 to be a path to an existing file (provided '${1-<missing>}')."
    [[ ! -v 2 || $2 == shared || $2 == repo ]]                                                  || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 2 to be either 'shared' or 'repo' (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || { is_associative_array "$3" && is_mutable "$3"; }                           || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 3 to name a writable associative array for the package versions (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local _file=$1
    local _section=$2
    local -n __versions_ref=$3

    local _line
    local _id
    local _version
    local _inside=false

    __versions_ref=()
    while IFS= read -r _line || [[ -n $_line ]]; do
        _props_line_in_section "$_section" "$_line" _inside || continue # Skip lines outside the specified section
        [[ $_line == *"<!--"* || $_line == *"-->"* ]] && continue       # Skip lines containing comments
        [[ $_line =~ $package_regex ]] || continue                      # Skip lines that do not match the package regex
        _id=${BASH_REMATCH[2]}                                          # package_regex groups: 1 prefix, 2 id, 3 middle, 4 version, 5 suffix
        _version=${BASH_REMATCH[4]}
        # shellcheck disable=SC2004 # $/${} is unnecessary on arithmetic variables.
        __versions_ref[$_id]=$_version
    done < "$_file"
}

#-----------------------------------------------------------------------------------------------
# @description Rewrites the version of one package in one section of a 'Directory.Packages.props' file, changing only that
#   line's Version attribute. The package ID is matched case-insensitively and the casing in the file is kept.
#
# @arg $1 string Path to 'Directory.Packages.props'.
# @arg $2 string The section to edit: 'shared' or 'repo'.
# @arg $3 string Package ID.
# @arg $4 string New version.
#
# @exitcode success=0: the package line was rewritten.
# @exitcode err_logic_error: the package is not in that section of the file.
# @exitcode err_io_failure
#-----------------------------------------------------------------------------------------------
function set_package_version()
{
    local _file=$1 _section=$2 _id=$3 _new=$4
    local _line _tmp _inside=false _done=false _line_id _line_version
    local _rc=$success

    _tmp=$(mktemp)                                                                              ||  {
                                                                                                        with_error _rc "$err_io_failure" "Failed to create a temporary file."
                                                                                                        return "$_rc"
                                                                                                    }
    while IFS= read -r _line || [[ -n $_line ]]; do
        if _props_line_in_section "$_section" "$_line" _inside &&
           [[ $_line != *"<!--"* && $_line != *"-->"* && $_line =~ $package_regex ]] &&
           [[ ${BASH_REMATCH[2]} == "$_id" || ${BASH_REMATCH[2],,} == "${_id,,}" ]] &&
           [[ $_done == false ]]; then
            _line="${BASH_REMATCH[1]}${BASH_REMATCH[2]}${BASH_REMATCH[3]}${_new}${BASH_REMATCH[5]}"
            _done=true
        fi
        printf '%s\n' "$_line" >> "$_tmp"
    done < "$_file"


    if [[ $_done == true ]]; then
        execute mv -- "$_tmp" "$_file"                                                          || with_error _rc "$err_io_failure" "Failed to move the temporary file to '$_file'."
    else
        _rc=$err_logic_error
    fi

    rm -f "$_tmp"

    return "$_rc"
}

# shellcheck disable=SC2016 # Info: Expressions don't expand in single quotes, use double quotes for that.
declare -r ver_qry='.searchResult[].packages[] | select((.id | ascii_downcase) == ($id | ascii_downcase)) | .version'

#-----------------------------------------------------------------------------------------------
# @description Lists every version of a package found in the configured NuGet sources, using 'dotnet package search'.
#   Versions from all sources are returned; the package ID is matched case-insensitively.
#
# @arg $1 string Package ID.
# @arg $2 nameref Array that receives the versions.
#
# @exitcode success=0: the search ran (the array may be empty when the package is not found).
# @exitcode err_tool_error: the search failed.
#-----------------------------------------------------------------------------------------------
function query_package_versions()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#): the package ID and the name of the variable that receives the versions."
    [[ ! -v 1 || -n $1 ]]                                                                       || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 1, the package ID, to be non-empty."
    [[ ! -v 2 ]] || { is_indexed_array "$2" && is_mutable "$2"; }                               || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 2 to name a writable indexed array for the versions (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local _rc=$success
    local _id=$1
    local -n __found_ref=$2
    local _json

    _json=$(dotnet package search "$_id" --exact-match --format json 2>/dev/null)               || return "$err_tool_error"

    local _output_file

                        _output_file=$(mktemp)                                                  || with_error _rc "$err_io_failure" "Failed to create a temporary output file."
    ((_rc!=success)) || jq -r --arg id "$_id" "$ver_qry" <<< "$_json" > "$_output_file"         || with_error _rc "$err_tool_error" "Failed to query package versions."
    ((_rc!=success)) || readarray -t __found_ref < "$_output_file"                              || with_error _rc "$err_io_failure" "Failed to read package versions from temporary output file."

    rm -f "$_output_file"
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Checks the versions of one section of a 'Directory.Packages.props' file against NuGet and updates what
#   can be updated: to the highest compatible stable version (the same major version, see `is_semver_compatible`), or,
#   when '$allow_major' is true, to the highest stable version. Each result is recorded as a row:
#   'label|package|current|new|latest|result', where 'latest' is the highest stable version found, so the summary shows
#   what was held back. A current version that is not SemVer 2.0.0 (e.g. '18.0.36421.1', or a range like '[1.0]') is
#   skipped without a search. In dry-run mode the file is not changed; the rows say what would be updated.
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
    local _current _compatible _latest _selected _candidate _result _all_prerelease _query_rc _t0 _t1

    read_package_versions "$_file" "$_section" _versions
    (( ${#_versions[@]} > 0 )) && readarray -t _ids < <(printf '%s\n' "${!_versions[@]}" | sort -f)

    local _id
    local _current          # the current version of the package _id

    for _id in "${_ids[@]}"; do
        _current=${_versions[$_id]}

        if ! is_semver "$_current"; then
            __rows_ref+=("$_label|$_id|$_current|-|-|$right_arrow_em non-SemVer version; skipped")
            continue
        fi

        trace "$_label: checking '$_id' (current: $_current)..."
        _t0=$(now_us)
        query_package_versions "$_id" _found && _query_rc=0 || _query_rc=$?
        _t1=$(now_us)
        search_us=$(( search_us + _t1 - _t0 ))    # accumulate the search durations: (( _t1 - _t0 )) is the duration of this search
        search_count=$(( search_count + 1 ))

        if (( _query_rc != success )); then
            __rows_ref+=("$_label|$_id|$_current|-|-|$fail_em search failed")
            continue
        fi
        if (( ${#_found[@]} == 0 )); then
            __rows_ref+=("$_label|$_id|$_current|-|-|$question_em not found in any source")
            continue
        fi

        select_update_version "$_current" _compatible _latest "${_found[@]}"

        if $allow_major; then
            _selected=$_latest
        else
            _selected=$_compatible
        fi

        if [[ $_selected == "$_current" ]]; then
            _all_prerelease=true
            for _candidate in "${_found[@]}"; do
                if is_semver_release "$_candidate"; then
                    _all_prerelease=false
                fi
            done
            if [[ $_latest != "$_current" ]]; then
                _result="$hold_em held back (new major)"
            elif $_all_prerelease; then
                _result="$right_arrow_em prerelease only"
            else
                _result="$check_em already latest"
            fi
            __rows_ref+=("$_label|$_id|$_current|$_selected|$_latest|$_result")
            continue
        fi

        if set_package_version "$_file" "$_section" "$_id" "$_selected"; then
            _result="$up_arrow_em updated"
            [[ $_latest == "$_selected" ]] || _result+=" · $_latest held back"
        else
            _result="$fail_em failed to write"
        fi
        __rows_ref+=("$_label|$_id|$_current|$_selected|$_latest|$_result")
    done
}
