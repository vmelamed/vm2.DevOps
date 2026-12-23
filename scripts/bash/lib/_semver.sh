# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

#===============================================================================================
# This script defines functions and regular expressions for working with semantic versions
# (SemVer 2.0.0) and MinVer tags.
# It includes functions for validating and comparing semantic versions, parsing version
# components.
#===============================================================================================

# Circular include guard
(( ${__VM2_LIB_SEMVER_SH_LOADED:-0} == 1 )) && return 0
declare -ri __VM2_LIB_SEMVER_SH_LOADED=1

# vm2 core lib exit codes
declare -x success
declare -x failure
declare -x positive
declare -x negative
declare -x err_invalid_arguments
declare -x err_argument_type
declare -x err_argument_value
declare -x err_invalid_nameref

# vm2 core lib constants
declare -x prereleaseLabelRex
declare -x minverTagPrefixRex
declare -x minverPrereleaseIdRex
declare -x minverTagPrefixRegex
declare -x minverPrereleaseIdRegex

# vm2 core lib variables
declare -x noise_sink

if [[ ! -v lib_dir || -z "$lib_dir" ]]; then
    lib_dir=$(dirname "$(realpath -e "${BASH_SOURCE[0]}")")
fi

# Regular expressions that test if a string contains a semantic version:
declare -x u_letters_set
declare -x l_letters_set
declare -x letters_set
declare -x nz_digits_set
declare -x digits_set

declare -xr numericIdRex="[${nz_digits_set}][${digits_set}]*|0"
declare -xr alphanumericIdRex="[-${digits_set}${letters_set}]*[-${letters_set}][-${digits_set}${letters_set}]*"
declare -xr digitsRex="[${digits_set}]+"
declare -xr prereleaseIdRex="(${alphanumericIdRex})|(${numericIdRex})"
declare -xr buildIdRex="(${alphanumericIdRex})|(${digitsRex})"

# SemVer 2.0.0 components
declare -xr majorLabelRex="${numericIdRex}"
declare -xr minorLabelRex="${numericIdRex}"
declare -xr patchLabelRex="${numericIdRex}"
declare -xr prereleaseLabelRex="(${prereleaseIdRex})(\\.(${prereleaseIdRex}))*"
declare -xr buildLabelRex="(${buildIdRex})(\\.(${buildIdRex}))*"

declare -xr semverReleaseRex="(${majorLabelRex})\\.(${minorLabelRex})\\.(${patchLabelRex})(\\+(${buildLabelRex}))?"
declare -xr semverPrereleaseRex="(${majorLabelRex})\\.(${minorLabelRex})\\.(${patchLabelRex})(-(${prereleaseLabelRex}))(\\+(${buildLabelRex}))?"
declare -xr semverRex="(${majorLabelRex})\\.(${minorLabelRex})\\.(${patchLabelRex})(-(${prereleaseLabelRex}))?(\\+(${buildLabelRex}))?"

# semverRex components indexes in BASH_REMATCH
declare -xri semver_major=1
declare -xri semver_minor=2
declare -xri semver_patch=3
declare -xri semver_prerelease=5
declare -xri semver_build=14

# Regular expressions that test if a string is exactly a semantic version:
declare -xr semverRegex="^${semverRex}$"
declare -xr semverReleaseRegex="^${semverReleaseRex}$"
declare -xr semverPrereleaseRegex="^${semverPrereleaseRex}$"

declare -xr minverTagPrefixRex="([${letters_set}_]|[${digits_set}${letters_set}_][-${digits_set}${letters_set}._/]*[-${letters_set}_])"
declare -xr minverTagPrefixRegex="^${minverTagPrefixRex}$"

# Regular expressions that test if a string contains a git tag with semantic version and MinVer prefix (e.g. v1.2.3-alpha.3)
declare -xr semverTagRex="${minverTagPrefixRex}${semverRex}"
declare -xr semverTagPrereleaseRex="${minverTagPrefixRex}${semverPrereleaseRex}"
declare -xr semverTagReleaseRex="${minverTagPrefixRex}${semverReleaseRex}"

