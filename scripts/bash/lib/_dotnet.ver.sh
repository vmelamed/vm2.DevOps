# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

# Circular include guard
(( ${__VM2_LIB_DOTNET_VER_SH_LOADED:-0} == 1 )) && return 0
declare -ri __VM2_LIB_DOTNET_VER_SH_LOADED=1


declare -x script_dir
declare -x lib_dir
declare -x noise_sink

# vm2 core lib exit codes
declare -x success
declare -x failure
declare -x positive
declare -x negative
declare -x err_invalid_arguments
declare -x err_argument_type
declare -x err_argument_value
declare -x err_invalid_nameref
declare -x err_not_found
declare -x err_not_file
declare -x err_not_directory
declare -x err_tool_error
declare -x err_invalid_semver
declare -x err_invalid_tfm
declare -x err_invalid_path
declare -x err_io_error
declare -x err_unexpected_error
declare -x err_invalid_json

# vm2 core lib constants
declare -x vm2_sot_repo_name
declare -x default_sot
declare -x semverReleaseRex
declare -x tfmRegex
declare -x tfm_ver_major
declare -x tfm_ver_minor

# vm2 core lib variables
declare -x noise_sink

# vm2 core lib constants defined here
declare -xr dotnet_releases_index_url="https://builds.dotnet.microsoft.com/dotnet/release-metadata/releases-index.json"

declare -xra dotnet_releases_index_fields=(
    'channel-version'
    'latest-release'
    'latest-release-date'
    'latest-runtime'
    'latest-sdk'
    'security'
    'release-type'
    'support-phase'
    'eol-date'
    'releases.json'
)
declare -x dotnet_releases_index_fields_str
dotnet_releases_index_fields_str=$(IFS=,; echo "${dotnet_releases_index_fields[*]}")
readonly dotnet_releases_index_fields_str

