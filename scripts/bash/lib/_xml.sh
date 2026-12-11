# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

#===============================================================================================
# This script defines generic functions for reading values out of XML documents (e.g. .csproj,
# .props, NuGet.config files) via `yq`'s XML support. It knows nothing about dotnet, MSBuild,
# or any other specific XML dialect -- callers supply the file and the query.
#===============================================================================================

# Circular include guard
(( ${__VM2_LIB_XML_SH_LOADED:-0} == 1 )) && return 0
declare -ri __VM2_LIB_XML_SH_LOADED=1

# vm2 core lib exit codes
declare -x success
declare -x err_not_found
declare -x err_invalid_arguments
declare -x err_argument_value
declare -x err_invalid_nameref
declare -x err_tool_error

# vm2 core lib variables
declare -x noise_sink

#-----------------------------------------------------------------------------------------------
# @description Reads a single value out of an XML file via `yq`'s XML support, addressed by
#   element path or attribute, e.g. '.Project.PropertyGroup.IncludeSymbols' for an element, or
#   '.Project.ItemGroup.PackageReference.+@Version' for an attribute.
#
# Notes:
#   - This is a literal, single-file read via `yq -p=xml`: it does not resolve values that a
#     real XML-aware build tool would pull in from elsewhere (e.g. a dotnet project's
#     `Directory.Build.props`), and it does not evaluate any conditions the document's own
#     tooling might apply (e.g. MSBuild `Condition="..."` attributes). For a dotnet project's
#     effective, fully-resolved property value, use `get_msbuild_property()` in `_dotnet.sh`
#     instead.
#   - A query that matches nothing in the document is not an error: `$3` is set to an empty
#     string and the function still returns `$success`.
#   - A query that matches more than one value (e.g. a path like
#     '.. | select(has("SomeElement")) | .SomeElement', used specifically to be robust against
#     sibling elements of the same name, such as a project with more than one `PropertyGroup`)
#     yields one line per match, in document order; `$3` receives only the *last* line, on the
#     theory that a later declaration is the one meant to take effect -- the same convention
#     most XML-consuming tools (including MSBuild itself) use for repeated/overriding elements.
#
# @arg $1 string _xml_file - path to an existing, non-empty, readable XML file
# @arg $2 string _query - a yq path expression, e.g. '.Project.PropertyGroup.IncludeSymbols'
# @arg $3 nameref to a variable that will receive the value found, or an empty string if the
#   query matched nothing
#
# @exitcode success=0: The query ran; the value (or an empty string, if not present in the
#   document) was written to $3.
# @exitcode err_tool_error=66: The file does not exist or is not readable, or `yq` itself
#   failed.
#
# @example
#   declare include_symbols
#   get_xml_value "MyPackage.csproj" ".Project.PropertyGroup.IncludeSymbols" include_symbols
#-----------------------------------------------------------------------------------------------
function get_xml_value()
{
    (( $# == 3 ))                                                                               || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 3 arguments (provided $#):" \
                                                                                                                                "  - path to an XML file" \
                                                                                                                                "  - a yq path expression (query)" \
                                                                                                                                "  - nameref to a variable to receive the value"
    [[ ! -v 2 || -n $2 ]]                                                                       || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 2, the yq path expression, to be non-empty (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_mutable "$3"                                                             || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 3 to name a writable variable for the value (provided '${3-<missing>}')."
                                                                                                exit_if_has_bugs

    local _xml_file=$1
    local _query=$2
    local -n __value=$3
    local -i _rc=$success

    [[ -s $_xml_file ]]                                                                         || with_error _rc "$err_not_found" "File '$_xml_file' does not exist or is empty."

    local _result

    ((_rc!=success)) || _result=$(yq -p=xml -oy -r "$_query" "$_xml_file" 2>"$noise_sink") \
                                                                                                || with_error _rc "$err_tool_error" "Failed to query the XML file '$_xml_file' with '$_query'."

    # A multi-match query yields one line per match, in document order; keep only the last.
    ((_rc!=success)) || _result=${_result##*$'\n'}

    # shellcheck disable=SC2015 # Note that A && B || C is not if-then-else. C may run when A is true.
    ((_rc!=success)) || { [[ $_result != "null" ]] && __value="$_result" || __value=""; }

    return "$_rc"
}