# Regular expressions that test if a string is a git tag with semantic version (e.g. v1.2.3-alpha.3)
declare -xr semverTagRegex="^${semverTagRex}$"
declare -xr semverTagPrereleaseRegex="^${semverTagPrereleaseRex}$"
declare -xr semverTagReleaseRegex="^${semverTagReleaseRex}$"

#-----------------------------------------------------------------------------------------------
# @description Dumps the SemVer/MinVer regular expression constants to stdout, grouped by
#   category, via `dump_vars`.
#
# @noargs
#
# @stdout Formatted table of the regex constants (see `dump_vars`).
#
# @example
#   print_semver_regexes
#-----------------------------------------------------------------------------------------------
function print_semver_regexes()
{
    local -a dump_regexes=(
        --quiet
        --force
        --header "Semantic Versions"
        semverRegex
        --line
        semverPrereleaseRegex
        semverReleaseRegex
        --header "Semantic Version Components"
        majorLabelRex
        minorLabelRex
        patchLabelRex
        prereleaseLabelRex
        buildLabelRex
        --line
        semverRex
        --line
        semverPrereleaseRex
        semverReleaseRex
        --header "Semantic Version/MinVer Tags"
        semverTagRegex
        semverTagReleaseRegex
        semverTagPrereleaseRegex
        minverTagPrefixRegex
        minverPrereleaseIdRegex
    )

    dump_vars "${dump_regexes[@]}"
}