#-----------------------------------------------------------------------------------------------
# @description Queries the file 'Directory.Build.props' for the .NET Target Framework Moniker
#   (TFM, e.g. 'net10.0') that this repository is built for.
#
# @arg $1 string path to the repository's working tree root where the file 'Directory.Build.props'
#   is expected to be found
# @arg $2 string nameref the name of a variable for the TFM that the specified repository is
#   built for (e.g. 'net10.0')
#
# @exitcode err_not_file=16 the file Directory.Build.props does not exist in $1 or is empty
# @exitcode err_not_found=9 the .NET SDK TFM (the XML element &lt;TargetFramework&gt;) was not
#   found in the Directory.Build.props file
# @exitcode err_invalid_tfm=72 the value found in 'Directory.Build.props' is not a valid
#   TFM
#
# @example
#   declare _tfm
#   get_repo_tfm "$VM2_REPOS/vm2.Ulid" _tfm
#   echo "vm2.Ulid targets the .NET TFM $_tfm"     # e.g. net10.0
#-----------------------------------------------------------------------------------------------
function get_repo_tfm()
{
    local -gA _repos_tfms

    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the resolved absolute path to the root of the repository working tree (use 'resolve_repo_root()')" \
                                                                                                                                "  - the name of a variable for the current .NET TFM that the specified repository is built with"
    [[ ! -v 1 || -n $1 ]]                                                                       || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the resolved absolute path to the root of the repository working tree, to be a path to a directory resolved by 'resolve_repo_root()' (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the name of a variable for the current .NET TFM, to be the name of a writable variable."
                                                                                                exit_if_has_bugs

    local _repo_root=$1
    local -n __tfm=$2

    [[ ! -v _repos_tfms[$_repo_root] ]] ||  {
                                                # if cached - return it
                                                __tfm=${_repos_tfms[$_repo_root]}
                                                return "$success"
                                            }

    local _dir_build_props=$_repo_root/Directory.Build.props
    local -i _rc=$success

                        [[ -s $_dir_build_props ]]                                              || with_error _rc "$err_not_file" "Could not find a non-empty file 'Directory.Build.props' in the provided directory '$1'."
    ((_rc!=success)) || get_xml_value "$_dir_build_props" '.. | select(has("TargetFramework")) | .TargetFramework' "${!__tfm}" \
                                                                                                || with_error _rc "$err_tool_error" "Could not obtain the Target Framework Moniker from the file 'Directory.Build.props'."
    ((_rc!=success)) || [[ -n $__tfm ]]                                                         || with_error _rc "$err_not_found"
    ((_rc!=success)) || is_valid_tfm "$__tfm"                                                   || with_error _rc "$err_invalid_tfm"
    ((_rc!=success)) || _repos_tfms[$_repo_root]=$__tfm     # cache it

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Converts a TFM (target framework moniker, e.g. 'net10.0') into a channel version
#   (e.g. '10.0')
#
# @arg $1 string the TFM (target framework moniker, e.g. 'net10.0')
# @arg $2 string nameref the name of a variable for the channel version in channel-version
#   format ('10.0')
#
# @example
#   declare _channel_ver
#   tfm_to_channel_version "net10.0" _channel_ver
#   echo "The channel version is $_channel_ver"
#-----------------------------------------------------------------------------------------------
function tfm_to_channel_version()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the target framework moniker (TFM) to convert" \
                                                                                                                                "  - the name of a variable for the TFM"
    [[ ! -v 1 ]] || is_tfm "$1"                                                                 || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the target framework moniker (TFM), to be valid (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the channel version, to be the name of a writable variable."
                                                                                                exit_if_has_bugs

    local _tfm=$1
    local -n __channel_ver=$2

    [[ $_tfm =~ $tfmRegex ]]
    __channel_ver="${BASH_REMATCH[$tfm_ver_major]}.${BASH_REMATCH[$tfm_ver_minor]}"
}

#-----------------------------------------------------------------------------------------------
# @description Queries the file 'global.json' for the current version of the .NET SDK that this
#   repository is built with.
#
# @arg $1 string path to the repository's working tree root where the file 'global.json' is
#   expected to be found
# @arg $2 string nameref the name of a variable for the current version of the .NET SDK that the
#   specified repository is built with
#
# @exitcode err_not_file=16 the file global.json does not exist in $1 or is empty
# @exitcode err_not_found=9 the .NET SDK version string was not found in the global.json file
# @exitcode err_invalid_semver=71 the .NET SDK value found in 'global.json' is not a valid SemVer
#
# @example
#   declare _dotnet_sdk_version
#   get_repo_sdk_version "$VM2_REPOS/vm2.Ulid" _dotnet_sdk_version
#   echo "vm2.Ulid is built with .NET SDK version $_dotnet_sdk_version"
#-----------------------------------------------------------------------------------------------
function get_repo_sdk_version()
{
    local -gA _repos_sdk_vers

    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the resolved absolute path to the root of the repository working tree (use 'resolve_repo_root()')" \
                                                                                                                                "  - the name of a variable for the current version of the .NET SDK that the specified repository is built with"
    [[ ! -v 1 || -d $1 ]]                                                                       || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the resolved absolute path to the root of the repository working tree, to be a path to a directory resolved by 'resolve_repo_root()' (provided '${1-<missing>}')."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the name of a variable for the current version of the .NET SDK, to be the name of a writable variable."
                                                                                                exit_if_has_bugs

    local _repo_root=$1
    local -n __dotnet_sdk=$2

    [[ ! -v _repos_sdk_vers[$_repo_root] ]] ||  {
                                                    # if cached already
                                                    __dotnet_sdk=${_repos_sdk_vers[$_repo_root]}
                                                    return "$success"
                                                }

    local _global_json=$_repo_root/global.json
    local -i _rc=$success

                        [[ -s $_global_json ]]                                                  || with_error _rc "$err_not_file"       "Could not find a non-empty file 'global.json' in the provided directory '${1-<missing>}'."
    ((_rc!=success)) || jq '.' "$_global_json" &>"$noise_sink"                                  || with_error _rc "$err_invalid_json"   "Invalid global.json '$_global_json'. Note: it must be strict JSON (no comments, no trailing commas) despite the fact that Microsoft allows them in 'global.json'."
    ((_rc!=success)) || __dotnet_sdk=$(jq -r '.sdk.version' "$_global_json" 2>"$noise_sink")    || with_error _rc "$err_not_found"      "Failed to query the file 'global.json' for the .NET SDK version that the projects in the repository in '${1-<missing>}' are built with."
    ((_rc!=success)) || is_sdk_version "$__dotnet_sdk"                                          || with_error _rc "$err_invalid_semver" "Failed to get a valid .NET SDK release version that the projects in the repository '${1-<missing>}' are built with (got '$__dotnet_sdk')."
    ((_rc!=success)) || _repos_sdk_vers[$_repo_root]=$__dotnet_sdk  # cache it
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Returns the .NET TFM of the source of truth (SoT): the <TargetFramework> in the
#   'Directory.Build.props' of the SoT shared content directory. Reads the file once per process
#   and caches the TFM. Use 'tfm_to_channel_version()' for its channel.
#
# @arg $1 string path to the parent directory of all vm2 repositories (see 'resolve_vm2_repos()')
# @arg $2 string nameref the name of a variable for the SoT's TFM
# @arg $3 string optional name of the SoT template directory. Default: $default_sot
#   ('AddNewPackage')
#
# @exitcode the error codes of 'get_repo_tfm()'
#
# @example
#   declare sot_tfm
#   get_sot_tfm "$VM2_REPOS" sot_tfm                     # e.g. net10.0
#-----------------------------------------------------------------------------------------------
function get_sot_tfm()
{
    (( $# == 2 || $# == 3 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 or 3 arguments (provided $#):" \
                                                                                                                                "  - the path to the parent directory of the vm2 repositories (use resolve_vm2_repos function, usually \$VM2_REPOS)" \
                                                                                                                                "  - the name of a variable for the current .NET TFM in the source of truth repository" \
                                                                                                                                "  - the name of the source of truth template directory. Optional, default '$default_sot'"
    [[ ! -v 1 || -d "$1" ]]                                                                     || bug "$err_invalid_path"      "${FUNCNAME[0]}() requires argument 1, the path to the parent directory of the vm2 repositories, to be a valid, existing path to a directory (provided '${1-<missing>}'). Use the function resolve_vm2_repos()."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the name of a variable for .NET TFM, to be the name of a writable variable."
    [[ ! -v 3 ]] || is_path "$3"                                                                || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 3, if present - the name of the source of truth template directory, to be a valid path (provided '${3-<missing>}')"
                                                                                                exit_if_has_bugs

    local _vm2_repos="$1"
    declare -n __sot_dotnet_tfm=$2
    local _sot=${3:-$default_sot}

    local _sot_path
    local -i _rc=$success

                        get_vm2_sot_path "$_vm2_repos" _sot_path "$_sot"                        || _rc=$?
    ((_rc!=success)) || get_repo_tfm "$_sot_path" "${!__sot_dotnet_tfm}"                        || _rc=$?
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Returns the .NET SDK version of the source of truth (SoT): the version in the
#   'global.json' of the SoT shared content directory. Reads the file once per process and
#   caches the version.
#
# @arg $1 string path to the parent directory of all vm2 repositories (see 'resolve_vm2_repos()')
# @arg $2 string nameref the name of a variable for the SoT's .NET SDK version
# @arg $3 string optional name of the SoT template directory. Default: 'AddNewPackage'
#
# @exitcode the error codes of 'get_repo_sdk_version()'
#
# @example
#   declare sot_sdk
#   get_sot_sdk_version "$VM2_REPOS" sot_sdk                 # e.g. 10.0.404
#-----------------------------------------------------------------------------------------------
function get_sot_sdk_version()
{
    (( $# == 2 || $# == 3 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 or 3 arguments (provided $#):" \
                                                                                                                                "  - the path to the parent directory of the vm2 repositories (use resolve_vm2_repos function, usually \$VM2_REPOS)" \
                                                                                                                                "  - the name of a variable for the current version of the .NET SDK in the source of truth repository" \
                                                                                                                                "  - the name of the source of truth template directory. Optional, default '$default_sot'"
    [[ ! -v 1 || -d "$1" ]]                                                                     || bug "$err_invalid_path"      "${FUNCNAME[0]}() requires argument 1, the path to the parent directory of the vm2 repositories, to be a valid, existing path to a directory  (provided '${1-<missing>}'). Use the function resolve_vm2_repos()."
    [[ ! -v 2 ]] || is_mutable "$2"                                                             || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the name of a variable for the current version of the .NET SDK, to be the name of a writable variable."
    [[ ! -v 3 ]] || is_path "$3"                                                                || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 3, if present - the name of the source of truth template directory, to be a valid path (provided '${3-<missing>}')"
                                                                                                exit_if_has_bugs

    local _vm2_repos="$1"
    declare -n __sot_dotnet_sdk=$2
    local _sot=${3:-$default_sot}

    local _sot_path
    local -i _rc=$success

                        get_vm2_sot_path "$_vm2_repos" _sot_path "$_sot"                        || _rc=$?
    ((_rc!=success)) || get_repo_sdk_version "$_sot_path" "${!__sot_dotnet_sdk}"                || _rc=$?
    return "$_rc"
}

declare _releases_index=''

#-----------------------------------------------------------------------------------------------
# @description Downloads Microsoft's .NET release index ('$dotnet_releases_index_url') once per
#   process, and returns its 'releases-index' array (all channels) as JSON. Internal: use
#   'get_active_channels_field()'.
#
# @arg $1 string nameref the name of a variable for the JSON of the channels
#
# @exitcode err_tool_error=66 the index could not be downloaded or queried
#-----------------------------------------------------------------------------------------------
function __get_dotnet_releases_index()
{
    (( $# == 1 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#) - the name of a writable variable for the JSON index of active .NET releases metadata."
    [[ ! -v 1 ]] || is_mutable "$1"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 1, the name of a variable for the JSON index of active .NET releases metadata, to be the name of a writable variable."
                                                                                                exit_if_has_bugs

    local -n __releases_index=$1
    local -i _rc=$success

    [[ -z $_releases_index ]]                                                                   ||  {
                                                                                                        __releases_index=$_releases_index
                                                                                                        return "$_rc"
                                                                                                    }

    local _resp
                        _resp=$(curl -fsSL "$dotnet_releases_index_url")                        || with_error _rc "$err_tool_error" "Failed to download the .NET release index '$dotnet_releases_index_url'."
    ((_rc!=success)) || _releases_index=$(jq '."releases-index"' 2>"$noise_sink" <<< "$_resp")  || with_error _rc "$err_tool_error" "Failed to query the .NET release index '$dotnet_releases_index_url'."
    ((_rc!=success)) || __releases_index=$_releases_index
    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Returns one field of every active .NET channel, from Microsoft's release index,
#   newest channel first.
#
# Notes:
#   - Needs the network; the index is downloaded once per process (see
#     '__get_dotnet_releases_index()').
#
# @arg $1 string the field: 'channel-version' (e.g. 10.0), 'latest-release', 'latest-runtime',
#   'latest-sdk' (e.g. 10.0.404), etc. one of $dotnet_releases_index_fields, the latest of each
#   in its channel
# @arg $2 string nameref the name of an indexed array for the values
# @arg $3 string the field to filter on (optional): 'channel-version', or 'latest-release'
#   (one of $dotnet_releases_index_fields)
# @arg $4 string the value to filter on (optional): e.g. '10.0.16' for release, or '10.0' for 'channel'
#
# @exitcode err_tool_error=66 the release index could not be downloaded or queried
#
# @example
#   declare -a latest_sdks=()
#   get_active_channels_field 'latest-sdk' latest_sdks 'channel-version' '10.0' # e.g. (10.0.404)
#-----------------------------------------------------------------------------------------------
function get_active_channels_field()
{
    (( $# == 2 || $# == 4 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 or 4 arguments (provided $#):" \
                                                                                                                                "  - the name of a field to fetch from each active channel. Must be one of $dotnet_releases_index_fields_str" \
                                                                                                                                "  - the name of array variable for the fields' values" \
                                                                                                                                "  - the name of a field to filter on (optional). Must be one of $dotnet_releases_index_fields_str" \
                                                                                                                                "  - the value of the field to filter on (optional)"
    [[ ! -v 1 ]] || is_in "$1" "${dotnet_releases_index_fields[@]}"                             || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, the field to fetch from each active channel, to be one of $dotnet_releases_index_fields_str (provided '$1')."
    [[ ! -v 2 ]] || is_indexed_array "$2"                                                       || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the array for the latest release fields per channel, to be a name of array variable."
    [[ ! -v 3 ]] || is_in "$3" "${dotnet_releases_index_fields[@]}"                             || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 3, the field to filter each active channel, if provided, to be one of $dotnet_releases_index_fields_str (provided '$3')."
    [[ ! -v 4 ]] || [[ -n "$4" ]]                                                               || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 4, the value of the field to filter each active channel, if provided, to be non-empty string."
                                                                                                exit_if_has_bugs

    local _field_name=$1
    local -n __array=$2
    local _filter_field=${3-}
    local _filter_value=${4-}
    local _text
    local -i _rc=$success
    local _jq_query

                        __array=()
                        __get_dotnet_releases_index _text                                       || _rc=$?
                        # shellcheck disable=SC2016 # Info: Expressions don't expand in single quotes, use double quotes for that.
    ((_rc!=success)) || if [[ -n $_filter_field && -n $_filter_value ]]; then
                            _jq_query='.[] | select (."support-phase" == "active" and (.[$f] | tostring) == $v) | .[$n]'
                        else
                            _jq_query='.[] | select (."support-phase" == "active") | .[$n]'
                        fi
    ((_rc!=success)) || _text=$(jq -r \
                                    --arg f "$_filter_field" \
                                    --arg v "$_filter_value" \
                                    --arg n "$_field_name" \
                                    "$_jq_query" \
                                    <<< "$_text" \
                                    2>"$noise_sink")                                            || with_error _rc "$err_tool_error" "Failed to query the .NET release index '$dotnet_releases_index_url'."
    ((_rc!=success)) || [[ -z $_text ]] || readarray -t "${!__array}" <<< "$_text"              || with_error _rc "$err_io_error" "Failed to read the array of latest releases."
    return "$_rc"
}

declare -a __installed_runtimes=()
declare -a __installed_sdks=()

#-----------------------------------------------------------------------------------------------
# @description Returns the stable versions of the .NET SDKs or runtimes installed locally, from
#   'dotnet --list-sdks' or 'dotnet --list-runtimes', newest first. Prereleases are stripped.
#
# @arg $1 string what to list: 'sdk' or 'runtime'
# @arg $2 string nameref the name of an indexed array for the versions
#
# @exitcode err_tool_error=66 'dotnet' failed
#
# @example
#   declare -a sdks=()
#   get_dotnet_installed 'sdk' sdks                                   # e.g. (10.0.404 10.0.402)
#-----------------------------------------------------------------------------------------------
function get_dotnet_installed()
{
    (( $# == 2 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 2 arguments (provided $#):" \
                                                                                                                                "  - the name of a field to fetch from each active channel. Must be one of 'runtime', 'sdk'" \
                                                                                                                                "  - the name of array variable for the fields' values."
    [[ ! -v 1 ]] || is_in "$1" 'runtime' 'sdk'                                                  || bug "$err_argument_value"    "${FUNCNAME[0]}() requires argument 1, what to list, to be one of 'runtime', 'sdk'"
    [[ ! -v 2 ]] || is_indexed_array "$2"                                                       || bug "$err_invalid_nameref"   "${FUNCNAME[0]}() requires argument 2, the indexed array for the versions, to be the name of an indexed array variable."
                                                                                                exit_if_has_bugs

    local _field_name=$1
    # shellcheck disable=SC2178 # Warning: Variable was used as an array but is now assigned a string.
    local -n __array=$2
    __array=()
    local -n __cached
    local _text
    local -i _rc=$success
    local _option

    case "$_field_name" in
        'runtime' )
            is_empty_array __installed_runtimes || { __array=("${__installed_runtimes[@]}"); return "$_rc"; }
            __cached=__installed_runtimes
            _option='--list-runtimes'
            ;;
        'sdk'     )
            is_empty_array __installed_sdks     || { __array=("${__installed_sdks[@]}");     return "$_rc"; }
            __cached=__installed_sdks
            _option='--list-sdks'
            ;;
        * ) exit_with_bug "$err_unexpected_error" ;;
    esac

                        # run 'dotnet --list-${_field_name}.
                        _text=$(dotnet "$_option" 2>"$noise_sink")                              || with_error _rc "$err_tool_error" "Failed to run 'dotnet $_option'."

                        # filter out the ASP.NET entries and prereleases:
    ((_rc!=success)) || _text=$(sed -nE "s/^(Microsoft\.NETCore\.App )?($semverReleaseRex) \[.*$/\2/p" <<< "$_text" | sort -Vr) \
                                                                                                || with_error _rc "$err_tool_error" "Failed to extract release ${_field_name} versions."
    ((_rc!=success)) || [[ -z $_text ]] || readarray -t "${!__array}" <<< "$_text"              || with_error _rc "$err_io_error" "Failed to read the array of latest release ${_field_name} versions."
    ((_rc!=success)) || __cached=("${__array[@]}")
    return "$_rc"
}