#-----------------------------------------------------------------------------------------------
# @description Validates the MinVer tag prefix and (optionally) the MinVer prerelease
#   identifier template against their expected regular expressions.
#
# Notes:
#   - Unlike most other `validate_*` functions in this codebase, this one takes plain string
#     values, not nameref-s.
#
# @arg $1 string The MinVer tag prefix (e.g., "v", "ver.", "release-").
# @arg $2 string The MinVer default prerelease identifier template (e.g., "preview.0", as in
#   1.2.3-preview.11). Optional.
#
# @exitcode success=0: Both arguments (or just the prefix, if $2 is omitted) are valid.
#
# @example
#   is_valid_minver_settings "v" "preview.0"
#-----------------------------------------------------------------------------------------------
function is_valid_minver_settings()
{
    (( $# == 1 || $# == 2 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 or 2 arguments (provided $#):" \
                                                                                                                                "  - the SemVer tag prefix used by MinVer" \
                                                                                                                                "  - default prerelease identifier template, optional"
                                                                                                exit_if_has_bugs

    local -i _rc=$success

    [[ $1 =~ $minverTagPrefixRegex ]]                                                           || with_error _rc "$err_argument_value" "Invalid MinVer tag prefix '${1-<missing>}': use letters, digits, '-', '_', '.', or '/', and do not start it with '-', '.', or '/', or end it with a digit, '.', or '/'."
    [[ -z ${2:-} || $2 =~ $minverPrereleaseIdRegex ]]                                           || with_error _rc "$err_argument_value" "Invalid MinVer prerelease identifier template '${2-<missing>}': use dot-separated identifiers of letters, digits, and hyphens, e.g. 'preview.0'."

    return "$_rc"
}

declare -x success
declare -x failure

# RETURN CODES THAT SHOULD NOT BE REUSED FOR OTHER PURPOSES:
declare -x err_invalid_arguments
declare -x err_argument_type
declare -x err_argument_value

# comparison result constants
declare -x rc_equal
declare -x rc_greater_than
declare -x rc_less_than

#-----------------------------------------------------------------------------------------------
# @description Deconstructs a Semantic Versioning 2.0.0 string into its components.
#
# @arg $1 string the Semantic Versioning 2.0.0 string to deconstruct
# @arg $2 nameref the name of a variable to receive the major component of $1
# @arg $3 nameref the name of a variable to receive the minor component of $1 (optional)
# @arg $4 nameref the name of a variable to receive the patch component of $1 (optional)
# @arg $5 nameref the name of a variable to receive the prerelease component of $1 (optional)
# @arg $6 nameref the name of a variable to receive the build component of $1 (optional)
#
# @exitcode success=0: always
#
# @example
#   declare semver="4.2.3-beta.5+2026.12.23-14.00.00"
#   declare -i major
#   declare -i minor
#   declare -i patch
#   declare prerelease
#   declare build
#   deconstruct_semver "$semver" major minor patch prerelease build
#   echo "$major.$minor.$patch-$prerelease+$build"
#-----------------------------------------------------------------------------------------------
function deconstruct_semver()
{
    (( $# > 1 && $# <= 6 ))                                                                     || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 to 6 arguments (provided $#):" \
                                                                                                                                "  - a valid Semantic Versioning 2.0.0 string to extract the version components from" \
                                                                                                                                "  - a string - name of a variable to receive the major component" \
                                                                                                                                "  - a string - name of a variable to receive the minor component (optional)" \
                                                                                                                                "  - a string - name of a variable to receive the patch component (optional)" \
                                                                                                                                "  - a string - name of a variable to receive the prerelease component (optional)" \
                                                                                                                                "  - a string - name of a variable to receive the build component (optional)"
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the name of a variable to receive the major component, to be the name of a variable (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 3, the name of a variable to receive the minor component, to be the name of a variable (provided '${3-<missing>}')."
    [[ ! -v 4 ]] || is_mutable "$4"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 4, the name of a variable to receive the patch component, to be the name of a variable (provided '${4-<missing>}')."
    [[ ! -v 5 ]] || is_mutable "$5"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 5, the name of a variable to receive the prerelease component, to be the name of a variable (provided '${5-<missing>}')."
    [[ ! -v 6 ]] || is_mutable "$6"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 6, the name of a variable to receive the build component, to be the name of a variable (provided '${6-<missing>}')."
    [[ ! -v 1 || $1 =~ $semverRegex ]]                                                          || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the version string, to be a valid Semantic Versioning 2.0.0 string (provided '${1-<missing>}')."
                                                                                                exit_if_has_bugs

                  local -n __major=$2      && __major=${BASH_REMATCH[semver_major]}
    (($# > 2)) && local -n __minor=$3      && __minor=${BASH_REMATCH[semver_minor]}
    (($# > 3)) && local -n __patch=$4      && __patch=${BASH_REMATCH[semver_patch]}
    (($# > 4)) && local -n __prerelease=$5 && __prerelease=${BASH_REMATCH[semver_prerelease]}
    (($# > 5)) && local -n __build=$6      && __build=${BASH_REMATCH[semver_build]}

    return "$success"
}

#-----------------------------------------------------------------------------------------------
# @description Compares two semantic versions according to the Semantic
#   Versioning 2.0.0 specification.
#
# Notes:
#   - Build metadata is ignored in comparisons, per the semver spec.
#
# @arg $1 string The first semantic version to compare.
# @arg $2 string The second semantic version to compare.
#
# @exitcode rc_equal=0: version1 == version2.
# @exitcode rc_greater_than=1: version1 > version2.
# @exitcode rc_less_than=255: version1 < version2.
#
# @example
#   compare_semver "1.2.3" "1.2.4"
#   case $? in
#     "$rc_less_than")     echo "1.2.3 < 1.2.4" ;;
#     "$rc_equal")         echo "equal" ;;
#     "$rc_greater_than")  echo "1.2.3 > 1.2.4" ;;
#     * )                  error $? "Error comparing versions" -sd 3 ;;
#   esac
#-----------------------------------------------------------------------------------------------
function compare_semver()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the first semantic versions to compare" \
                                                                                                                                "  - second semantic versions to compare"
    [[ ! -v 1 || $1 =~ $semverRegex ]]                                                          || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the first (left) semantic version string, to be a valid Semantic Versioning 2.0.0 string (provided '${1-<missing>}')."
    has_bugs || {
        local -i _major1=${BASH_REMATCH[$semver_major]}
        local -i _minor1=${BASH_REMATCH[$semver_minor]}
        local -i _patch1=${BASH_REMATCH[$semver_patch]}
        local _prerelease1=${BASH_REMATCH[$semver_prerelease]#-}
        # local build1=${BASH_REMATCH[semver_build]#-} does not participate in comparison by spec
    }

    [[ ! -v 2 || $2 =~ $semverRegex ]]                                                          || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 2, the second (right) semantic version string, to be a valid Semantic Versioning 2.0.0 string (provided '${2-<missing>}')."
    has_bugs || {
        local -i _major2=${BASH_REMATCH[$semver_major]}
        local -i _minor2=${BASH_REMATCH[$semver_minor]}
        local -i _patch2=${BASH_REMATCH[$semver_patch]}
        local _prerelease2=${BASH_REMATCH[$semver_prerelease]#-}
        # local build2=${BASH_REMATCH[semver_build]#-} does not participate in comparison by spec
    }
                                                                                                exit_if_has_bugs

    if (( _major1 != _major2 )); then
        if (( _major1 > _major2 )); then
            return "$rc_greater_than"
        else
            return "$rc_less_than"
        fi
    elif (( _minor1 != _minor2 )); then
        if (( _minor1 > _minor2 )); then
            return "$rc_greater_than"
        else
            return "$rc_less_than"
        fi
    elif (( _patch1 != _patch2 )); then
        if (( _patch1 > _patch2 )); then
            return "$rc_greater_than"
        else
            return "$rc_less_than"
        fi
    elif [[ -z "$_prerelease1" && -n "$_prerelease2" ]]; then
        return "$rc_greater_than"
    elif [[ -n "$_prerelease1" && -z "$_prerelease2" ]]; then
        return "$rc_less_than"
    elif [[ -z "$_prerelease1" && -z "$_prerelease2" ]]; then
        return "$rc_equal"
    fi

    local -a _pre1 _pre2

    IFS='.' read -r -a _pre1 <<< "$_prerelease1"
    IFS='.' read -r -a _pre2 <<< "$_prerelease2"

    local _len1=${#_pre1[@]}
    local _len2=${#_pre2[@]}
    local -i _min_len=$(( _len1 < _len2 ? _len1 : _len2 ))
    local -i _seg_index

    for (( _seg_index=0; _seg_index < _min_len; _seg_index++ )); do
        local _p1=${_pre1[_seg_index]}
        local _p2=${_pre2[_seg_index]}
        if is_natural "$_p1"; then
            if is_natural "$_p2"; then
                local -i _n1=$_p1 _n2=$_p2
                if (( _n1 != _n2 )); then
                    if (( _n1 > _n2 )); then
                        trace "Version '$1' is greater than '$2' because its prerelease identifier ($_n1) is greater than prerelease identifier of '$2' ($_n2)."
                        return "$rc_greater_than"
                    else
                        trace "Version '$1' is less than '$2' because its prerelease identifier ($_n1) is less than prerelease identifier of '$2' ($_n2)."
                        return "$rc_less_than"
                    fi
                fi
            else
                trace "Version '$1' is less than '$2' because its prerelease identifier ($_p1) is less than prerelease identifier of '$2' ($_p2)."
                return "$rc_less_than"
            fi
        else
            if is_natural "$_p2"; then
                trace "Version '$1' is greater than '$2' because its prerelease identifier ($_p1) is greater than prerelease identifier of '$2' ($_p2)."
                return "$rc_greater_than"
            fi
        fi
        if [[ "$_p1" != "$_p2" ]]; then
            if [[ "$_p1" > "$_p2" ]]; then
                trace "Version '$1' is greater than '$2' because its prerelease identifier ($_p1) is greater than prerelease identifier of '$2' ($_p2)."
                return "$rc_greater_than"
            else
                trace "Version '$1' is less than '$2' because its prerelease identifier ($_p1) is less than prerelease identifier of '$2' ($_p2)."
                return "$rc_less_than"
            fi
        fi
    done

    if (( _len1 != _len2 )); then
        if (( _len1 > _len2 )); then
            trace "Version '$1' is greater than '$2' because it has more prerelease identifiers ($_len1 vs $_len2)."
            return "$rc_greater_than"
        else
            trace "Version '$1' is less than '$2' because it has fewer prerelease identifiers ($_len1 vs $_len2)."
            return "$rc_less_than"
        fi
    fi

    trace "Version '$1' is equal to '$2' because all components are equal."
    return "$rc_equal"
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether two semantic versions are equal.
#
# @arg $1 string The first semantic version string.
# @arg $2 string The second semantic version string.
#
# @exitcode positive=0: version1 == version2.
# @exitcode negative=1: version1 != version2.
# @exitcode err_argument_value=4: propagated from `compare_semver()` if either argument is not
#   a valid Semantic Versioning 2.0.0 string.
#
# @example
#   if semver_eq "1.2.3" "1.2.3"; then echo "Versions are equal"; fi
#-----------------------------------------------------------------------------------------------
function semver_eq()
{
    local -i _rc="$success"

    compare_semver "$@" || _rc=$?

    if (( _rc == rc_equal )); then
        return "$positive"
    elif (( _rc == rc_greater_than || _rc == rc_less_than )); then
        return "$negative"
    else
        return "$_rc"
    fi
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the first semantic version is greater than the second.
#
# @arg $1 string The first semantic version string.
# @arg $2 string The second semantic version string.
#
# @exitcode positive=0: version1 > version2.
# @exitcode negative=1: version1 <= version2.
# @exitcode err_argument_value=4: propagated from `compare_semver()` if either argument is not
#   a valid Semantic Versioning 2.0.0 string.
#
# @example
#   if semver_gt "1.2.3" "1.2.2"; then echo "Version 1 is greater"; fi
#-----------------------------------------------------------------------------------------------
function semver_gt()
{
    local -i _rc="$success"

    compare_semver "$@" || _rc=$?

    if (( _rc == rc_greater_than )); then
        return "$positive"
    elif (( _rc == rc_equal || _rc == rc_less_than )); then
        return "$negative"
    else
        return "$_rc"
    fi
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the first semantic version is greater than or equal to the
#   second.
#
# @arg $1 string The first semantic version string.
# @arg $2 string The second semantic version string.
#
# @exitcode positive=0: version1 >= version2.
# @exitcode negative=1: version1 < version2.
# @exitcode err_argument_value=4: propagated from `compare_semver()` if either argument is not
#   a valid Semantic Versioning 2.0.0 string.
#
# @example
#   if semver_gte "1.2.3" "1.2.2"; then echo "Version 1 is greater or equal"; fi
#-----------------------------------------------------------------------------------------------
function semver_gte()
{
    local -i _rc="$success"

    compare_semver "$@" || _rc=$?

    if (( _rc == rc_equal || _rc == rc_greater_than )); then
        return "$positive"
    elif (( _rc == rc_less_than )); then
        return "$negative"
    else
        return "$_rc"
    fi
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the first semantic version is less than the second.
#
# @arg $1 string The first semantic version string.
# @arg $2 string The second semantic version string.
#
# @exitcode positive=0: version1 < version2.
# @exitcode negative=1: version1 >= version2.
# @exitcode err_argument_value=4: propagated from `compare_semver()` if either argument is not
#   a valid Semantic Versioning 2.0.0 string.
#
# @example
#   if semver_lt "1.2.3" "1.2.4"; then echo "Version 1 is less"; fi
#-----------------------------------------------------------------------------------------------
function semver_lt()
{
    local -i _rc="$success"

    compare_semver "$@" || _rc=$?

    if (( _rc == rc_less_than )); then
        return "$positive"
    elif (( _rc == rc_equal || _rc == rc_greater_than )); then
        return "$negative"
    else
        return "$_rc"
    fi
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the first semantic version is less than or equal to the second.
#
# @arg $1 string The first semantic version string.
# @arg $2 string The second semantic version string.
#
# @exitcode positive=0: version1 <= version2.
# @exitcode negative=1: version1 > version2.
# @exitcode err_argument_value=4: propagated from `compare_semver()` if either argument is not
#   a valid Semantic Versioning 2.0.0 string.
#
# @example
#   if semver_lte "1.2.3" "1.2.4"; then echo "Version 1 is less or equal"; fi
#-----------------------------------------------------------------------------------------------
function semver_lte()
{
    local -i _rc="$success"

    compare_semver "$@" || _rc=$?

    if (( _rc == rc_equal || _rc == rc_less_than )); then
        return "$positive"
    elif (( _rc == rc_greater_than )); then
        return "$negative"
    else
        return "$_rc"
    fi
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether a candidate version is compatible with a base version: the caret range '^<base>' of npm
#   and Cargo, which applies SemVer 2.0.0 §4 and §8 (anything may change in 0.y.z; a new major version may break the
#   API). The candidate must not be lower than the base, and it must keep the base's leftmost non-zero component:
#     ^1.2.3 := >=1.2.3 <2.0.0
#     ^0.2.3 := >=0.2.3 <0.3.0
#     ^0.0.3 := >=0.0.3 <0.0.4
#
# Notes:
#   - Precedence decides "not lower", so a prerelease candidate of a higher version is compatible
#     (^1.2.3 accepts 1.5.0-rc.1). Filter the candidates with `is_semver_release` when prereleases are not wanted.
#   - Both arguments are a caller's contract: an invalid version is a bug, not an answer.
#
# @arg $1 string The base version, e.g. the version in use.
# @arg $2 string The candidate version.
#
# @exitcode positive=0: the candidate is compatible with the base.
# @exitcode negative=1: it is not.
#
# @example
#   is_semver_compatible 10.0.5 10.0.15     # yes
#   is_semver_compatible 10.0.5 11.0.1      # no: a new major version
#   is_semver_compatible 0.15.2 0.16.0      # no: a new minor version of a 0.x package
#-----------------------------------------------------------------------------------------------
function is_semver_compatible()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the base version" \
                                                                                                                                "  - the candidate version"
    [[ ! -v 1 || $1 =~ $semverRegex ]]                                                          || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the base version, to be a valid Semantic Versioning 2.0.0 string (provided '${1-<missing>}')."
    [[ ! -v 2 || $2 =~ $semverRegex ]]                                                          || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 2, the candidate version, to be a valid Semantic Versioning 2.0.0 string (provided '${2-<missing>}')."
                                                                                                exit_if_has_bugs

    local -i _major _minor _patch _c_major _c_minor _c_patch
    deconstruct_semver "$1" _major _minor _patch
    deconstruct_semver "$2" _c_major _c_minor _c_patch

    if (( _major > 0 )); then
        (( _c_major == _major ))                                                                || return "$negative"
    elif (( _minor > 0 )); then
        (( _c_major == 0 && _c_minor == _minor ))                                               || return "$negative"
    else
        (( _c_major == 0 && _c_minor == 0 && _c_patch == _patch ))                              || return "$negative"
    fi

    semver_gte "$2" "$1"
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the argument is a valid semantic version (SemVer 2.0.0 format).
#
# Notes:
#   - On success, `BASH_REMATCH` holds the captured groups. Index into it with
#     `$semver_major`, `$semver_minor`, `$semver_patch`, `$semver_prerelease`, and
#     `$semver_build`.
#
# @arg $1 string The string to test.
#
# @exitcode positive=0: A valid semver.
# @exitcode negative=1: Not a valid semver.
#
# @example
#   if is_semver "$version"; then
#     major=${BASH_REMATCH[$semver_major]}
#     minor=${BASH_REMATCH[$semver_minor]}
#   fi
#-----------------------------------------------------------------------------------------------
function is_semver()
{
    __test_with_regex "$@" "$semverRegex"
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the argument is a valid semver tag (with the configured MinVer
#   prefix).
#
# Notes:
#   - On success, `BASH_REMATCH` holds the captured groups.
#   - `$semverTagRegex` is set once at file-load time from the fixed placeholder pattern
#     `$minverTagPrefixRex`.
#
# @arg $1 string The git tag string to test.
#
# @exitcode positive=0: A valid semver tag.
# @exitcode negative=1: Not a valid semver tag.
#
# @example
#   is_valid_minver_settings "v"
#   if is_semver_tag "v1.2.3"; then echo "Valid tag"; fi
#-----------------------------------------------------------------------------------------------
function is_semver_tag()
{
    __test_with_regex "$@" "$semverTagRegex"
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the argument is a valid semver prerelease version.
#
# Notes:
#   - On success, `BASH_REMATCH` holds the captured groups.
#
# @arg $1 string The string to test.
#
# @exitcode positive=0: A valid semver prerelease.
# @exitcode negative=1: Not a valid semver prerelease.
#
# @example
#   if is_semver_prerelease "1.2.3-alpha.1"; then echo "Valid prerelease"; fi
#-----------------------------------------------------------------------------------------------
function is_semver_prerelease()
{
    __test_with_regex "$@" "$semverPrereleaseRegex"
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the argument is a valid semver prerelease tag (with the
#   configured MinVer prefix).
#
# Notes:
#   - On success, `BASH_REMATCH` holds the captured groups.
#   - `$semverTagPrereleaseRegex` is set once at file-load time from the fixed placeholder
#     pattern `$minverTagPrefixRex`.
#
# @arg $1 string The git tag string to test.
#
# @exitcode positive=0: A valid semver prerelease tag.
# @exitcode negative=1: Not a valid semver prerelease tag.
#
# @example
#   is_valid_minver_settings "v"
#   if is_semver_prerelease_tag "v1.2.3-beta.2"; then echo "Valid prerelease tag"; fi
#-----------------------------------------------------------------------------------------------
function is_semver_prerelease_tag()
{
    __test_with_regex "$@" "$semverTagPrereleaseRegex"
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the argument is a valid semver release version (without a
#   prerelease identifier).
#
# Notes:
#   - On success, `BASH_REMATCH` holds the captured groups.
#
# @arg $1 string The string to test.
#
# @exitcode positive=0: A valid semver release version.
# @exitcode negative=1: Not a valid semver release version.
#
# @example
#   if is_semver_release "1.2.3"; then echo "Valid release version"; fi
#-----------------------------------------------------------------------------------------------
function is_semver_release()
{
    __test_with_regex "$@" "$semverReleaseRegex"
}

#-----------------------------------------------------------------------------------------------
# @description Tests whether the argument is a valid semver release tag (with the configured
#   MinVer prefix, no prerelease identifier).
#
# Notes:
#   - On success, `BASH_REMATCH` holds the captured groups.
#   - `$semverTagReleaseRegex` is set once at file-load time from the fixed placeholder
#     pattern `$minverTagPrefixRex`.
#
# @arg $1 string The git tag string to test.
#
# @exitcode positive=0: A valid semver release tag.
# @exitcode negative=1: Not a valid semver release tag.
#
# @example
#   is_valid_minver_settings "v"
#   if is_semver_release_tag "v1.2.3"; then echo "Valid release tag"; fi
#-----------------------------------------------------------------------------------------------
function is_semver_release_tag()
{
    __test_with_regex "$@" "$semverTagReleaseRegex"
}
